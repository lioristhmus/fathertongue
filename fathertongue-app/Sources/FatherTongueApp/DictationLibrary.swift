import Foundation
import FatherTongueCore

/// The interchange format never carries app preferences, model prompts, audio or history.
struct LibraryEntry: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case term, replacement, snippet
        var title: String {
            switch self {
            case .term: "マイ単語帳"
            case .replacement: "置換ルール"
            case .snippet: "スニペット"
            }
        }
    }

    struct Key: Hashable, Sendable {
        let kind: Kind
        let language: String?
        let phrase: String
    }

    var kind: Kind
    var language: String?
    var trigger = ""
    var text = ""
    var reading = ""
    var enabled = true

    var id: Key {
        let key: String
        switch kind {
        case .term: key = Self.fold(text, language: language)
        case .replacement: key = Self.fold(trigger, language: language)
        case .snippet: key = Self.phrase(trigger, language: language)
        }
        return Key(kind: kind, language: language, phrase: key)
    }
    var title: String { kind == .term ? text : trigger }
    var detail: String { kind == .term ? reading : text }

    static func fold(_ value: String, language: String?) -> String {
        value.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive],
            locale: Locale(identifier: language ?? "en_US_POSIX"))
    }

    // Ignore punctuation commonly appended by recognizers, but never strip accents,
    // mathematical symbols, or punctuation in the middle of the phrase.
    static func phrase(_ value: String, language: String?) -> String {
        let clean = value.precomposedStringWithCanonicalMapping
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?:;،؛؟。！？、।…¿¡")))
        return fold(clean.split(whereSeparator: \.isWhitespace).joined(separator: " "), language: language)
    }

    private static func code(_ raw: String?) throws -> String? {
        let tag = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["", "*", "all"].contains(tag) { return nil }
        let parts = tag.replacingOccurrences(of: "_", with: "-").components(separatedBy: "-")
        guard let first = parts.first, let value = SpeechLanguage(rawValue: first),
              parts.dropFirst().allSatisfy({ (2...8).contains($0.count) && $0.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) })
        else { throw LibraryError.language }
        return value.rawValue
    }

    func validated() throws -> Self {
        var item = self
        item.language = try Self.code(language)
        item.trigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        item.reading = reading.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind != .snippet { item.text = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !item.text.contains("\0"), !item.trigger.contains("\0"), !item.reading.contains("\0"),
              item.trigger.count <= 120, item.trigger.utf8.count <= 1024,
              !item.trigger.contains(where: \.isNewline), item.reading.count <= 120,
              !item.reading.contains(where: \.isNewline), item.text.utf8.count <= 65_536,
              !item.id.phrase.isEmpty else { throw LibraryError.entry }
        switch kind {
        case .term:
            guard item.trigger.isEmpty, item.enabled, item.text.count <= 120,
                  !item.text.contains(where: \.isNewline) else { throw LibraryError.entry }
        case .replacement:
            guard item.enabled, item.reading.isEmpty, item.text.count <= 240 else { throw LibraryError.entry }
        case .snippet:
            guard item.reading.isEmpty, item.text.count <= 16000 else { throw LibraryError.entry }
        }
        return item
    }
}

/// Exact, full-utterance triggers. A language-specific entry overrides a shared
/// trigger, including when disabled. Expanded values are never expanded again.
struct DictationSnippets: Sendable {
    private let code: String
    private let shared: [String: String]
    private let local: [String: LibraryEntry]

    init(_ entries: [LibraryEntry], language: SpeechLanguage) {
        code = language.rawValue
        var common = [String: String](), specific = [String: LibraryEntry]()
        for entry in entries where entry.kind == .snippet {
            if entry.language == language.rawValue { specific[entry.id.phrase] = entry }
            else if entry.language == nil && entry.enabled { common[entry.id.phrase] = entry.text }
        }
        shared = common
        local = specific
    }

    func expansion(_ raw: String) -> String? {
        guard !shared.isEmpty || !local.isEmpty, raw.utf8.count <= 4096 else { return nil }
        if !local.isEmpty, let hit = local[LibraryEntry.phrase(raw, language: code)] {
            return hit.enabled ? hit.text : nil
        }
        return shared.isEmpty ? nil : shared[LibraryEntry.phrase(raw, language: nil)]
    }
}

