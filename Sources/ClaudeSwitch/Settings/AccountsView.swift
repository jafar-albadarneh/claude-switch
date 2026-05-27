import SwiftUI
import ClaudeSwitchCore

/// Accounts section of the Settings window. List of profiles with click-to-
/// switch, a per-row "…" menu for Rename / Remove / Stop managing, and a
/// footer with Add account + Adopt current Claude account.
struct AccountsView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .background(LinearGradient(
            colors: [Color(hex: "#5B7CFA").opacity(0.04),
                     Color(hex: "#7B61FF").opacity(0.04)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Accounts")
                    .font(.title2.weight(.semibold))
                Text("The default account used by any terminal outside a bound folder. Click a row to switch the default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                viewModel.addAccount()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.accentColor))
                    .foregroundColor(.white)
            }
            .buttonStyle(.plain)
            .help("Add account…")
            .disabled(viewModel.isBusy)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.profiles.isEmpty {
            emptyState
        } else {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(viewModel.profiles) { profile in
                        AccountRow(viewModel: viewModel, profile: profile)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("No accounts yet").font(.headline)
            Text("Adopt your current Claude account, or add a new one.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private var footer: some View {
        HStack {
            if viewModel.activeProfileID == nil {
                Button("Adopt current Claude account…") {
                    viewModel.adoptCurrentClaudeAccount()
                }
                .disabled(viewModel.isBusy)
            }
            Spacer()
            Button("Add account…") { viewModel.addAccount() }
                .disabled(viewModel.isBusy)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Color(NSColor.windowBackgroundColor).opacity(0.6))
    }
}

// MARK: - Row

private struct AccountRow: View {
    @ObservedObject var viewModel: SettingsViewModel
    let profile: Profile
    @State private var isHovering: Bool = false

    private var isActive: Bool { profile.id == viewModel.activeProfileID }

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: AvatarImage.make(
                initials: profile.initials,
                hex: profile.avatarColorHex, size: 32))
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(profile.shownName)
                        .font(.system(size: 13, weight: .medium))
                    if isActive {
                        Text("DEFAULT")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor))
                            .help("Used by terminals that aren't inside a bound folder.")
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)

            if !isActive {
                Button("Switch") { viewModel.attemptSwitch(to: profile.id) }
                    .controlSize(.small)
                    .opacity(isHovering ? 1 : 0)
            }

            Menu {
                Button("Rename…") { viewModel.renameProfile(profile) }
                if isActive {
                    Button("Stop managing this account…") {
                        viewModel.unmanage(profile)
                    }
                }
                Divider()
                Button("Remove account…", role: .destructive) {
                    viewModel.removeProfile(profile)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(rowBackground)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(count: 2) {
            if !isActive { viewModel.attemptSwitch(to: profile.id) }
        }
        .animation(.easeInOut(duration: 0.12), value: isHovering)
        .padding(.horizontal, 12)
    }

    private var rowBackground: Color {
        if isActive { return Color.accentColor.opacity(0.10) }
        if isHovering { return Color.secondary.opacity(0.08) }
        return Color.clear
    }

    private var subtitle: String {
        var parts = [profile.emailAddress]
        if let plan = profile.planLabel, !plan.isEmpty { parts.append(plan) }
        if let quota = viewModel.quotaCache[profile.id] {
            parts.append("5h \(percent(quota.fiveHourUtilization))")
            parts.append("7d \(percent(quota.sevenDayUtilization))")
        }
        return parts.joined(separator: " · ")
    }

    private func percent(_ v: Double) -> String {
        if v <= 0 { return "0%" }
        if v >= 10 { return "\(Int(v.rounded()))%" }
        return String(format: "%.1f%%", v)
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
