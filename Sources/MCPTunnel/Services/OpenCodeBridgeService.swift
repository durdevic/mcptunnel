import Foundation
import Darwin

enum OpenCodeBridgeService {
    enum Health {
        case ready
        case unavailable
        case unexpectedResponse
    }

    private struct HealthResponse: Decodable {
        let ok: Bool
        let bridge: String
        let opencode: OpenCodeStatus

        struct OpenCodeStatus: Decodable {
            let ready: Bool
        }
    }

    static func healthURL(for profile: AppProfile) -> URL? {
        guard profile.isOpenCodeBridge, let endpoint = profile.endpoint,
              var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              parts.scheme == "http", parts.path == "/mcp",
              let host = parts.host?.lowercased(),
              ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) else { return nil }
        parts.path = "/healthz"
        parts.query = nil
        return parts.url
    }

    static func health(at url: URL) async -> Health {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 2
        guard let (data, response) = try? await URLSession.shared.data(for: request) else {
            return .unavailable
        }
        guard response.url == url, let response = response as? HTTPURLResponse,
              let health = try? JSONDecoder().decode(HealthResponse.self, from: data) else {
            return .unexpectedResponse
        }
        return response.statusCode == 200 && health.ok && health.opencode.ready ? .ready : .unavailable
    }

    static func kickstart() async -> Bool {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["kickstart", "-k", "gui/\(getuid())/io.mcptunnel.opencode-bridge"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { process in
                continuation.resume(returning: process.terminationStatus == 0)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: false)
            }
        }
    }
}