extension DictationOptions {
    var library: [LibraryEntry] {
        (personalTerms ?? []).map {
            LibraryEntry(kind: .term, language: $0.language, text: $0.written, reading: $0.reading)
        } + words.map {
            LibraryEntry(kind: .replacement, language: $0.language, trigger: $0.heard, text: $0.written)
        } + (snippets ?? [])
    }

    /// Change only the three editable collections, keeping IDs of unchanged manual rules.
    mutating func replaceLibrary(with entries: [LibraryEntry]) throws {
        guard entries.count <= LibraryFile.limit else { throw LibraryError.size }
        let existing = Dictionary(words.map { word in
            (LibraryEntry(kind: .replacement, language: word.language, trigger: word.heard, text: word.written).id, word)
        }, uniquingKeysWith: { first, _ in first })
        var terms = [DictationTerm](), rules = [DictationWord](), phrases = [LibraryEntry]()
        var ids = Set<LibraryEntry.Key>()
        for entry in entries {
            guard ids.insert(entry.id).inserted else { throw LibraryError.duplicate }
            switch entry.kind {
            case .term:
                terms.append(DictationTerm(written: entry.text, reading: entry.reading, language: entry.language))
            case .replacement:
                if let old = existing[entry.id], old.written == entry.text, old.heard == entry.trigger {
                    rules.append(old)
                } else {
                    rules.append(DictationWord(heard: entry.trigger, written: entry.text, language: entry.language))
                }
            case .snippet: phrases.append(entry)
            }
        }
        var next = self
        next.personalTerms = terms
        next.words = rules
        next.snippets = phrases
        guard try JSONEncoder().encode(next).count <= LibraryFile.maxBytes else { throw LibraryError.size }
        self = next
    }

    // Flatten only approved Japanese corrections, never candidates or the source history.
    func approvedRules(_ learning: DictationLearning) -> [LibraryEntry] {
        let manual = Set(rules(for: .ja).map { LibraryEntry.fold($0.heard, language: "ja") })
        return learning.items.compactMap { word in
            guard word.active, !manual.contains(LibraryEntry.fold(word.heard, language: "ja")) else { return nil }
            return LibraryEntry(kind: .replacement, language: "ja", trigger: word.heard, text: word.written)
        }
    }

    func rules(for language: SpeechLanguage) -> [DictationWord] {
        let scoped = words.filter { $0.language == language.rawValue }
        let keys = Set(scoped.map { LibraryEntry.fold($0.heard, language: language.rawValue) })
        return scoped + words.filter {
            $0.language == nil && !keys.contains(LibraryEntry.fold($0.heard, language: language.rawValue))
        }
    }

    func terms(for language: SpeechLanguage) -> [DictationTerm] {
        var seen = Set<String>()
        let terms = personalTerms ?? []
        return (terms.filter { $0.language == language.rawValue } + terms.filter { $0.language == nil })
            .filter { seen.insert(LibraryEntry.fold($0.written, language: language.rawValue)).inserted }
    }

    func dictionary(for language: SpeechLanguage, profile: WritingProfile, learning: DictationLearning) -> DictationDictionary {
        let rules = rules(for: language)
        var entries = language == .ja ? learning.dictionary(rules) : rules
        // Canonical spelling (including case and accents) works without a Japanese reading.
        // Explicit replacements have precedence over spelling-only entries.
        var overrides = Set(entries.map { LibraryEntry.fold($0.heard, language: language.rawValue) })
        let terms = terms(for: language)
        for term in terms where language != .ja || term.reading.isEmpty {
            if overrides.insert(LibraryEntry.fold(term.written, language: language.rawValue)).inserted {
                entries.append(DictationWord(heard: term.written, written: term.written))
            }
        }
        if language != .ja {
            for term in terms where !term.reading.isEmpty {
                if overrides.insert(LibraryEntry.fold(term.reading, language: language.rawValue)).inserted {
                    entries.append(DictationWord(heard: term.reading, written: term.written))
                }
            }
        }
        return DictationDictionary(profile.useDictionary ? entries : [],
            discover: profile.correctNames, terms: language == .ja && profile.useDictionary ? vocabulary : [],
            language: language, snippets: snippets ?? [])
    }
}

enum LibraryError: String, Error {
    case format = "ファイルの形式を確認してください。"
    case version = "このファイルのバージョンには対応していません。"
    case language = "未対応の言語コードがあります。"
    case entry = "入力内容または文字数を確認してください。"
    case size = "ファイルサイズまたは登録件数が上限を超えています。"
    case duplicate = "同じ言語に同じ項目が登録されています。"
    case empty = "読み込める項目がありません。"
    case conflict = "ファイル内に内容の異なる同じ項目があります。"
    case save = "ファイルを書き出せませんでした。"
}

