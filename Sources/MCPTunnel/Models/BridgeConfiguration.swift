import Foundation

/// Shared configuration consumed by the `opencode-bridge` helper. The bridge
/// watches this file, so changes apply without restarting it.
public enum BridgeConfiguration {
    public static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support
            .appendingPathComponent("MCPTunnel", isDirectory: true)
            .appendingPathComponent("opencode-bridge.json")
    }

    public static func write(allowedDirectories: [String]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var seen = Set<String>()
        let unique = allowedDirectories.filter { seen.insert($0).inserted }
        let payload: [String: Any] = ["allowedDirectories": unique]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: fileURL, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public static func read() -> [String] {
        guard let data = try? Data(contentsOf: fileURL),
              let json = try? JSONSerialization.jsonObject(with: data),
              let object = json as? [String: Any],
              let list = object["allowedDirectories"] as? [String] else { return [] }
        return list
    }
}
