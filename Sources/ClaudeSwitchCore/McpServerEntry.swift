import Foundation

/// Which configuration layer an MCP toggle acts on.
public enum McpScope: Equatable, Hashable {
    /// The account's `~/.claude.json` top-level `mcpServers`.
    case user
    /// A specific project's `.mcp.json`, toggled per-account via the
    /// `enabledMcpjsonServers` / `disabledMcpjsonServers` arrays in the
    /// account's `.claude.json` under `projects[path]`.
    case project(path: String)
}

/// Where a listed MCP server is defined. Drives the row's badge and whether the
/// toggle is live or read-only.
public enum McpOrigin: Equatable {
    /// Enabled user-scope server, defined in `.claude.json` `mcpServers`.
    case userConfig
    /// User-scope server we toggled off and stashed in `disabled-mcp.json`.
    case stashed
    /// Project server defined in the repo's `.mcp.json`.
    case projectMcpJson
    /// Local-scope server in `.claude.json` `projects[path].mcpServers`.
    /// Listed read-only in v1.
    case projectLocal
}

/// Per-account, per-project enablement of a `.mcp.json` server. `undecided`
/// means Claude has not yet recorded an approval choice for this account (the
/// name is in neither the enabled nor the disabled array); the UI renders it
/// as off and a toggle-on writes it into the enabled array.
public enum McpEnablement: Equatable {
    case enabled
    case disabled
    case undecided
}

/// A single MCP server as shown in one row of the MCPs tab. Raw definitions are
/// deliberately not carried here (the service re-reads them at toggle time) so
/// the entry stays a clean `Equatable` value for SwiftUI diffing.
public struct McpServerEntry: Equatable, Identifiable {
    public var name: String
    public var scope: McpScope
    public var origin: McpOrigin
    public var enablement: McpEnablement
    /// Transport label for the subtitle: "stdio" / "http" / "sse" when known.
    public var transport: String?
    /// Human detail for the subtitle: the command line or the URL.
    public var detail: String?
    /// False for read-only rows (`.projectLocal`, and user servers surfaced
    /// inside a project scope).
    public var isToggleable: Bool

    public init(
        name: String,
        scope: McpScope,
        origin: McpOrigin,
        enablement: McpEnablement,
        transport: String? = nil,
        detail: String? = nil,
        isToggleable: Bool = true
    ) {
        self.name = name
        self.scope = scope
        self.origin = origin
        self.enablement = enablement
        self.transport = transport
        self.detail = detail
        self.isToggleable = isToggleable
    }

    /// True when the row's switch should read as "on".
    public var isOn: Bool { enablement == .enabled }

    /// Scope-qualified so the same server name at user and project scope are
    /// distinct rows.
    public var id: String {
        switch scope {
        case .user: return "user:\(name)"
        case .project(let path): return "project:\(path):\(name)"
        }
    }
}
