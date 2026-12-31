import Foundation
import FatherTongueCore
import HaasCoreML

extension LiveRecognitionTest {
    @MainActor static func checkLibraryRecognition(_ model: JapaneseDictation) async throws {
        let entry = LibraryEntry(kind: .snippet, language: "ja", trigger: "仕事の署名", text: "署名\nuser@example.test")
        let dictionary = DictationDictionary([], language: .ja, snippets: [entry])
        for index in 2...3 {
            let audio = try loadAudio(url: URL(fileURLWithPath: CommandLine.arguments[index]))
            let input = AsyncThrowingStream<[Float], Error>.makeStream()
            for i in stride(from: 0, to: audio.count, by: 1600) {
                input.continuation.yield(Array(audio[i..<min(i + 1600, audio.count)]))
            }
            input.continuation.finish()
            let text = try await model.recognize(input.stream) { _, _ in }
            let output = dictionary.render(text).committed
            precondition(text.contains("署名") && output == (index == 2 ? entry.text : text), text)
        }
        print("Recorded speech fixtures passed: isolated trigger and longer sentence")
    }

    @MainActor static func checkLibrary() async throws {
        let body = "“Bonjour”, مرحبًا\r\n안녕하세요\t👋\n  hola@example.test  \n"
        let rows = [
            LibraryEntry(kind: .term, language: "en", text: "OpenAI", reading: "open ai"),
            LibraryEntry(kind: .term, language: "ja", text: "Kotlin", reading: "コトリン"),
            LibraryEntry(kind: .replacement, language: nil, trigger: "FT", text: "fathertongue"),
            LibraryEntry(kind: .replacement, language: "fr", trigger: "ft", text: "Français"),
            LibraryEntry(kind: .snippet, language: "fr", trigger: "ma signature", text: body),
            LibraryEntry(kind: .snippet, language: "es", trigger: "mi firma", text: "='firma' + \"mi nombre\""),
            LibraryEntry(kind: .snippet, language: "ja", trigger: "仕事の署名", text: "署名です。\n電話 000-0000"),
            LibraryEntry(kind: .snippet, language: "ar", trigger: "توقيعي", text: "أحمد\nمثال"),
            LibraryEntry(kind: .snippet, language: nil, trigger: "signature", text: "My name"),
            LibraryEntry(kind: .snippet, language: "fr", trigger: "signature", text: "Mon nom"),
            LibraryEntry(kind: .snippet, language: "de", trigger: "signature", text: "Mein Name", enabled: false),
            LibraryEntry(kind: .snippet, language: "ko", trigger: "내 서명", text: "'사랑합니다'"),
            LibraryEntry(kind: .snippet, language: "zh", trigger: "我的签名", text: "signature"),
            LibraryEntry(kind: .snippet, language: "tr", trigger: "İLETİŞİM", text: "+90 123456789"),
            LibraryEntry(kind: .snippet, language: "es", trigger: "café", text: "@cafe"),
            LibraryEntry(kind: .snippet, language: "hi", trigger: "मेरा पता", text: "नई दिल्ली"),
            LibraryEntry(kind: .replacement, language: "tr", trigger: "İzmir", text: "İZMİR")
        ]
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let suite = "local.fathertongue.library-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        var options = DictationOptions()
        options.standard.translate = true
        options.standard.style = .business
        options.standard.prompt = "DO NOT EXPORT THIS PROMPT"
        options.words = [DictationWord(heard: "FT", written: "fathertongue")]
        let oldID = options.words[0].id
        options.save(defaults)
        options = DictationOptions.load(defaults)
        precondition(options.snippets == nil && options.words[0].language == nil)
        let plan = try LibraryImport(entries: rows + [rows[0]], against: options.library)
        precondition(plan.unchanged == 2 && plan.additions == rows.count - 1 && plan.conflicts == 0)
        let merged = try plan.merging(into: options.library, overwrite: false)
        try options.replaceLibrary(with: merged)
        options.save(defaults)
        options = DictationOptions.load(defaults)
        precondition(options.words[0].id == oldID && options.standard.translate && options.standard.style == .business)
        precondition(Set(options.library.map(\.id)) == Set(rows.map(\.id)))
        for format in LibraryFile.Format.allCases {
            let data = try LibraryFile.encode(rows, format: format)
            let url = root.appending(path: "test." + format.rawValue)
            try data.write(to: url)
            let restored = try LibraryFile.read(url, snippets: false)
            precondition(restored == rows && Array(restored[4].text.utf8) == Array(body.utf8))
            let plain = String(decoding: data, as: UTF8.self)
            precondition(!plain.contains(options.standard.prompt) && !plain.contains(oldID.uuidString))
            if format != .json { precondition(plain.contains("\"'=") && plain.contains("\"'+90")) }
            let repeated = try LibraryImport(entries: restored, against: options.library)
            precondition(repeated.unchanged == rows.count && repeated.conflicts == 0 && repeated.additions == 0)
        }
        let simple = try LibraryFile.decode(Data("heard,written,language\r\ncafé,Café,FR-ca".utf8), format: .csv)
        precondition(simple == [LibraryEntry(kind: .replacement, language: "fr", trigger: "café", text: "Café")])
        let simpleTerms = try LibraryFile.decode(Data("にほん\n한국\nМосква\n中文".utf8), format: .tsv)
        precondition(simpleTerms.count == 4 && simpleTerms.allSatisfy { $0.kind == .term })
        let simpleTrigger = try LibraryFile.decode(Data("firma\t\"Calle, 3\nMadrid\"\n".utf8), format: .tsv, snippets: true)
        precondition(simpleTrigger == [LibraryEntry(kind: .snippet, trigger: "firma", text: "Calle, 3\nMadrid")])
        let minimal = try LibraryFile.decode(Data(#"{"version":1,"entries":[{"kind":"term","text":"日本語","language":"ja-JP"}]}"#.utf8), format: .json)
        precondition(minimal == [LibraryEntry(kind: .term, language: "ja", text: "日本語")])
        let conflict = LibraryEntry(kind: .snippet, language: "fr", trigger: "MA  SIGNATURE!", text: "nouveau")
        let review = try LibraryImport(entries: [conflict, rows[1]], against: rows)
        precondition(review.conflicts == 1 && review.unchanged == 1 && review.additions == 0)
        let kept = try review.merging(into: rows, overwrite: false)
        let updated = try review.merging(into: rows, overwrite: true)
        precondition(kept == rows && updated[4] == conflict && updated.count == rows.count)
        precondition((try? review.merging(into: updated, overwrite: true)) == nil)
        precondition((try? LibraryImport(entries: [conflict, rows[4]], against: [])) == nil)
        for bad in ["", "test,\"open", "a,b\nc", "a,\"x\"junk", "a,b,c,d", "text,language\nok,en\nbad,xx",
                    "kind,text\nrepl,test", "trigger,text\n!,!","trigger,text\nok,","a,\"x\u{0}\""] {
            precondition((try? LibraryFile.decode(Data(bad.utf8), format: .csv, snippets: true)) == nil, bad)
        }
        for bad in [#"{"version":2,"entries":[]}"#, #"{"entries":[]}"#, "x"] {
            precondition((try? LibraryFile.decode(Data(bad.utf8), format: .json)) == nil)
        }
        let large = Data(repeating: 65, count: LibraryFile.maxBytes + 1)
        precondition((try? LibraryFile.decode(large, format: .csv)) == nil)
        let excess = Array(repeating: rows[0], count: LibraryFile.limit + 1)
        let stored = options.library
        precondition((try? options.replaceLibrary(with: excess)) == nil && options.library == stored)
        let batch = (0..<LibraryFile.limit).map { n in
            LibraryEntry(kind: .replacement, language: "en", trigger: "item-\(n)", text: "value \(n)")
        }
        let batchData = try LibraryFile.encode(batch, format: .tsv)
        let batchDecoded = try LibraryFile.decode(batchData, format: .tsv)
        precondition(batchDecoded == batch)
        var full = DictationOptions()
        try full.replaceLibrary(with: batchDecoded)
        let largeDictionary = DictationDictionary(full.words, language: .en)
        precondition(largeDictionary.render("item-4095 and item-12").committed == "value 4095 and value 12")
        var learning = DictationLearning(directory: root)
        let proposal = LearnedSpelling.correction("コーデックスを試す", "Codexを試す")!
        learning.add([proposal], manual: [], automatic: false)
        precondition(options.approvedRules(learning).isEmpty)
        learning.approve(learning.items[0].id)
        precondition(options.approvedRules(learning) == [LibraryEntry(kind: .replacement, language: "ja", trigger: "コーデックス", text: "Codex")])
        let history = DictationEntry(app: "Test", original: "カタカナワード", output: "user@example.test",
                                     language: "ja", destination: nil, inserted: true, snippet: true)
        precondition(learning.terms([history], manual: []).isEmpty)
        func dictionary(_ lang: SpeechLanguage) -> DictationDictionary {
            options.dictionary(for: lang, profile: options.standard, learning: learning)
        }
        let fr = dictionary(.fr)
        precondition(fr.render("Ma ","signature !") == ("",body))
        precondition(fr.render("ma signature.").committed == body)
        precondition(fr.render("Ma signature est prête.").committed == "Ma signature est prête.")
        precondition(fr.render("signature").committed == "Mon nom")
        precondition(dictionary(.en).render("signature").committed == "My name")
        precondition(dictionary(.de).render("signature").committed == "signature")
        precondition(dictionary(.es).render("¡CAFE\u{301}!").committed == "@cafe")
        precondition(dictionary(.es).render("cafe").committed == "cafe")
        precondition(dictionary(.ar).render("توقيعي؟").committed == rows[7].text)
        precondition(dictionary(.ko).render("내 서명.").committed == rows[11].text)
        precondition(dictionary(.zh).render("我的签名。").committed == "signature")
        precondition(dictionary(.tr).render("iletişim").committed == rows[13].text)
        precondition(dictionary(.tr).render("izmir").committed == "İZMİR")
        precondition(dictionary(.hi).render("मेरा पता।").committed == rows[15].text)
        precondition(dictionary(.ja).render("仕事の", "署名。") == ("", rows[6].text))
        precondition(dictionary(.ja).render("仕事の署名を変えたい。").committed == "仕事の署名を変えたい。")
        precondition(dictionary(.en).render("仕事の署名").committed == "仕事の署名")
        precondition(dictionary(.en).render("open ai OPENAI ft often").committed == "OpenAI OpenAI fathertongue often")
        var changes = 0
        _ = dictionary(.en).render("open ai OpenAI ft often", onReplacement: { changes += 1 })
        precondition(changes == 2)
        _ = dictionary(.ja).render("仕事の署名。", onReplacement: { changes += 1 })
        precondition(changes == 2)
        precondition(fr.render("FT").committed == "Français")
        precondition(fr.render("open ai").committed == "open ai")
        let names = DictationNames(dictionary: fr, editor: .apple)
        let state = await names.prepare("Ma signature !")
        precondition(state == .idle && names.render("Ma signature !", "").committed == body)
        names.cancel()
        let shared = SpeechLanguage.allCases.map { LibraryEntry(kind: .snippet, language: $0.rawValue, trigger: "✔", text: $0.rawValue) }
        for lang in SpeechLanguage.allCases {
            let snippets = DictationSnippets(shared, language: lang)
            precondition(snippets.expansion("✔.") == lang.rawValue)
        }
        print("Library passed: \(SpeechLanguage.allCases.count) scopes, round trips, merge, conflicts, speech and privacy")
    }
}
