import SwiftUI

/// Read-only weight unit for display surfaces. `AppShell` injects it from
/// `SettingsStore`; the `.kg` default lets previews and tests render without it.
private struct WeightUnitKey: EnvironmentKey {
    static let defaultValue: Units = .kg
}

extension EnvironmentValues {
    var weightUnit: Units {
        get { self[WeightUnitKey.self] }
        set { self[WeightUnitKey.self] = newValue }
    }
}
