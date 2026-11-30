import AppKit
import SwiftUI

/// Pop-up menu that looks like an `AppField` (product-spec §4.0): the
/// selected title left-aligned in body text and an up/down chevron at the
/// trailing edge, on the shared field fill, outline, radius and height. The
/// system `.menu` picker drew a grey bezel with a blue stepper glyph that sat
/// at a different height than the fields and buttons around it.
///
/// macOS renders a `Menu` label as a native pop-up button and ignores
/// backgrounds or extra views inside it, so the field chrome and the chevron
/// are drawn outside the menu. The menu itself spans the whole field (the
/// chevron does not take clicks), so clicking anywhere on the field opens it.
///
/// Callers inside a row that applies `fixedSize` must pass `width`: a
/// flexible field would collapse to its title and run under the chevron.
struct AppMenuPicker<Value: Hashable>: View {
    @Binding private var selection: Value
    private let options: [Value]
    private let title: (Value) -> String
    private let accessibilityLabel: LocalizedStringKey?
    private let width: CGFloat?

    init(
        selection: Binding<Value>,
        options: [Value],
        accessibilityLabel: LocalizedStringKey? = nil,
        width: CGFloat? = nil,
        title: @escaping (Value) -> String
    ) {
        _selection = selection
        self.options = options
        self.accessibilityLabel = accessibilityLabel
        self.width = width
        self.title = title
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    // A Picker does not report a re-selection of the current
                    // value; keep setters with side effects from running.
                    if option != selection {
                        selection = option
                    }
                } label: {
                    if option == selection {
                        Label(title(option), systemImage: "checkmark")
                    } else {
                        Text(verbatim: title(option))
                    }
                }
            }
        } label: {
            AppMenuFieldTitle(title(selection))
        }
        .modifier(AppMenuFieldChrome(width: width))
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(Text(verbatim: title(selection)))
    }

    /// Width that fits the longest option title in the current language
    /// (body font) plus the leading inset and the chevron, so a field is
    /// never much wider than its longest choice and never truncates it.
    static func width(fitting titles: [String], minimum: CGFloat = 120, maximum: CGFloat = 340) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13)
        let longest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(max((longest + 44).rounded(.up), minimum), maximum)
    }

    private var accessibilityLabelText: Text {
        if let accessibilityLabel {
            return Text(accessibilityLabel)
        }
        return Text(verbatim: title(selection))
    }
}

/// Title of a field-styled menu: body text in the normal label color, one
/// line, truncated at the tail.
struct AppMenuFieldTitle: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(verbatim: text)
            .font(AppTheme.Typography.body)
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// Field chrome for a `Menu` (see `AppMenuPicker`): shared fill, outline,
/// radius and height, a trailing up/down chevron that does not take clicks,
/// and the dimmed disabled state. Also used by menus that hold more than a
/// plain choice list, such as the New Download quality menu.
struct AppMenuFieldChrome: ViewModifier {
    private let width: CGFloat?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    // Explicit: private environment properties would make the synthesized
    // memberwise initializer private to this file.
    init(width: CGFloat? = nil) {
        self.width = width
    }

    func body(content: Content) -> some View {
        content
            // The window root tints controls with the brand accent, and a
            // borderless menu paints its title in the tint; a field shows its
            // value in the normal text color.
            .tint(Color.primary)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .font(AppTheme.Typography.body)
            .foregroundStyle(Color.primary)
            // The native pop-up caches its title appearance; recreate it when
            // the in-app theme switches so dark mode never keeps a black title.
            .id(colorScheme)
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .frame(width: width, height: AppField.height)
            .appFieldChrome()
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .pointerCursorOnHover(isEnabled: isEnabled)
    }
}
