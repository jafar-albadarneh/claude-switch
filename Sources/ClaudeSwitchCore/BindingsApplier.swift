import Foundation

/// Glue between `BindingsStore`, `BindingResolver`, the profile metadata,
/// and the per-profile Keychain backup item. Decides what should happen for
/// a given cwd in env-var (parallel-binding) mode.
///
/// The decision is rendered to a shell snippet by `ParallelActivator`. The
/// CLI's `ensure-for` handler chains these:
///
///     let decision = try applier.apply(forPath: cwd)
///     print(applier.snippet(for: decision))
///
/// No global state is mutated. No `claude` process is required to be
/// stopped. The shell hook just gets fresh env vars (or unsets them).
public final class BindingsApplier {
    public enum AppliedDecision: Equatable {
        /// No binding matched this path. Shell should unset both env vars
        /// (auto-unload semantics, mirrors direnv).
        case noMatch
        /// A binding matched, but the profile it points at no longer exists.
        case missingProfile(profileID: String)
        /// A binding matched, but the per-profile Keychain backup item
        /// (`claude-switch:<id>`) wasn't found. Profile is known; token is not.
        case missingToken(profileID: String, emailAddress: String)
        /// Happy path: ready to export env vars for the next `claude` call.
        case activated(
            profileID: String,
            emailAddress: String,
            configDir: URL,
            token: String)
    }

    private let bindingsStore: BindingsStore
    private let profileStore: ProfileStore
    private let paths: Paths
    private let keychain: KeychainStore
    private let account: String

    public init(
        bindingsStore: BindingsStore,
        profileStore: ProfileStore,
        paths: Paths,
        keychain: KeychainStore,
        account: String
    ) {
        self.bindingsStore = bindingsStore
        self.profileStore = profileStore
        self.paths = paths
        self.keychain = keychain
        self.account = account
    }

    /// Resolves what should happen for `path`. Pure-ish: reads state from
    /// disk + keychain, never mutates.
    public func apply(forPath path: String) throws -> AppliedDecision {
        let bindings = try bindingsStore.load()
        guard let binding = BindingResolver.resolve(path: path, in: bindings) else {
            return .noMatch
        }
        guard let profile = try? profileStore.load(id: binding.profileID) else {
            return .missingProfile(profileID: binding.profileID)
        }
        guard let tokenData = try keychain.read(
                service: profile.keychainBackupService, account: account),
              let token = String(data: tokenData, encoding: .utf8) else {
            return .missingToken(
                profileID: profile.id, emailAddress: profile.emailAddress)
        }
        // Per-profile backup item stores the keychain blob Claude wrote.
        // For the env-var path we just need the access token string, which
        // Claude embeds as `claudeAiOauth.accessToken` inside that JSON.
        // Fall back to the raw blob if it doesn't parse (e.g. older shape).
        let oauthToken = extractAccessToken(fromKeychainPayload: token) ?? token
        return .activated(
            profileID: profile.id,
            emailAddress: profile.emailAddress,
            configDir: paths.profileConfigDir(profile.id),
            token: oauthToken)
    }

    /// Pulls just `claudeAiOauth.accessToken` out of the keychain blob if it
    /// parses as the shape Claude writes. Falls back to nil so the caller
    /// uses the raw blob (defensive against shape drift).
    private func extractAccessToken(fromKeychainPayload payload: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String,
              !token.isEmpty else { return nil }
        return token
    }

    /// Renders a decision to the shell snippet the hook will `eval`.
    public func snippet(for decision: AppliedDecision) -> String {
        switch decision {
        case .noMatch:
            return ParallelActivator.unsetSnippet()
        case .missingProfile(let id):
            return ParallelActivator.unsetSnippet()
                + ParallelActivator.comment(
                    "binding points at missing profile \(id); falling back to active account")
        case .missingToken(let id, let email):
            return ParallelActivator.unsetSnippet()
                + ParallelActivator.comment(
                    "no saved token for \(email) (\(id)); falling back to active account")
        case .activated(_, _, let configDir, let token):
            return ParallelActivator.exportSnippet(configDir: configDir, token: token)
        }
    }
}
