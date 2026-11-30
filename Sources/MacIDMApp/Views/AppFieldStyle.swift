import AppKit
import SwiftUI

/// One text-field look for every card in the app (product-spec §4.0).
/// The system `.roundedBorder` field and the hand-built fields used
/// different fills (a grey bezel next to near-black `textBackgroundColor`
/// boxes in dark mode), so neighbouring rows looked unrelated. This field
/// matches the system pop-up buttons beside it: white in light mode, a soft
/// lift of white 8% in dark mode, with one hairline outline. The height
/// matches `FlatHoverButtonStyle` (28) so fields, pop-up menus
/// (`AppMenuPicker`), number boxes and buttons line up in one row.
enum AppField {
    static let fill = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(white: 1, alpha: 0.08)
                : .white
        })
    static let stroke = Color.primary.opacity(0.12)
    static let height: CGFloat = 28
    static let cornerRadius: CGFloat = 6
}

/// Text field style for cards. Built only from SwiftUI's own modifiers: a
/// `TextFieldStyle` body is not main-actor isolated, so it must not call a
/// custom `ViewModifier` or a `View` extension method (both are inferred
/// main-actor isolated and fail to compile there).
struct AppFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .padding(.horizontal, 7)
            .frame(minHeight: AppField.height)
            .background(
                AppField.fill,
                in: RoundedRectangle(cornerRadius: AppField.cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppField.cornerRadius, style: .continuous)
                    .strokeBorder(AppField.stroke, lineWidth: 1)
            )
    }
}

extension View {
    /// Field chrome for a custom container (plain field plus adornment).
    /// Call only from view bodies, never from a `TextFieldStyle`.
    func appFieldChrome() -> some View {
        frame(minHeight: AppField.height)
            .background(
                AppField.fill,
                in: RoundedRectangle(cornerRadius: AppField.cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppField.cornerRadius, style: .continuous)
                    .strokeBorder(AppField.stroke, lineWidth: 1)
            )
    }
}
