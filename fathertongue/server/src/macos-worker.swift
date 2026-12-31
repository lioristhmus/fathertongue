import Foundation
import NaturalLanguage
import Translation

private struct PartID: AttributedStringKey {
    typealias Value = Int
    static let name = "local.fathertongue.part"
}

private struct Part: Codable {
    let id: Int
    var text: String
    var protected: Bool { text == "[math]" || text == "[code]" }
}

private struct Segment: Decodable {
    let parts: [Part]
    let sourceLanguage: String?
    let pinnedParts: [Int]?
}

private struct Request: Decodable {
    let target: String
    let segments: [Segment]?
}

private struct Reply: Encodable {
    var ready: Bool?
    var segments: [[Part]]?
    var error: String?
}

@main
private struct Worker {
    static func main() async {
        do {
            let request = try JSONDecoder().decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile())
            let reply = try await translate(request)
            FileHandle.standardOutput.write(try JSONEncoder().encode(reply))
        } catch {
            let code = TranslationError.notInstalled ~= error ? "MACOS_LANGUAGE_NOT_INSTALLED" : "MACOS_TRANSLATION_FAILED"
            if let data = try? JSONEncoder().encode(Reply(error: code)) { FileHandle.standardOutput.write(data) }
        }
    }

    private static func translate(_ request: Request) async throws -> Reply {
        let target = Locale.Language(identifier: request.target)
        let availability: LanguageAvailability
        if #available(macOS 26.4, *) {
            availability = LanguageAvailability(preferredStrategy: .highFidelity)
        } else {
            availability = LanguageAvailability()
        }
        guard let segments = request.segments else {
            return Reply(ready: await !availability.supportedLanguages.isEmpty)
        }
        var sessions: [String: TranslationSession] = [:]
        var results: [[Part]] = []
        for segment in segments {
            let prose = segment.parts.filter { !$0.protected }.map(\.text).joined()
            let detected = NLLanguageRecognizer.dominantLanguage(for: prose)?.rawValue
            let tag = segment.sourceLanguage ?? detected ?? "en"
            let source = Locale.Language(identifier: tag)
            guard source.languageCode != target.languageCode else { results.append(segment.parts); continue }
            let session: TranslationSession
            if let existing = sessions[tag] { session = existing }
            else {
                let status = await availability.status(from: source, to: target)
                guard status != .unsupported else { results.append(segment.parts); continue }
                guard status == .installed else { return Reply(error: "MACOS_LANGUAGE_NOT_INSTALLED") }
                if #available(macOS 26.4, *) {
                    session = TranslationSession(installedSource: source, target: target, preferredStrategy: .highFidelity)
                } else {
                    session = TranslationSession(installedSource: source, target: target)
                }
                sessions[tag] = session
            }
            results.append(try await translate(segment, using: session))
        }
        return Reply(segments: results)
    }

    private static func translate(_ segment: Segment, using session: TranslationSession) async throws -> [Part] {
        let parts = segment.parts
        if let part = parts.first, parts.count == 1 {
            return [Part(id: part.id, text: try await session.translate(part.text).targetText)]
        }
        if #available(macOS 26.4, *) {
            var source = AttributedString()
            for part in parts {
                var run = AttributedString(part.text)
                run[PartID.self] = part.id
                if part.protected { run.skipsTranslation = true }
                source.append(run)
            }
            let response = try await session.translate(source)
            if let text = response.attributedTargetText {
                let pinned = Set((segment.pinnedParts ?? []) + parts.filter(\.protected).map(\.id))
                if let ordered = align(text, with: parts, pinned: pinned) ?? alignProse(text, with: parts, pinned: pinned) { return ordered }
            }
        }
        // When formatted spans are split or lost, keep the original DOM boundaries.
        var output: [Part] = []
        for var part in parts {
            if !part.protected && part.text.contains(where: \.isLetter) {
                part.text = try await session.translate(part.text).targetText
            }
            output.append(part)
        }
        return output
    }

    private static func align(_ text: AttributedString, with source: [Part], pinned: Set<Int>) -> [Part]? {
        let originals = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
        var ordered: [Part] = []
        for run in text.runs {
            let value = String(text[run.range].characters)
            guard let id = run[PartID.self], let original = originals[id] else {
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                return nil
            }
            if ordered.last?.id == id {
                ordered[ordered.count - 1].text += value
            } else if ordered.contains(where: { $0.id == id }) {
                // The translator can assign a final full stop to an earlier span.
                guard !pinned.contains(id), !value.contains(where: \.isLetter), let last = ordered.last,
                      !pinned.contains(last.id) else { return nil }
                ordered[ordered.count - 1].text += value
            } else {
                if original.protected && original.text != value { return nil }
                ordered.append(Part(id: id, text: value))
            }
        }
        for part in source where !ordered.contains(where: { $0.id == part.id }) {
            if pinned.contains(part.id) { return nil }
            ordered.append(Part(id: part.id, text: ""))
        }
        guard ordered.allSatisfy({ originals[$0.id]?.protected != true || originals[$0.id]?.text == $0.text }) else { return nil }
        return ordered
    }

    private static func alignProse(_ text: AttributedString, with source: [Part], pinned: Set<Int>) -> [Part]? {
        // Adjacent unformatted text can share a DOM text node. Keep links,
        // emphasis and protected objects tied to their original identities.
        var groups: [(id: Int?, text: String)] = []
        for run in text.runs {
            let id = run[PartID.self].flatMap { pinned.contains($0) ? $0 : nil }
            let value = String(text[run.range].characters)
            if !groups.isEmpty && groups.last!.id == id { groups[groups.count - 1].text += value }
            else { groups.append((id, value)) }
        }
        let fixed = groups.compactMap(\.id)
        guard Set(fixed) == pinned, fixed.count == pinned.count else { return nil }
        var available = source.filter { !pinned.contains($0.id) }.makeIterator()
        var ordered: [Part] = []
        for group in groups {
            if let id = group.id {
                if let original = source.first(where: { $0.id == id }), original.protected && original.text != group.text { return nil }
                ordered.append(Part(id: id, text: group.text))
            } else if !group.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let part = available.next() else { return nil }
                ordered.append(Part(id: part.id, text: group.text))
            }
        }
        while let part = available.next() { ordered.append(Part(id: part.id, text: "")) }
        return ordered
    }
}
