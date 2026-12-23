import Foundation

/// Parses a typed weight or rep count. Returns nil for anything that isn't a
/// usable number, so the caller keeps the value it already had.
enum NumberEntry {
    static let maximum = 9_999.0

    static func value(_ draft: String?) -> Double? {
        guard let draft,
              let number = Double(draft.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")),
              number.isFinite, (0...maximum).contains(number) else { return nil }
        return number
    }
}
