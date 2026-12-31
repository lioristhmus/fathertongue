import Darwin
import FatherTongueCore
import Foundation

@main
struct AudioProbe {
    @MainActor
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            switch arguments.first {
            case "check":
                try await PhaseValidation.readiness()
            case "fixture":
                if arguments.dropFirst().contains("--prepare") {
                    for pair in LanguagePair.validationPairs { try await SpeechInput.downloadModel(for: pair) }
                }
                try await PhaseValidation.fixture()
            case "tap" where arguments.count >= 2:
                try await PhaseValidation.tap(app: arguments[1], mute: arguments.dropFirst(2).contains("--mute"))
            case "listen" where arguments.count >= 2:
                try await PhaseValidation.listen(app: arguments[1], mute: arguments.dropFirst(2).contains("--mute"))
            case "route" where arguments.count == 2:
                try await PhaseValidation.route(uid: arguments[1])
            case "backlog":
                try await PhaseValidation.playbackBackpressure()
            case "write-fixture" where arguments.count == 2:
                try await PhaseValidation.writeFixture(at: URL(fileURLWithPath: arguments[1]))
            default:
                print("audio-probe check | fixture [--prepare] | tap APP [--mute] | listen APP [--mute] | route UID | backlog | write-fixture PATH")
            }
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
