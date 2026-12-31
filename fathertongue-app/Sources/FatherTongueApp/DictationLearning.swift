import Foundation
import FoundationModels
import FatherTongueCore

struct LearningPreferences: Codable, Equatable {
    var corrections = false
    var automatic = false
    var periodic = false
    static let key = "dictation.learning.v1"

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

struct LearnedSpelling: Identifiable, Codable {
    var id = UUID()
    let heard: String
    let written: String
    let fromCorrection: Bool
    var active = false

    static func name(_ s: String) -> Bool {
        s.wholeMatch(of: /[A-Za-z][A-Za-z0-9+#.-]*(?: [A-Za-z0-9][A-Za-z0-9+#.-]*){0,2}/) != nil
            && (2...40).contains(s.count) && !s.contains("..") && !s.hasSuffix(".")
            && s.range(of: "[0-9]{5}", options: .regularExpression) == nil
    }

    // Only a complete, isolated kana-to-name edit can bypass review.
    var unambiguous: Bool {
        fromCorrection && heard.wholeMatch(of: /[ァ-ヺー]{4,24}/) != nil && Self.name(written)
            && written.count >= 3 && written.count <= heard.count * 3
            && written.range(of: "[A-Z]", options: .regularExpression) != nil
    }

    static func correction(_ before: String, _ after: String) -> Self? {
        guard before != after, !after.isEmpty, abs(before.count - after.count) <= 40 else { return nil }
        let left = before.commonPrefix(with: after)
        let a = before.dropFirst(left.count), b = after.dropFirst(left.count)
        let tail = zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count
        var old = String(a.dropLast(tail)), new = String(b.dropLast(tail))
        guard !old.isEmpty, !new.isEmpty else { return nil }
        // Preserve the rest of a partially corrected word (e.g. "github" → "GitHub").
        let letters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        func ascii(_ c: Character?) -> Bool { c.map { $0.unicodeScalars.allSatisfy(letters.contains) } ?? false }
        func kana(_ c: Character?) -> Bool { c.map { String($0).wholeMatch(of: /[ァ-ヺー]/) != nil } ?? false }
        func connected(_ c: Character?, _ end: Character?) -> Bool {
            (ascii(c) && ascii(end)) || (kana(c) && kana(end))
        }
        for c in left.reversed() {
            guard connected(c, old.first) || connected(c, new.first) else { break }
            old.insert(c, at: old.startIndex); new.insert(c, at: new.startIndex)
        }
        for c in before.suffix(tail) {
            guard connected(c, old.last) || connected(c, new.last) else { break }
            old.append(c); new.append(c)
        }
        func term(_ s: String) -> Bool {
            (2...32).contains(s.count) && (name(s) || s.wholeMatch(of: /[一-鿿々ァ-ヺーぁ-ん]{2,16}/) != nil)
        }
        guard term(old), term(new),
              old.wholeMatch(of: /[ぁ-ん]+/) == nil, new.wholeMatch(of: /[ぁ-ん]+/) == nil else { return nil }
        return Self(heard: old, written: new, fromCorrection: true)
    }
}

// Store only the word pairs. Neither the edited field nor the user's keystrokes are persisted.
struct DictationLearning {
    private struct DataSet: Codable {
        var items: [LearnedSpelling] = []
        var ignored: [String] = []
        var lastEntry: UUID?
        var variants: [String: [String]]?
    }
    private let file: URL
    private var data = DataSet()
    private(set) var error: String?
    var items: [LearnedSpelling] { data.items }
    var lastEntry: UUID? { data.lastEntry }

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "fathertongue/Dictation")) {
        file = directory.appending(path: "learning.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do { data = try JSONDecoder().decode(DataSet.self, from: Data(contentsOf: file)) }
            catch { self.error = "学習内容を読み込めませんでした" }
        }
    }

    private mutating func commit(_ next: DataSet, reset: Bool = false) {
        guard reset || error != "学習内容を読み込めませんでした" else { return }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            data = next
            error = nil
        } catch { self.error = "学習内容を保存できませんでした" }
    }

    func dictionary(_ manual: [DictationWord]) -> [DictationWord] {
        let keys = Set(manual.map { $0.heard.lowercased() })
        let learned = items.filter { $0.active && !keys.contains($0.heard.lowercased()) }
            .map { DictationWord(id: $0.id, heard: $0.heard, written: $0.written, learned: true) }
        return (manual + learned).map { entry in
            var word = entry
            word.variants = variants(for: entry.id)
            return word
        }
    }

    func variants(for id: UUID) -> [String] { data.variants?[id.uuidString] ?? [] }

    mutating func forgetVariants(for id: UUID) {
        guard !variants(for: id).isEmpty else { return }
        var next = data
        next.variants?[id.uuidString] = nil
        commit(next)
    }

