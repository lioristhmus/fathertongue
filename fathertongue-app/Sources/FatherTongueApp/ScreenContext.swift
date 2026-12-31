import AppKit
@preconcurrency import ScreenCaptureKit
import Vision
import FatherTongueCore

enum ScreenContext {
    // Capture once. Neither images nor OCR results are written to disk.
    static func read(displayID: CGDirectDisplayID, language: SpeechLanguage?) async -> String? {
        guard !Task.isCancelled, CGPreflightScreenCaptureAccess() else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard !Task.isCancelled, let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
            let overlays = content.windows.filter {
                $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier && $0.windowLayer > 0
            }
            let filter = SCContentFilter(display: display, excludingWindows: overlays)
            let config = SCStreamConfiguration()
            let scale = min(CGFloat(filter.pointPixelScale), 3200 / CGFloat(max(1, display.width, display.height)))
            config.width = max(1, Int(CGFloat(display.width) * scale))
            config.height = max(1, Int(CGFloat(display.height) * scale))
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            return try recognize(image, language: language)
        } catch { return nil }
    }

    static func recognize(_ image: CGImage, language: SpeechLanguage?) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        if let language {
            let supported = try request.supportedRecognitionLanguages()
            let languages = [language.rawValue, SpeechLanguage.nativeLanguage.rawValue, SpeechLanguage.systemDefault.rawValue, "en"]
            var codes: [String] = []
            for prefix in languages {
                if let code = supported.first(where: { $0.hasPrefix(prefix + "-") }), !codes.contains(code) {
                    codes.append(code)
                }
            }
            if !codes.isEmpty { request.recognitionLanguages = codes }
        } else {
            request.automaticallyDetectsLanguage = true
        }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation -> String? in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.45 else { return nil }
            return candidate.string
        }.joined(separator: "\n")
    }

    // Rank lines from the entire display and keep the prompt bounded. Reference
    // text is untrusted. Omit URLs, emails, long numbers and common secret labels.
    static func preservesNames(_ original: String, in output: String) -> Bool {
        let words = original.split { !$0.isASCII || !$0.isLetter }
        return words.filter { $0.count >= 4 }.allSatisfy { output.localizedCaseInsensitiveContains(String($0)) }
    }

    static func reference(_ screen: String, for text: String) -> String {
        let words = text.prefix(2500).lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let latin = text.prefix(2500).lowercased().split(whereSeparator: { !$0.isASCII || !$0.isLetter })

        var keys = Set<String>()
        for word in words where word.count > 1 {
            if word.allSatisfy(\.isASCII) { if word.count >= 3 { keys.insert(String(word)) } }
            else {
                let chars = Array(word)
                for i in 1..<chars.count { keys.insert(String(chars[(i-1)...i])) }
            }
        }
        // Latin names can be adjacent to Japanese particles without whitespace.
        let names = Set(latin.filter { $0.count >= 4 }.map(String.init))
        keys.formUnion(names)
        let sensitive = #"(?i)@|://|\d{5}|password|passcode|token|secret|api.?key|パスワード|認証コード|暗証番号"#
        var seen = Set<String>()
        var lines: [(String, Int)] = []
        for part in screen.split(separator: "\n") {
            let line = String(part.prefix(160))
            guard line.count > 1, seen.insert(line).inserted,
                  line.range(of: sensitive, options: .regularExpression) == nil else { continue }
            let lower = line.lowercased()
            if !names.isEmpty && names.allSatisfy({ !lower.contains($0) }) { continue }
            let score = keys.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
            if score > 0 { lines.append((line,score)) }
        }
        return String(lines.sorted { $0.1 > $1.1 }.map(\.0).joined(separator: "\n").prefix(900))
    }
}
