import Foundation

package enum JapaneseDubText {
    private static let terms: [(NSRegularExpression, String)] = [
        ("Open[ \\t]*AI|オープン[ \\t]*AI", "オープンエーアイ"),
        ("Chat[ \\t]*GPT", "チャットジーピーティー"),
        ("YouTube", "ユーチューブ"),
        ("GitHub", "ギットハブ"),
        ("Claude", "クロード"),
        ("Riemann", "リーマン"),
        ("Navier[ -]Stokes", "ナビエ・ストークス"),
        ("Axiom[ \\t]*Math", "アクシオム・マス"),
        ("um|uh", "ええと"),
    ].map { pattern, reading in
        (try! NSRegularExpression(pattern: "(?<!\\p{Latin})(?:\(pattern))(?!\\p{Latin})", options: .caseInsensitive), reading)
    }

    private static let latin = try! NSRegularExpression(pattern: "\\p{Latin}+(?:[’'\\-]\\p{Latin}+)*")
    private static let percentage = try! NSRegularExpression(pattern: #"([0-9]+(?:\.[0-9]+)?)\s*%"#)
    private static let letters = [
        "エー", "ビー", "シー", "ディー", "イー", "エフ", "ジー", "エイチ", "アイ",
        "ジェー", "ケー", "エル", "エム", "エヌ", "オー", "ピー", "キュー", "アール",
        "エス", "ティー", "ユー", "ブイ", "ダブリュー", "エックス", "ワイ", "ゼット",
    ]

    package static func spoken(_ text: String) -> String {
        var result = text.precomposedStringWithCompatibilityMapping
        let percentages = percentage.matches(in: result, range: NSRange(result.startIndex..., in: result))
        if !percentages.isEmpty {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "ja_JP")
            formatter.numberStyle = .spellOut
            for match in percentages.reversed() {
                guard let range = Range(match.range, in: result), let digits = Range(match.range(at: 1), in: result),
                      let number = Double(result[digits]), number.isFinite,
                      let reading = formatter.string(from: NSNumber(value: number)) else { continue }
                result.replaceSubrange(range, with: reading + "パーセント")
            }
        }
        for (pattern, reading) in terms {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                        withTemplate: reading)
        }
        for match in latin.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let token = String(result[range])
            let spelled = letterReading(token)
            let acronym = token.count <= 7 && token.unicodeScalars.allSatisfy { (65...90).contains($0.value) }
            var reading = acronym ? spelled : token.applyingTransform(StringTransform("Latin-Katakana"), reverse: false) ?? spelled
            for remainder in latin.matches(in: reading, range: NSRange(reading.startIndex..., in: reading)).reversed() {
                guard let range = Range(remainder.range, in: reading) else { continue }
                reading.replaceSubrange(range, with: letterReading(String(reading[range])))
            }
            result.replaceSubrange(range, with: reading)
        }
        return result
    }

    private static func letterReading(_ text: String) -> String {
        text.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
            .uppercased().unicodeScalars.compactMap { scalar in
                (65...90).contains(scalar.value) ? letters[Int(scalar.value) - 65] : nil
            }.joined()
    }
}
