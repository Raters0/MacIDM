import SwiftUI

/// Selection treatment shared by every hand-rolled sidebar (main window
/// filters and queues, Settings pages): a solid soft accent fill on the
/// sidebar surface, no outline (product-spec §4.0: cards and selections use
/// light fills instead of strokes). Deliberately pale: the saturated system
/// selection blue made the row icons unreadable and did not match the brand
/// indigo used elsewhere. Slightly stronger than `AppTheme.selectionFill`
/// because the sidebar sits on the tinted `surfaceSidebar` layer.
struct SidebarSelectionBackground: View {
    let isSelected: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: AppTheme.cornerRadius)
            .fill(isSelected ? AppTheme.accent.opacity(0.14) : Color.clear)
            .quickAnimation(value: isSelected)
    }
}
