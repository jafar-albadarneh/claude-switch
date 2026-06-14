import SwiftUI
import ClaudeSwitchCore

/// Diagnostics tab: claude-switch's own health checks (the things that silently
/// break bindings and switching but that Claude Code's /doctor never looks at),
/// each with a Fix button where it's safe. Plus a per-account "Run claude doctor"
/// launcher for Claude's own internal checks.
struct DiagnosticsView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .settingsTabBackground()
        .task(id: viewModel.reloadCounter) {
            await viewModel.runDiagnostics()
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Diagnostics")
                    .font(.title2.weight(.semibold))
                Text(summaryLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await viewModel.runDiagnostics() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.secondary.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .help("Re-run checks")
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private var summaryLine: String {
        let failures = viewModel.diagnostics.filter { $0.severity == .failure }.count
        let warnings = viewModel.diagnostics.filter { $0.severity == .warning }.count
        if viewModel.diagnostics.isEmpty { return "Health of shell integration, accounts, bindings, and plugins." }
        if failures == 0 && warnings == 0 { return "Everything looks healthy." }
        var parts: [String] = []
        if failures > 0 { parts.append("\(failures) issue\(failures == 1 ? "" : "s")") }
        if warnings > 0 { parts.append("\(warnings) warning\(warnings == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.diagnosticsLoadState {
        case .loading where viewModel.diagnostics.isEmpty:
            InspectorStateView(kind: .loading("Running checks…"))
        default:
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(viewModel.diagnostics) { item in
                        DiagnosticRow(item: item) { viewModel.applyDiagnosticFix(item) }
                    }
                    doctorWarning
                }
                .padding(.vertical, 8)
            }
        }
    }

    /// Why we don't surface Claude's own `/doctor` here.
    private var doctorWarning: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.top, 1)
            Text("Claude Code's own /doctor assumes one standard ~/.claude install. Its repair steps can replace the symlink and per-account config that claude-switch manages, which breaks switching. Use the checks above instead.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.06)))
        .padding(.horizontal, 14)
        .padding(.top, 12)
    }
}

// MARK: - Row

private struct DiagnosticRow: View {
    let item: DiagnosticItem
    let onFix: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(color)
                .frame(width: 18)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                Text(item.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if item.fix != nil {
                Button("Fix", action: onFix)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.secondary.opacity(0.06) : Color.clear))
        .onHover { isHovering = $0 }
        .padding(.horizontal, 12)
    }

    private var icon: String {
        switch item.severity {
        case .ok:      return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch item.severity {
        case .ok:      return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }
}
