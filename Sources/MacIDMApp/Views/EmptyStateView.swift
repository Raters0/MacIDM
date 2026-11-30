import SwiftUI

/// Empty list / empty detail placeholder (product-spec §4.0): the symbol in
/// a 64 pt raised circle, a pane title, a secondary description, and an
/// optional primary action shown only when both `actionTitle` and `action`
/// are supplied (the "no tasks at all" case).
struct EmptyStateView: View {
    let title: String
    let systemImage: String
    let description: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            Circle()
                .fill(AppTheme.surfaceRaised)
                .frame(width: 64, height: 64)
                .overlay(
                    Image(systemName: systemImage)
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                )
                .accessibilityHidden(true)
            VStack(spacing: AppTheme.Spacing.xs) {
                Text(title)
                    .font(AppTheme.Typography.title)
                Text(description)
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(.secondary)
            }
            if let actionTitle, let action {
                AccentCapsuleButton(title: actionTitle, height: 28, action: action)
                    .padding(.top, AppTheme.Spacing.xs)
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}
