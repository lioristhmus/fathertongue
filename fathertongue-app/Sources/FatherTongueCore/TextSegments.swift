import Foundation

/// Preserve line endings, indentation, empty lines and tabs outside the model.
/// Prefer sentence and word boundaries when a single line exceeds the budget.
public enum TextSegment: Equatable, Sendable {
    case literal(String)
    case translate(String)

    public static func split(_ text: String) -> [TextSegment] {
        var result: [TextSegment] = []
        var rest = text[...]
        while !rest.isEmpty {
            if rest.first!.isWhitespace {
                let space = rest.prefix(while: { $0.isWhitespace })
                result.append(.literal(String(space)))
                rest = rest[space.endIndex...]
                continue
            }
            let window = rest.prefix(420).prefix(while: { !$0.isNewline && $0 != "\t" })
            var end = window.endIndex
            if end < rest.endIndex, !rest[end].isWhitespace {
                let tail = window.suffix(260)
                if let stop = tail.lastIndex(where: { "。！？.!?;；".contains($0) }) {
                    end = rest.index(after: stop)
                } else if let space = tail.lastIndex(where: { $0.isWhitespace }) {
                    end = space
                }
            }
            while end > rest.startIndex && rest[rest.index(before: end)].isWhitespace {
                end = rest.index(before: end)
            }
            let chunk = String(rest[..<end])
            result.append(chunk.contains(where: { $0.isLetter }) ? .translate(chunk) : .literal(chunk))
            rest = rest[end...]
        }
        return result
    }
}
