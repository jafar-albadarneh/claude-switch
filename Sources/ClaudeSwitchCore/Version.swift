import Foundation

/// Version identifier for the Claude Switch core engine. The enum used to
/// be called `ClaudeSwitchCore` but that collided with the module name once
/// we needed to qualify nested types from app code (e.g. `ClaudeSwitchCore.Binding`).
public enum CoreInfo {
    public static let version = "0.3.0"
}
