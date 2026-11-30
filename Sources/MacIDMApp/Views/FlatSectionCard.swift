import SwiftUI

/// Layered section card (product-spec §4.0) shared by the app's confirmation
/// and settings surfaces: a semibold section title above a soft raised fill
/// with inner padding. Hierarchy comes from lightness — the card is one step
/// off the white (light) / window-colored (dark) surface — so there is no
/// stroke and no shadow. Boxes nested inside the card use an inset fill
/// (`AppTheme.surfaceBase`) instead of a second raised layer, which would be
/// invisible on top of this one.
struct FlatSectionCard<Content: View>: View {
    private let title: LocalizedStringKey
    private let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(AppTheme.Typography.sectionTitle)
                .foregroundStyle(Color.primary)
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.surfaceRaised,
                in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
