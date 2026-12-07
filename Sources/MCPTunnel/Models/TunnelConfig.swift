import Foundation
import Security

public struct AppProfile: Codable, Identifiable, Hashable {
    public var id: String { profileKey }
    public var name: String
    public var profileKey: String
    public var tunnelId: String
    public var apiKey: String
    public var mcpServerUrl: String
    public var mcpBearerToken: String
    public var healthPort: Int
    public var iconName: String
    public var autoStart: Bool

    private enum CodingKeys: String, CodingKey {
        case name, profileKey, tunnelId, apiKey, mcpServerUrl, mcpBearerToken, healthPort, iconName, autoStart
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        profileKey = try values.decode(String.self, forKey: .profileKey)
        tunnelId = try values.decode(String.self, forKey: .tunnelId)
        apiKey = try values.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        mcpServerUrl = try values.decode(String.self, forKey: .mcpServerUrl)
        mcpBearerToken = try values.decodeIfPresent(String.self, forKey: .mcpBearerToken) ?? ""
        healthPort = try values.decode(Int.self, forKey: .healthPort)
        iconName = try values.decode(String.self, forKey: .iconName)
        autoStart = try values.decodeIfPresent(Bool.self, forKey: .autoStart) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(profileKey, forKey: .profileKey)
        try values.encode(tunnelId, forKey: .tunnelId)
        try values.encode(mcpServerUrl, forKey: .mcpServerUrl)
        try values.encode(healthPort, forKey: .healthPort)
        try values.encode(iconName, forKey: .iconName)
        try values.encode(autoStart, forKey: .autoStart)
    }

    static func validProfileKey(_ key: String) -> Bool {
        key.range(of: #"^[a-zA-Z0-9_-]{1,80}$"#, options: .regularExpression) != nil
    }

    var endpoint: URL? {
        guard let parts = URLComponents(string: mcpServerUrl),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return nil }
        let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
        guard parts.scheme == "https" || (parts.scheme == "http" && loopback) else { return nil }
        return parts.url
    }

    public init(
        name: String,
        profileKey: String,
        tunnelId: String,
        apiKey: String,
        mcpServerUrl: String,
        mcpBearerToken: String,
        healthPort: Int = 8080,
        iconName: String = "app.badge.fill",
        autoStart: Bool = true
    ) {
        self.name = name
        self.profileKey = profileKey
        self.tunnelId = tunnelId
        self.apiKey = apiKey
        self.mcpServerUrl = mcpServerUrl
        self.mcpBearerToken = mcpBearerToken
        self.healthPort = healthPort
        self.iconName = iconName
        self.autoStart = autoStart
    }

    public var isOpenCodeBridge: Bool {
        if profileKey == "opencode" { return true }
        guard let parts = URLComponents(string: mcpServerUrl),
              let host = parts.host?.lowercased() else { return false }
        let loopback = ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)
        return loopback && parts.port == 19503
    }
}

public struct TunnelConfig: Codable {
    public var profiles: [AppProfile]
    public var activeProfileKey: String
    public var autoStartOnLaunch: Bool
    public var hasCompletedOnboarding: Bool
    public var showMenuBarIcon: Bool
    public var bridgeAllowedDirectories: [String]

    public static let editsProfile = AppProfile(
        name: "Edits (MetaPilot)",
        profileKey: "metapilot",
        tunnelId: "",
        apiKey: "",
        mcpServerUrl: "http://127.0.0.1:19501/mcp",
        mcpBearerToken: "",
        healthPort: 8080,
        iconName: "film"
    )

    public static let defaultConfig = TunnelConfig(
        profiles: [editsProfile],
        activeProfileKey: "metapilot",
        autoStartOnLaunch: false,
        hasCompletedOnboarding: false,
        showMenuBarIcon: true
    )

    public init(
        profiles: [AppProfile] = [editsProfile],
        activeProfileKey: String = "metapilot",
        autoStartOnLaunch: Bool = false,
        hasCompletedOnboarding: Bool = false,
        showMenuBarIcon: Bool = true,
        bridgeAllowedDirectories: [String] = []
    ) {
        self.profiles = profiles
        self.activeProfileKey = activeProfileKey
        self.autoStartOnLaunch = autoStartOnLaunch
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.showMenuBarIcon = showMenuBarIcon
        self.bridgeAllowedDirectories = bridgeAllowedDirectories
    }

