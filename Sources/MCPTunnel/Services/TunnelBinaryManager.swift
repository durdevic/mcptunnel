import Foundation
import Combine

public class TunnelBinaryManager: ObservableObject {
    public static let shared = TunnelBinaryManager()

    @Published public var installedVersion: String = "v0.0.21"
    @Published public var latestVersion: String? = nil
    @Published public var isCheckingUpdates: Bool = false
    @Published public var isUpdating: Bool = false
    @Published public var updateError: String? = nil

    @Published public var isCheckingAppUpdates: Bool = false
    @Published public var latestAppVersion: String? = nil

    public var currentAppVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        return v.hasPrefix("v") ? v : "v\(v)"
    }

    public var resolvedBinaryURL: URL? {
        guard let url = Bundle.main.url(forResource: "tunnel-client", withExtension: nil),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    public var hasAppUpdate: Bool {
        guard let latest = latestAppVersion else { return false }
        return currentAppVersion.compare(latest, options: .numeric) == .orderedAscending
    }

    // Check GitHub releases for openai/tunnel-client
    public func checkForUpdates() {
        guard let url = URL(string: "https://api.github.com/repos/openai/tunnel-client/releases/latest") else { return }
        isCheckingUpdates = true
        updateError = nil

        var request = URLRequest(url: url)
        request.setValue("MCPTunnel-MacApp", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                self?.isCheckingUpdates = false
                guard let self = self, let data = data, error == nil else {
                    self?.updateError = error?.localizedDescription
                    return
                }

                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let tagName = json["tag_name"] as? String {
                    self.latestVersion = tagName
                }
            }
        }.resume()
    }

    // Check GitHub releases for durdevic/mcptunnel
    public func checkForAppUpdates() {
        guard let url = URL(string: "https://api.github.com/repos/durdevic/mcptunnel/releases/latest") else { return }
        guard !isCheckingAppUpdates else { return }
        isCheckingAppUpdates = true
        var request = URLRequest(url: url)
        request.setValue("MCPTunnel-MacApp", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.isCheckingAppUpdates = false
                guard let self = self, let data = data, error == nil,
                      (response as? HTTPURLResponse)?.statusCode == 200 else { return }
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let tagName = json["tag_name"] as? String {
                    self.latestAppVersion = tagName
                }
            }
        }.resume()
    }
}
