import SwiftUI
import ClaudeSwitchCore

/// Shared controls for the MCPs and Skills tabs, matching the visual language
/// of the Accounts/Bindings rows (capsule menus, hover-fill rows, the same
/// empty-state treatment).

// MARK: - Account picker

/// The capsule profile picker cloned from BindingRow. Renders as a static
/// capsule label (no menu, no chevron) when there's only one profile, so it
/// reads as context rather than a dead dropdown.
struct ProfilePickerMenu: View {
    let profiles: [Profile]
    let selectedID: String?
    let onSelect: (String) -> Void

    private var selected: Profile? {
        profiles.first { $0.id == selectedID } ?? profiles.first
    }

    var body: some View {
        if profiles.count <= 1 {
            capsule(chevron: false)
        } else {
            Menu {
                ForEach(profiles) { profile in
                    Button {
                        onSelect(profile.id)
                    } label: {
                        HStack {
                            Image(nsImage: AvatarImage.make(
                                initials: profile.initials,
                                hex: profile.avatarColorHex, size: 16))
                            Text(profile.shownName)
                        }
                    }
                }
            } label: {
                capsule(chevron: true)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    @ViewBuilder
    private func capsule(chevron: Bool) -> some View {
        HStack(spacing: 6) {
            if let profile = selected {
                Image(nsImage: AvatarImage.make(
                    initials: profile.initials,
                    hex: profile.avatarColorHex, size: 18))
                Text(profile.shownName)
                    .font(.system(size: 12))
                    .lineLimit(1)
            } else {
                Image(systemName: "person.crop.circle")
                    .foregroundStyle(.secondary)
                Text("No account")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if chevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(Color.secondary.opacity(0.10)))
    }
}

// MARK: - Toggle row

/// One list row with a title, optional subtitle and badge, and a trailing
/// control (a switch by default). Metrics match AccountRow exactly.
struct ToggleSettingRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var isDimmed: Bool = false
    var indent: CGFloat = 0
    /// When set, a hover-revealed trash button appears before the trailing
    /// control.
    var onDelete: (() -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            if indent > 0 { Spacer().frame(width: indent) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                            .foregroundStyle(.secondary)
                    }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
                .help("Delete")
            }
            trailing()
        }
        .opacity(isDimmed ? 0.5 : 1)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.secondary.opacity(0.08) : Color.clear))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovering)
        .padding(.horizontal, 12)
    }
}

/// Convenience: a `ToggleSettingRow` whose trailing control is a small switch.
struct SwitchRow: View {
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var isDimmed: Bool = false
    var isDisabled: Bool = false
    var indent: CGFloat = 0
    var onDelete: (() -> Void)? = nil
    let isOn: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        ToggleSettingRow(
            title: title, subtitle: subtitle, badge: badge,
            isDimmed: isDimmed, indent: indent, onDelete: onDelete
        ) {
            Toggle("", isOn: Binding(get: { isOn }, set: { onToggle($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isDisabled)
        }
    }
}

// MARK: - Loading / empty / error states

/// Shared placeholder block for the MCPs/Skills tabs, in the AccountsView
/// empty-state style.
struct InspectorStateView: View {
    enum Kind {
        case loading(String)
        case empty(icon: String, title: String, message: String)
        case error(message: String, retry: () -> Void)
    }
    let kind: Kind

    var body: some View {
        VStack(spacing: 12) {
            switch kind {
            case .loading(let caption):
                ProgressView()
                    .controlSize(.small)
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .empty(let icon, let title, let message):
                Image(systemName: icon)
                    .font(.system(size: 36))
                    .foregroundStyle(.secondary)
                Text(title).font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            case .error(let message, let retry):
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 36))
                    .foregroundStyle(.orange)
                Text("Couldn't load")
                    .font(.headline)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                Button("Try Again", action: retry)
                    .controlSize(.small)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

// MARK: - Section header

/// A small uppercase label introducing a group of rows.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26)
            .padding(.top, 10).padding(.bottom, 2)
    }
}

// MARK: - Tab background + helpers

extension View {
    /// The faint diagonal gradient every Settings tab sits on.
    func settingsTabBackground() -> some View {
        background(LinearGradient(
            colors: [Color(settingsHex: "#5B7CFA").opacity(0.04),
                     Color(settingsHex: "#7B61FF").opacity(0.04)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// Shorten a path under the user's home to a leading `~`.
func homeShortenedPath(_ path: String) -> String {
    let home = NSHomeDirectory()
    return path.hasPrefix(home + "/") || path == home
        ? "~" + String(path.dropFirst(home.count))
        : path
}

extension Color {
    init(settingsHex hex: String) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        self = Color(
            red: Double((v >> 16) & 0xFF) / 255,
            green: Double((v >> 8) & 0xFF) / 255,
            blue: Double(v & 0xFF) / 255)
    }
}
