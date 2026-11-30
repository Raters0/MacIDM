import SwiftUI

/// One figure in the task detail pane's stat row (product-spec §4.0): a
/// monospaced value over a small secondary label, with no background of its
/// own. Grey tiles side by side read heavy and repeated the menu-bar panel,
/// so the detail pane separates figures with short hairlines instead.
/// Static; the caller passes already formatted values and nothing animates.
struct DetailStatTile: View {
    let label: LocalizedStringKey
    let value: String

    private var parts: (number: String, unit: String?) {
        DetailStatTile.split(value)
    }

    /// Splits a formatted value such as "14.3 MB/s" into its number and
    /// unit at the last space; values without one ("00:32", "—") stay whole.
    nonisolated static func split(_ value: String) -> (number: String, unit: String?) {
        guard let space = value.lastIndex(of: " ") else { return (value, nil) }
        let number = String(value[..<space])
        let unit = String(value[value.index(after: space)...])
        guard !number.isEmpty, !unit.isEmpty, number.first?.isNumber == true else { return (value, nil) }
        return (number, unit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            // Number and unit are set separately: three tiles share a
            // narrow pane, and a single 17 pt string either truncated
            // ("14.3 MB…") or shrank by a different factor per tile. The
            // number keeps one fixed size in every tile; the unit is small.
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(parts.number)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if let unit = parts.unit {
                    Text(unit)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .textSelection(.enabled)
            Text(label)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