/// Preview and commit share this exact plan. No deletion of unrelated entries.
struct LibraryImport {
    enum Change { case add, same, conflict }
    struct Row: Identifiable {
        let entry: LibraryEntry
        let previous: LibraryEntry?
        var change: Change { previous == nil ? .add : previous == entry ? .same : .conflict }
        var id: LibraryEntry.Key { entry.id }
    }
    let rows: [Row]
    let repeated: Int
    var additions: Int { rows.filter { $0.change == .add }.count }
    var conflicts: Int { rows.filter { $0.change == .conflict }.count }
    var unchanged: Int { repeated + rows.filter { $0.change == .same }.count }

    init(entries: [LibraryEntry], against current: [LibraryEntry]) throws {
        guard !entries.isEmpty else { throw LibraryError.empty }
        guard entries.count <= LibraryFile.limit else { throw LibraryError.size }
        let known = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = [LibraryEntry.Key: LibraryEntry](), rows = [Row]()
        for raw in entries {
            let entry = try raw.validated()
            if let earlier = seen[entry.id] {
                guard earlier == entry else { throw LibraryError.conflict }
                continue
            }
            seen[entry.id] = entry
            rows.append(Row(entry: entry, previous: known[entry.id]))
        }
        self.rows = rows
        repeated = entries.count - rows.count
    }

    func merging(into original: [LibraryEntry], overwrite: Bool) throws -> [LibraryEntry] {
        let changes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        var merged = [LibraryEntry](), encountered = Set<LibraryEntry.Key>()
        for current in original {
            if let row = changes[current.id] {
                encountered.insert(current.id)
                guard current == row.previous else { throw LibraryError.conflict }
                merged.append(overwrite ? row.entry : current)
            } else { merged.append(current) }
        }
        guard encountered.count == rows.count - additions else { throw LibraryError.conflict }
        return merged + rows.filter { $0.change == .add }.map(\.entry)
    }
}

extension LibraryEntry {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = try values.decode(Kind.self, forKey: .kind)
        language = try values.decodeIfPresent(String.self, forKey: .language)
        trigger = try values.decodeIfPresent(String.self, forKey: .trigger) ?? ""
        text = try values.decode(String.self, forKey: .text)
        reading = try values.decodeIfPresent(String.self, forKey: .reading) ?? ""
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

enum LibraryFile {
    enum Format: String, CaseIterable, Identifiable {
        case json, csv, tsv
        var id: Self { self }
    }
    private struct Document: Codable {
        let version: Int
        let entries: [LibraryEntry]
    }
    static let maxBytes = 4 * 1024 * 1024
    static let limit = 4096
    private static let columns = ["kind", "language", "trigger", "text", "reading", "enabled"]

    static func read(_ url: URL, snippets: Bool) throws -> [LibraryEntry] {
        guard let format = Format(rawValue: url.pathExtension.lowercased()),
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw LibraryError.format }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        return try decode(data, format: format, snippets: snippets)
    }

