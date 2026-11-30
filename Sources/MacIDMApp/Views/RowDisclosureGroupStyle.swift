import SwiftUI

/// Disclosure group whose whole header row toggles it. The system style only
/// reacts to the small chevron and gives no hover feedback; here the row is
/// one button with a soft hover fill, a pointer cursor, and a chevron that
/// rotates when expanded.
struct RowDisclosureGroupStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RowDisclosureHeader(configuration: configuration)
            if configuration.isExpanded {
                configuration.content
            }
        }
    }
}

private struct RowDisclosureHeader: View {
    let configuration: RowDisclosureGroupStyle.Configuration
    @State private var isHovering = false

    var body: some View {
        Button {
            configuration.isExpanded.toggle()
        } label: {
            HStack(spacing: AppTheme.Spacing.sm) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                    .quickAnimation(value: configuration.isExpanded)
                configuration.label
                    .font(AppTheme.Typography.sectionTitle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppTheme.Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(
                Color.primary.opacity(isHovering ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
            )
            .quickAnimation(value: isHovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Keep the title aligned with the section titles around it; the
        // hover fill extends into the gutter instead.
        .padding(.horizontal, -AppTheme.Spacing.sm)
        .onHover { isHovering = $0 }
        .pointerCursorOnHover()
        .accessibilityValue(configuration.isExpanded ? Text("已展开") : Text("已折叠"))
    }
}

/// Inline text link (e.g. 「复制链接」「展开链接」): accent-colored words that
/// underline under the pointer and show the pointing-hand cursor, so they
/// read as clickable instead of as static colored text.
struct InlineLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        InlineLinkLabel(configuration: configuration)
    }
}

private struct InlineLinkLabel: View {
    let configuration: InlineLinkButtonStyle.Configuration
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(AppTheme.accentText)
            .underline(isHovering)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .pointerCursorOnHover()
    }
}
