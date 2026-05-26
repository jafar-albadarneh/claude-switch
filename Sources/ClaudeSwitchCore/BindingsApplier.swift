import Foundation

/// Glue between `BindingsStore`, `BindingResolver`, the active-profile state,
/// the running-Claude guard, and a switcher closure. Returns a typed
/// `AppliedDecision` so the CLI can decide what (if anything) to print and
/// the menu UI can render the same outcomes consistently.
public final class BindingsApplier {
    public enum AppliedDecision: Equatable {
        case noMatch
        case alreadyActive
        case missingProfile(profileID: String)
        case claudeRunningSkipped(profileID: String)
        case switched(profileID: String, emailAddress: String)
    }

    public typealias Switcher = (String) throws -> Void

    private let bindingsStore: BindingsStore
    private let profileStore: ProfileStore
    private let switcher: Switcher
    private let isClaudeRunning: () -> Bool

    public init(
        bindingsStore: BindingsStore,
        profileStore: ProfileStore,
        switcher: @escaping Switcher,
        isClaudeRunning: @escaping () -> Bool
    ) {
        self.bindingsStore = bindingsStore
        self.profileStore = profileStore
        self.switcher = switcher
        self.isClaudeRunning = isClaudeRunning
    }

    public func apply(forPath path: String) throws -> AppliedDecision {
        let bindings = try bindingsStore.load()
        guard let binding = BindingResolver.resolve(path: path, in: bindings) else {
            return .noMatch
        }
        let active = try profileStore.activeProfileID()
        if active == binding.profileID { return .alreadyActive }

        guard let target = try? profileStore.load(id: binding.profileID) else {
            return .missingProfile(profileID: binding.profileID)
        }
        if isClaudeRunning() {
            return .claudeRunningSkipped(profileID: target.id)
        }
        try switcher(target.id)
        return .switched(profileID: target.id, emailAddress: target.emailAddress)
    }
}
