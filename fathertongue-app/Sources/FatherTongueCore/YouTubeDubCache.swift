import Darwin
import Foundation

// Older versions wrote Supertonic PCM files regardless of history settings.
// Only offer inventory and explicit removal. Never read a clip into playback.
package actor YouTubeDubCache {
    private let directory: URL

    package init(directory: URL = URL.applicationSupportDirectory
        .appending(path: "fathertongue/YouTube Audio/Supertonic 3", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    private func files() throws -> [URL] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        var root = directory
        for _ in 0..<3 {
            let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw CocoaError(.fileReadNoPermission)
            }
            root.deleteLastPathComponent()
        }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)).filter {
            guard $0.lastPathComponent.wholeMatch(of: /[a-f0-9]{64}\.pcm/) != nil else { return false }
            let values = try $0.resourceValues(forKeys: keys)
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
    }

    package func byteCount() throws -> Int64 {
        try files().reduce(Int64(0)) { partial, file in
            partial + Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
    }

    package func clear() throws {
        for file in try files() {
            if unlink(file.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteUnknown) }
        }
    }
}
