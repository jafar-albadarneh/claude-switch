import SwiftUI
import UniformTypeIdentifiers
import ClaudeSwitchCore

/// The polished bindings management window. Pure SwiftUI, hosted in an
/// `NSWindow` by `SettingsWindowController`.
struct BindingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var isTargetedByDrop: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if viewModel.bindings.isEmpty {
                emptyState
            } else {
                bindingsList
            }
            Divider()
            footer
        }
        .frame(minWidth: 520, minHeight: 360)
        .background(LinearGradient(
            colors: [Color(hex: "#5B7CFA").opacity(0.04),
                     Color(hex: "#7B61FF").opacity(0.04)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
        .onDrop(
            of: [.fileURL], isTargeted: $isTargetedByDrop,
            perform: handleDrop)
        .overlay(dropOverlay)
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Repo Bindings")
                    .font(.title2.weight(.semibold))
                Text("Bind a folder to an account. Claude Switch flips when you cd into it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: pickFolderToAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.accentColor))
                    .foregroundColor(.white)
            }
            .buttonStyle(.plain)
            .help("Add binding…")
            .disabled(viewModel.profiles.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var bindingsList: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(viewModel.bindings, id: \.prefix) { binding in
                    BindingRow(viewModel: viewModel, binding: binding)
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)))
                }
            }
            .padding(.vertical, 8)
            .animation(.easeInOut(duration: 0.18), value: viewModel.bindings)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(.secondary)
            Text("No bindings yet")
                .font(.headline)
            Text("Drop a folder here, or click +.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if viewModel.profiles.isEmpty {
                Text("Add an account first from the menu bar.")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Toggle(isOn: Binding(
                get: { viewModel.shellIntegrationInstalled },
                set: { _ in viewModel.toggleShellIntegration() }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Shell integration")
                        .font(.system(size: 12, weight: .medium))
                    Text(viewModel.shellIntegrationInstalled
                         ? "Installed — bindings switch on cd"
                         : "Not installed — switches won't auto-fire on cd")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            Spacer()
            Button("Show CLI Location") {
                let url = URL(fileURLWithPath: viewModel.cliPath)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .font(.system(size: 11))
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(NSColor.windowBackgroundColor).opacity(0.6))
    }

    private var dropOverlay: some View {
        Group {
            if isTargetedByDrop {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(
                        RoundedRectangle(cornerRadius: 18)
                            .fill(Color.accentColor.opacity(0.08)))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Actions

    private func pickFolderToAdd() {
        guard let firstProfile = viewModel.profiles.first else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Bind"
        panel.message = "Pick a folder to bind. Any sub-path under it will use the chosen account."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        viewModel.addBinding(
            path: url.path,
            profileID: firstProfile.id)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let firstProfile = viewModel.profiles.first else { return false }
        var anyHandled = false
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            anyHandled = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url = url else { return }
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(
                    atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return }
                Task { @MainActor in
                    viewModel.addBinding(path: url.path, profileID: firstProfile.id)
                }
            }
        }
        return anyHandled
    }
}

// MARK: - Row

private struct BindingRow: View {
    @ObservedObject var viewModel: SettingsViewModel
    let binding: RepoBinding
    @State private var isHovering: Bool = false
    @State private var labelDraft: String = ""

    private var profile: Profile? {
        viewModel.profiles.first { $0.id == binding.profileID }
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(homeShortened(binding.prefix))
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let label = binding.label, !label.isEmpty {
                    Text(label)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)

            Menu {
                ForEach(viewModel.profiles) { profile in
                    Button {
                        viewModel.setBindingProfile(
                            forPrefix: binding.prefix, profileID: profile.id)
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
                HStack(spacing: 6) {
                    if let profile = profile {
                        Image(nsImage: AvatarImage.make(
                            initials: profile.initials,
                            hex: profile.avatarColorHex, size: 18))
                        Text(profile.shownName)
                            .font(.system(size: 12))
                            .lineLimit(1)
                    } else {
                        Image(systemName: "questionmark.circle")
                            .foregroundColor(.orange)
                        Text("(profile removed)")
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.secondary.opacity(0.10)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button(role: .destructive) {
                viewModel.removeBinding(prefix: binding.prefix)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .opacity(isHovering ? 1 : 0)
            .help("Remove binding")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.secondary.opacity(0.08) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovering)
        .padding(.horizontal, 12)
    }

    private func homeShortened(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") || path == home
            ? "~" + String(path.dropFirst(home.count))
            : path
    }
}

// MARK: - Color hex helper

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