    static func decode(_ data: Data, format: Format, snippets: Bool = false) throws -> [LibraryEntry] {
        guard data.count <= maxBytes else { throw LibraryError.size }
        let bytes = data.starts(with: [0xef, 0xbb, 0xbf]) ? Data(data.dropFirst(3)) : data
        guard !bytes.isEmpty else { throw LibraryError.empty }
        let entries: [LibraryEntry]
        switch format {
        case .json:
            guard let file = try? JSONDecoder().decode(Document.self, from: bytes) else { throw LibraryError.format }
            guard file.version == 1 else { throw LibraryError.version }
            entries = file.entries
        case .csv, .tsv:
            let records = try rows(bytes, separator: format == .csv ? 44 : 9)
            guard let first = records.first else { throw LibraryError.empty }
            let header = first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            let canonical = header == columns
            let known = ["kind","language","trigger","text","reading","enabled","heard","written"]
            let fields: [String]
            let start: Int
            if header.allSatisfy(known.contains), header.contains("text") || header.contains("written") {
                fields = header.map { $0 == "heard" ? "trigger" : $0 == "written" ? "text" : $0 }
                guard Set(fields).count == fields.count else { throw LibraryError.format }
                start = 1
            } else {
                guard (1...2).contains(first.count), !snippets || first.count == 2 else { throw LibraryError.format }
                fields = first.count == 1 ? ["text"] : ["trigger","text"]
                start = 0
            }
            entries = try records.dropFirst(start).map { record in
                guard record.count == fields.count else { throw LibraryError.format }
                let row = Dictionary(uniqueKeysWithValues: zip(fields, record))
                let fallback: LibraryEntry.Kind = row["trigger"] == nil ? .term : (snippets ? .snippet : .replacement)
                guard let kind = LibraryEntry.Kind(rawValue: row["kind"]?.lowercased() ?? fallback.rawValue) else {
                    throw LibraryError.format
                }
                let enabled: Bool
                switch row["enabled"]?.lowercased() ?? "true" {
                case "true", "1", "": enabled = true
                case "false", "0": enabled = false
                default: throw LibraryError.format
                }
                func value(_ key: String) -> String {
                    let value = row[key] ?? ""
                    if canonical, value.hasPrefix("'"), needsEscape(String(value.dropFirst())) {
                        return String(value.dropFirst())
                    }
                    return value
                }
                return LibraryEntry(kind: kind, language: row["language"], trigger: value("trigger"),
                                    text: value("text"), reading: value("reading"), enabled: enabled)
            }
        }
        guard !entries.isEmpty else { throw LibraryError.empty }
        guard entries.count <= limit else { throw LibraryError.size }
        return try entries.map { try $0.validated() }
    }

    // Keep spreadsheet applications from interpreting dictation text as a formula.
    // Escape an initial apostrophe too so our own six-column files round-trip.
    private static func needsEscape(_ value: String) -> Bool {
        guard let first = value.drop(while: \.isWhitespace).first else { return false }
        return "'=+-@＝＋－＠".contains(first)
    }

    static func encode(_ entries: [LibraryEntry], format: Format) throws -> Data {
        let rows = try LibraryImport(entries: entries, against: []).rows.map(\.entry)
        let data: Data
        switch format {
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let document = Document(version: 1, entries: rows)
            let pretty = try encoder.encode(document)
            if pretty.count <= maxBytes {
                data = pretty
            } else {
                encoder.outputFormatting = [.withoutEscapingSlashes]
                data = try encoder.encode(document)
            }
        case .csv, .tsv:
            let separator = format == .csv ? "," : "\t"
            var output = "\u{feff}" + columns.joined(separator: separator) + "\r\n"
            func quoted(_ value: String) -> String {
                let safe = (needsEscape(value) ? "'" : "") + value
                return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            for row in rows {
                output += [row.kind.rawValue, row.language ?? "", row.trigger, row.text,
                           row.reading, String(row.enabled)].map(quoted).joined(separator: separator) + "\r\n"
            }
            data = Data(output.utf8)
        }
        guard data.count <= maxBytes else { throw LibraryError.size }
        return data
    }

    // Parse UTF-8 bytes to keep CRLFs, quoted newlines, tabs and doubled quotes intact.
    private static func rows(_ data: Data, separator: UInt8) throws -> [[String]] {
        enum State { case beginning, plain, quoted, closed }
        var state = State.beginning, skipLF = false
        var result = [[String]](), row = [String](), bytes = [UInt8]()
        func endField() throws {
            guard row.count < columns.count, let value = String(bytes: bytes, encoding: .utf8) else { throw LibraryError.format }
            row.append(value)
            bytes.removeAll(keepingCapacity: true)
            state = .beginning
        }
        func endRow() throws {
            if !row.isEmpty || state != .beginning {
                try endField()
                result.append(row)
                guard result.count <= limit + 1 else { throw LibraryError.size }
                row.removeAll()
            }
        }
        for byte in data {
            if skipLF {
                skipLF = false
                if byte == 10 { continue }
            }
            if state == .quoted {
                if byte == 34 { state = .closed } else { bytes.append(byte) }
            } else if byte == 34 {
                guard state == .beginning || state == .closed else { throw LibraryError.format }
                if state == .closed { bytes.append(byte) }
                state = .quoted
            } else if byte == separator {
                try endField()
            } else if byte == 10 || byte == 13 {
                try endRow()
                skipLF = byte == 13
            } else {
                guard state != .closed else { throw LibraryError.format }
                state = .plain
                bytes.append(byte)
            }
        }
        guard state != .quoted else { throw LibraryError.format }
        try endRow()
        return result
    }
}
