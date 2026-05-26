import SwiftUI
import ClaudeSwitchCore

/// About section of the Settings window. App icon + name + version + a
/// one-line tagline. Kept intentionally sparse.
struct AboutView: View {
    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 24)
            Image(nsImage: AppIcon.make())
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            Text("Claude Switch")
                .font(.title2.weight(.semibold))
            Text("Menu bar account switcher for Claude Code.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Text("Version \(CoreInfo.version)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            Text("An independent project. Not affiliated with Anthropic.")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .padding(.top, 2)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(
            colors: [Color(hex: "#5B7CFA").opacity(0.04),
                     Color(hex: "#7B61FF").opacity(0.04)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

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
