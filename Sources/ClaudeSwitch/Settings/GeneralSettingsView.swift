import SwiftUI
import ClaudeSwitchCore

/// App-level toggles and "show me where" actions. Each row mirrors the
/// macOS System Settings style: a leading label, trailing control, and an
/// optional caption beneath. Toggles are bound to the view model's
/// @Published flags so they reflect external changes too.
struct GeneralSettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    launchAtLoginRow
                    shellIntegrationRow
                    Divider().padding(.horizontal, -4)
                    cliLocationRow
                    profilesFolderRow
                    diagnosticLogRow
                }
                .padding(20)
            }
        }
        .background(LinearGradient(
            colors: [Color(hex: "#5B7CFA").opacity(0.04),
                     Color(hex: "#7B61FF").opacity(0.04)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("General")
                .font(.title2.weight(.semibold))
            Text("Per-machine preferences and diagnostic helpers.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    // MARK: - Rows

    private var launchAtLoginRow: some View {
        SettingRow(title: "Launch at Login",
                   caption: "Open Claude Switch automatically when you log in.") {
            Toggle("", isOn: Binding(
                get: { viewModel.launchAtLoginEnabled },
                set: { _ in viewModel.toggleLaunchAtLogin() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private var shellIntegrationRow: some View {
        SettingRow(
            title: "Shell Integration",
            caption: viewModel.shellIntegrationInstalled
                ? "Installed — bindings switch the active account on cd."
                : "Not installed — bindings won't auto-fire on cd."
        ) {
            Toggle("", isOn: Binding(
                get: { viewModel.shellIntegrationInstalled },
                set: { _ in viewModel.toggleShellIntegration() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private var cliLocationRow: some View {
        SettingRow(title: "claude-switch CLI",
                   caption: viewModel.cliPath) {
            Button("Reveal") { viewModel.revealCLI() }
                .controlSize(.small)
        }
    }

    private var profilesFolderRow: some View {
        SettingRow(title: "Profiles Folder",
                   caption: "Per-account .claude worlds and Keychain backups.") {
            Button("Open") { viewModel.revealProfilesInFinder() }
                .controlSize(.small)
        }
    }

    private var diagnosticLogRow: some View {
        SettingRow(title: "Diagnostic Log",
                   caption: "Subprocess + post-login state captures. No raw tokens.") {
            Button("Open") { viewModel.openDiagnosticLog() }
                .controlSize(.small)
        }
    }
}

// MARK: - SettingRow

private struct SettingRow<Trailing: View>: View {
    let title: String
    let caption: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let caption {
                    Text(caption)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

// MARK: - Color hex

private extension Color {
    init(hex: String) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        self = Color(
            red: Double((v >> 16) & 0xFF) / 255,
            green: Double((v >> 8) & 0xFF) / 255,
            blue: Double(v & 0xFF) / 255)
    }
}