    // A corrected pronunciation inherits the parent word's context checks.
    private func link(_ edit: LearnedSpelling, manual: [DictationWord], into next: inout DataSet) -> Bool {
        guard edit.fromCorrection, let key = DictationReadings.key(edit.heard),
              let parent = dictionary(manual).first(where: {
                  $0.heard != edit.heard && $0.written == edit.written && DictationReadings.key($0.heard) == key
              }) else { return false }
        let id = parent.id.uuidString
        var values = next.variants?[id] ?? []
        if !values.contains(edit.heard) { values = Array(([edit.heard] + values).prefix(12)) }
        if next.variants == nil { next.variants = [:] }
        next.variants?[id] = values
        return true
    }

    mutating func add(_ words: [LearnedSpelling], manual: [DictationWord], automatic: Bool, entry: UUID? = nil) {
        var next = data
        let excluded = Set(manual.map { $0.heard.lowercased() } + data.ignored)
        for var word in words {
            let key = word.heard.lowercased()
            guard !excluded.contains(key) else { continue }
            if let prior = next.items.first(where: { $0.heard.lowercased() == key }) {
                guard word.fromCorrection, !prior.active else { continue }
                next.items.removeAll { $0.id == prior.id }
            }
            if automatic && link(word, manual: manual, into: &next) { continue }
            word.active = automatic && word.unambiguous
            if next.items.count < 500 { next.items.insert(word, at: 0) }
            else { error = "学習した単語が上限に達しました"; return }
        }
        if let entry { next.lastEntry = entry }
        commit(next)
    }

    mutating func approve(_ id: UUID, manual: [DictationWord] = []) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var next = data
        if link(items[i], manual: manual, into: &next) { next.items.remove(at: i) }
        else { next.items[i].active = true }
        commit(next)
    }

    mutating func remove(_ item: LearnedSpelling) {
        var next = data
        next.items.removeAll { $0.id == item.id }
        next.variants?[item.id.uuidString] = nil
        if !item.active { next.ignored = Array(([item.heard.lowercased()] + next.ignored).prefix(500)) }
        commit(next)
    }
    mutating func reset(lastEntry: UUID?) { commit(DataSet(lastEntry: lastEntry), reset: true) }

    func terms(_ entries: [DictationEntry], manual: [DictationWord]) -> [String] {
        let known = Set(items.map(\.heard) + manual.map(\.heard) + data.ignored)
        var counts: [String: Int] = [:]
        for entry in entries where entry.inserted && entry.snippet != true && entry.destination == nil && entry.language == "ja" {
            let unique = Set(entry.original.prefix(4096).matches(of: /[ァ-ヺー]+/).map { String($0.output) })
            for key in unique where (3...24).contains(key.count) && !known.contains(key) {
                counts[key, default: 0] += 1
            }
        }
        let ranked = counts.keys.sorted { a, b in
            counts[a] == counts[b] ? a < b : counts[a, default: 0] > counts[b, default: 0]
        }
        return Array(ranked.prefix(64))
    }

    static func parse(_ response: String, terms: [String]) -> [LearnedSpelling] {
        var allowed = Set(terms)
        return response.split(whereSeparator: \.isNewline).compactMap { line in
            // Some local models still use Markdown even with a plain-text prompt.
            let row = String(line).trimmingCharacters(in: .whitespaces)
                .replacing(/^(?:[-*•・]|[0-9]{1,3}[.)])\s*/, with: "")
                .replacingOccurrences(of: "＝", with: "=")
            let parts = row.components(separatedBy: "=").map {
                $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "*「」")))
            }
            guard parts.count == 2, LearnedSpelling.name(parts[1]), allowed.remove(parts[0]) != nil else { return nil }
            return LearnedSpelling(heard: parts[0], written: parts[1], fromCorrection: false)
        }
    }

    @MainActor static func infer(_ terms: [String], editor: WritingModel) async throws -> [LearnedSpelling] {
        guard !terms.isEmpty else { return [] }
        let instructions = """
        日本語の音声入力用の固有名詞辞書を作成します。次の単語のうち、実在する人名・組織名・サービス名・製品名・技術名で、
        英字での正式表記が確実なものだけを選びます。一般名詞と曖昧な語は省略してください。
        「入力語=正式表記」の形式で1行ずつ出力。例：ギットハブ=GitHub
        入力にない語、例の転記、解説、箇条書きは禁止。該当なしは - のみ。
        """
        let worker = editor == .apple ? nil : try LocalLanguageWorker(editor: editor)
        defer { worker?.stop() }
        var result: [LearnedSpelling] = []
        for start in stride(from: 0, to: terms.count, by: 16) {
            try Task.checkCancellation()
            let group = Array(terms.dropFirst(start).prefix(16))
            let prompt = group.joined(separator: "\n")
            let response: String
            if let worker {
                response = try await worker.edit(prompt, instructions: instructions)
            } else {
                guard DictationProcessing.supportsEditing(.ja) else { throw AudioFailure("この言語でApple Intelligenceを利用できません") }
                response = try await LanguageModelSession(instructions: instructions)
                    .respond(to: prompt, options: GenerationOptions(samplingMode: .greedy)).content
            }
            result += parse(response, terms: group)
        }
        return result
    }
}
