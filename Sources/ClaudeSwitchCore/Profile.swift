import Foundation

/// A saved Claude account: a fully isolated `~/.claude` world plus the identity
/// metadata we show in the menu. The actual OAuth token is not stored here; it
/// lives in the Keychain under `keychainBackupService`.
public struct Profile: Codable, Equatable, Identifiable {
    public var id: String
    public var emailAddress: String
    public var displayName: String?
    public var organizationName: String?
    public var planLabel: String?
    public var accountUuid: String?
    public var createdAt: Date
    public var avatarColorHex: String
    /// User-supplied display name override. Takes precedence over `displayName`
    /// (the value Claude pulled from the OAuth profile) for menu rendering.
    /// Empty/whitespace values are treated as "no override".
    public var customName: String?

    public init(
        id: String,
        emailAddress: String,
        displayName: String? = nil,
        organizationName: String? = nil,
        planLabel: String? = nil,
        accountUuid: String? = nil,
        createdAt: Date = Date(),
        avatarColorHex: String = "#8E8E93",
        customName: String? = nil
    ) {
        self.id = id
        self.emailAddress = emailAddress
        self.displayName = displayName
        self.organizationName = organizationName
        self.planLabel = planLabel
        self.accountUuid = accountUuid
        self.createdAt = createdAt
        self.avatarColorHex = avatarColorHex
        self.customName = customName
    }

    /// The name shown in the menu: custom rename if set, otherwise Claude's
    /// own displayName, otherwise the email address.
    public var shownName: String {
        if let name = customName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        if let display = displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !display.isEmpty {
            return display
        }
        return emailAddress
    }

    /// Keychain service name holding this profile's saved OAuth token blob.
    public var keychainBackupService: String { "claude-switch:\(id)" }

    /// One or two uppercase letters for the avatar circle, like the Tailscale rows.
    public var initials: String {
        if let name = displayName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            let words = name.split(separator: " ")
            if words.count >= 2 {
                return (words[0].prefix(1) + words[1].prefix(1)).uppercased()
            }
            return name.prefix(1).uppercased()
        }
        return emailAddress.prefix(1).uppercased()
    }
}
