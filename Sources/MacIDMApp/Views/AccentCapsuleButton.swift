import SwiftUI

/// Compact accent capsule (white label on `AppTheme.accent`) reserved for the
/// single primary action of a surface: the titlebar 「添加」 and the empty
/// list's 「添加下载」 (product-spec §4.0). Solid fill only; the hover change
/// uses the Reduce-Motion-aware quick transition.
struct AccentCapsuleButton: View {
    let title: String
    var systemImage = "plus"
    var height: CGFloat = 24
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(
                Capsule().fill(AppTheme.accent.opacity(isHovering ? 0.88 : 1))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering in
            isHovering = hovering
        }
        .quickAnimation(value: isHovering)
        .pointerCursorOnHover()
    }
}
