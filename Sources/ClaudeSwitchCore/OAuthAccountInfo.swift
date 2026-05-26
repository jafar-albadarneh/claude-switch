import Foundation

/// Identity fields we extract from a Claude Code `~/.claude.json` `oauthAccount`
/// block (or from `claude auth status --json` after a login). Tokens are not
/// included here, they live in the Keychain.
public struct OAuthAccountInfo: Equatable {
    public var emailAddress: String
    public var displayName: String?
    public var organizationName: String?
    public var accountUuid: String?
    public var planLabel: String?

    public init(
        emailAddress: String,
        displayName: String? = nil,
        organizationName: String? = nil,
        accountUuid: String? = nil,
        planLabel: String? = nil
    ) {
        self.emailAddress = emailAddress
        self.displayName = displayName
        self.organizationName = organizationName
        self.accountUuid = accountUuid
        self.planLabel = planLabel
    }
}

/// Reads OAuth identity from `~/.claude.json`. Injected into `SetupMigrator`
/// so tests can supply a fake without needing real JSON on disk.
public typealias OAuthAccountReader = (URL) throws -> OAuthAccountInfo?
