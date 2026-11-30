import SwiftUI

/// File-type badge (product-spec §4.0): a rounded square tinted with the
/// category color, carrying the category symbol in that color. Replaces the
/// grey monochrome symbols so a list of files reads by type at a glance.
/// Purely static — it observes nothing and never animates.
struct CategoryBadge: View {
    enum Size {
        /// Table rows and compact lists.
        case small
        /// Rich rows, menu-bar panel rows.
        case medium
        /// Detail header and resource cards.
        case large

        var side: CGFloat {
            switch self {
            case .small: 20
            case .medium: 32
            case .large: 44
            }
        }

        var symbolSize: CGFloat {
            switch self {
            case .small: 11
            case .medium: 16
            case .large: 22
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .small: 5
            case .medium: 8
            case .large: 10
            }
        }
    }

    let category: DownloadCategory
    var size: Size = .small

    var body: some View {
        RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
            .fill(CategoryBadgeFill(category: category))
            .frame(width: size.side, height: size.side)
            .overlay(
                Image(systemName: category.systemImage)
                    .font(.system(size: size.symbolSize, weight: .medium))
                    .foregroundStyle(CategoryBadgeSymbol(category: category))
            )
            .accessibilityHidden(true)
    }
}

/// Tinted badge background; on an emphasized (selected) table row the tint
/// would disappear into the selection color, so it switches to a neutral
/// wash of the row's own foreground.
private struct CategoryBadgeFill: ShapeStyle {
    let category: DownloadCategory

    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        if #available(macOS 14.0, *), env.backgroundProminence == .increased {
            return AnyShapeStyle(Color.primary.opacity(0.18))
        }
        return AnyShapeStyle(AppTheme.categoryColor(for: category).opacity(0.14))
    }
}

private struct CategoryBadgeSymbol: ShapeStyle {
    let category: DownloadCategory

    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        if #available(macOS 14.0, *), env.backgroundProminence == .increased {
            return AnyShapeStyle(Color.primary)
        }
        return AnyShapeStyle(AppTheme.categoryColor(for: category))
    }
}
