import Foundation

/// One non-secret bridge client ID per installation, independent of paired machines.
@MainActor
public enum PairingIdentity {
    public static func clientId(in root: URL = .applicationSupportDirectory) throws -> String {
        var directory = root.appending(path: "Pairing", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)

        let file = directory.appending(path: "client-id")
        do {
            return try String(contentsOf: file, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            let id = UUID().uuidString
            try id.write(to: file, atomically: true, encoding: .utf8)
            return id
        }
    }
}
