import SwiftUI

/// Hero card at the top of the New Download window once a resource is
/// resolved (product-spec §4.0): the large category badge, the file name that
/// will be saved, and one caption line with the size and source host. Shows
/// only data the window already holds; it never probes anything itself.
struct NewDownloadResourceHeroCard: View {
    let category: DownloadCategory
    let filename: String
    let sizeLabel: String
    let sourceHost: String?

    var body: some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
            CategoryBadge(category: category, size: .large)
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Text(filename)
                    .font(AppTheme.Typography.title)
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(filename)
                let caption = NewDownloadHeroCaption.text(sizeLabel: sizeLabel, sourceHost: sourceHost)
                if !caption.isEmpty {
                    Text(caption)
                        .font(AppTheme.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(AppTheme.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.surfaceRaised,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Caption composition for the hero card, kept outside the view so it is
/// testable without the main actor.
enum NewDownloadHeroCaption {
    /// "size · host"; empty parts are left out rather than shown as
    /// placeholders.
    static func text(sizeLabel: String, sourceHost: String?) -> String {
        [sizeLabel, sourceHost ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
