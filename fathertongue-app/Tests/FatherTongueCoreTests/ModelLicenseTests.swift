import Foundation
import FatherTongueCore

extension CoreTests {
    static func testModelLicenses() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let licenses = [ModelLicense.haas, .supertonic, .laya] +
            RecognitionModel.allCases.compactMap(\.license) +
            WritingModel.allCases.filter { !$0.isCustom }.compactMap(\.license) +
            TranslationEngine.allCases.compactMap(\.license)
        for license in licenses {
            try expect(license.source.host, "huggingface.co")
            try expect(license.terms.scheme, "https")
            try expect(license.approved(in: folder), !license.needsAgreement)
        }
        try expect(RecognitionModel.apple.license, nil)
        try expect(WritingModel.apple.license, nil)
        try expect(TranslationEngine.apple.license, nil)
        try expect(ModelLicense.haas.rule, .apache)
        try expect(WritingModel.qwen9.license?.rule, .apache)
        try expect(ModelLicense.laya.rule, .apache)
        try expect(RecognitionModel.largeV3TurboQ5.license?.rule, .mit)
        try expect(ModelLicense.supertonic.rule, .rail)
        try expect(TranslationEngine.translateGemma.license?.rule, .gemma)
        try expect(TranslationEngine.translateGemma12.license?.rule, .gemma)
        for engine in [TranslationEngine.plamo08, .plamo2, .plamo8, .translateGemma, .translateGemma12] {
            guard let license = engine.license else { throw AudioFailure("Missing terms") }
            try expect(Array(engine.downloadArguments.prefix(2)), [license.repository, license.revision])
            try expect(license.needsAgreement, true)
        }
        let gemma = TranslationEngine.translateGemma.license!
        let cache = folder.appending(path: ".cache/huggingface/download")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let marker = folder.appending(path: "ready")
        let weights = ["model.safetensors"]
        let meta = cache.appending(path: weights[0] + ".metadata")
        func matched() -> Bool { gemma.matchesSnapshot(marker: marker, directory: folder, weights: weights) }
        try expect(matched(), false)
        try "".write(to: marker, atomically: true, encoding: .utf8)
        try expect(matched(), false)
        try "previous".write(to: meta, atomically: true, encoding: .utf8)
        try expect(matched(), false)
        try (gemma.revision + "\nother metadata").write(to: meta, atomically: true, encoding: .utf8)
        try expect(matched(), true)
        try "obsolete".write(to: marker, atomically: true, encoding: .utf8)
        try expect(matched(), false)
        try gemma.revision.write(to: marker, atomically: true, encoding: .utf8)
        try expect(matched(), true)
        try expect(gemma.approved(in: folder), false)

        let first = TranslationEngine.plamo08.license!
        try expect(first.rule, .plamo)
        try first.accept(in: folder)
        try expect(first.approved(in: folder), true)
        try expect(TranslationEngine.plamo2.license!.approved(in: folder), false)
        let record = folder.appending(path: "pfnet--plamo-3-translate-0.8b-MLX-4bit@" + first.revision + ".txt")
        try expect(try String(contentsOf: record, encoding: .utf8), "plamo-2026-11-17-v1")
        try "obsolete".write(to: record, atomically: true, encoding: .utf8)
        try expect(first.approved(in: folder), false)
        let new = ModelLicense(repository: first.repository, revision: String(repeating: "a", count: 40))
        try expect(new.rule, .unreviewed)
        try expect(new.approved(in: folder), false)
        try new.accept(in: folder)
        try expect(new.approved(in: folder), true)
        let other = ModelLicense(repository: "other/model", revision: new.revision)
        try expect(other.approved(in: folder), false)
        try expect(first.approved(in: folder), false)
    }
}