    enum CodingKeys: String, CodingKey {
        case profiles, activeProfileKey, autoStartOnLaunch, hasCompletedOnboarding, showMenuBarIcon,
             bridgeAllowedDirectories
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try container.decodeIfPresent([AppProfile].self, forKey: .profiles) ?? [Self.editsProfile]
        activeProfileKey = try container.decodeIfPresent(String.self, forKey: .activeProfileKey) ?? "metapilot"
        autoStartOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .autoStartOnLaunch) ?? false
        hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        showMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        bridgeAllowedDirectories = try container.decodeIfPresent([String].self, forKey: .bridgeAllowedDirectories) ?? []
    }

    public var activeProfile: AppProfile {
        get {
            profiles.first(where: { $0.profileKey == activeProfileKey }) ?? profiles.first ?? Self.editsProfile
        }
        set {
            if let idx = profiles.firstIndex(where: { $0.profileKey == newValue.profileKey }) {
                profiles[idx] = newValue
            } else {
                profiles.append(newValue)
            }
            activeProfileKey = newValue.profileKey
        }
    }

    private static let userDefaultsKey = "com.mcptunnel.config.v2"

    public static func load() throws -> TunnelConfig {
        guard let data = UserDefaults.standard.data(forKey: userDefaultsKey) else { return defaultConfig }
        var config = try JSONDecoder().decode(TunnelConfig.self, from: data)
        let legacyProfiles = config.profiles.filter { !$0.apiKey.isEmpty || !$0.mcpBearerToken.isEmpty }
        let credentials = try readCredentials()
        for index in config.profiles.indices {
            let key = config.profiles[index].profileKey
            if let saved = credentials[key] {
                if config.profiles[index].apiKey.isEmpty { config.profiles[index].apiKey = saved.apiKey }
                if config.profiles[index].mcpBearerToken.isEmpty {
                    config.profiles[index].mcpBearerToken = saved.bearerToken
                }
            }
        }

        if !legacyProfiles.isEmpty {
            try config.persistCredentials()
            for profile in legacyProfiles {
                try removeLegacyConfig(for: profile)
            }
            try config.persistPreferences()
        }
        return config
    }

    public func save() throws {
        try persistCredentials()
        try persistPreferences()
    }

    private func persistPreferences() throws {
        let data = try JSONEncoder().encode(self)
        UserDefaults.standard.set(data, forKey: Self.userDefaultsKey)
    }

    private static var cachedCredentials: [String: Credentials]?

    private func persistCredentials() throws {
        var credentials: [String: Credentials] = [:]
        for profile in profiles where credentials[profile.profileKey] == nil {
            credentials[profile.profileKey] = Credentials(apiKey: profile.apiKey, bearerToken: profile.mcpBearerToken)
        }
        credentials = credentials.filter { !$0.value.isEmpty }
        if let cached = Self.cachedCredentials, cached == credentials {
            return
        }
        if try Self.readCredentials() != credentials {
            try Self.writeCredentials(credentials)
        }
        Self.cachedCredentials = credentials
    }

    private struct Credentials: Codable, Equatable {
        let apiKey: String
        let bearerToken: String
        var isEmpty: Bool { apiKey.isEmpty && bearerToken.isEmpty }
    }

    private struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            "MCP Tunnel could not access its Keychain item (\(status)). Unlock your login keychain and reopen the app."
        }
    }

    private static var keychainQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.uros.mcptunnel",
            kSecAttrAccount as String: "profile-credentials"
        ]
    }

    private static func readCredentials() throws -> [String: Credentials] {
        if let cached = cachedCredentials {
            return cached
        }
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            cachedCredentials = [:]
            return [:]
        }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        let creds = try JSONDecoder().decode([String: Credentials].self, from: data)
        cachedCredentials = creds
        return creds
    }

    private static func writeCredentials(_ credentials: [String: Credentials]) throws {
        cachedCredentials = credentials
        let query = keychainQuery
        let data = try JSONEncoder().encode(credentials)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private static func removeLegacyConfig(for profile: AppProfile) throws {
        guard AppProfile.validProfileKey(profile.profileKey) else { return }
        let configDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/tunnel-client", isDirectory: true)
        let file = configDir.appendingPathComponent("\(profile.profileKey).yaml")
        guard let resource = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              resource.isRegularFile == true, resource.isSymbolicLink != true else { return }
        let yaml = """
config_version: 1
control_plane:
  base_url: "https://api.openai.com"
  tunnel_id: "\(profile.tunnelId)"
  api_key: "\(profile.apiKey)"
health:
  listen_addr: "127.0.0.1:\(profile.healthPort)"
admin_ui:
  open_browser: false
log:
  level: info
  format: json
mcp:
  server_urls:
    - channel: main
      url: "\(profile.mcpServerUrl)"
"""
        if try Data(contentsOf: file) == Data(yaml.utf8) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
