import SwiftUI

/// Whole-number setting shown as an `AppField`-styled value box with the
/// system stepper arrows beside it and an optional unit after them
/// (product-spec §4.0), so a stepper row reads like the field rows around
/// it instead of a bare label next to arrows.
struct AppNumberStepper: View {
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let unit: LocalizedStringKey?
    private let valueWidth: CGFloat
    private let accessibilityLabel: Text?

    init(
        value: Binding<Int>,
        in range: ClosedRange<Int>,
        unit: LocalizedStringKey? = nil,
        valueWidth: CGFloat = 36,
        accessibilityLabel: Text? = nil
    ) {
        _value = value
        self.range = range
        self.unit = unit
        self.valueWidth = valueWidth
        self.accessibilityLabel = accessibilityLabel
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                // Verbatim: an interpolated Int would become a localized
                // "%lld" key and could gain a grouping separator (65,535).
                Text(verbatim: String(value))
                    .font(AppTheme.Typography.body)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(minWidth: valueWidth, alignment: .trailing)
                    .padding(.horizontal, 7)
                    .frame(height: AppField.height)
                    .appFieldChrome()
                    .accessibilityHidden(true)
                Stepper("", value: $value, in: range)
                    .labelsHidden()
                    .accessibilityLabel(accessibilityLabel ?? Text(verbatim: String(value)))
                    .accessibilityValue(Text(verbatim: String(value)))
                    .pointerCursorOnHover()
            }
            if let unit {
                Text(unit)
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
