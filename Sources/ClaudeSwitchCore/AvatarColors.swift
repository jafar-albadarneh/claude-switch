import Foundation

/// Stable color picker for profile avatars. Same seed always returns the same
/// color, but the palette is varied enough that two accounts rarely collide.
public enum AvatarColors {
    public static let palette: [String] = [
        "#5B7CFA",  // blue
        "#7B61FF",  // indigo
        "#FF6B6B",  // coral
        "#52A47A",  // green
        "#E58E26",  // amber
        "#3FB7C7",  // teal
        "#C25EBA",  // magenta
        "#D24E4E",  // red
    ]

    /// FNV-1a hash so results are deterministic across processes and across
    /// Swift versions (Swift's `hashValue` is randomized per launch).
    public static func pick(seed: String) -> String {
        var h: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            h ^= UInt64(byte)
            h = h &* 1099511628211
        }
        return palette[Int(h % UInt64(palette.count))]
    }
}
