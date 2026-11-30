import SwiftUI

/// Read-only presentation of a single resolved address in the New Download
/// window. Collapsed it shows one middle-truncated line of host plus path
/// (query string and fragment left out of the display only); the chevron or
/// a click on the line expands the full, selectable address, and the chevron
/// collapses it again. "编辑" switches the window back to the editable field.
struct ResolvedAddressRow: View {
    let address: String
    var isEditDisabled = false
    let onEdit: @MainActor () -> Void
    /// Fired when expansion changes the row's height so the hosting window
    /// can re-fit itself.
    var onLayoutChange: (@MainActor () -> Void)? = nil
    @State private var isExpanded = false

    var body: some View {
        let compact = NewDownloadPresentation.compactAddress(address)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                toggleExpansion()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .quickAnimation(value: isExpanded)
                    .frame(width: 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursorOnHover()
            .accessibilityLabel(isExpanded ? Text("收起完整地址") : Text("展开完整地址"))

            if isExpanded {
                Text(address)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(Text("地址"))
            } else {
                Text(compact.omitsQueryOrFragment ? compact.text + "?…" : compact.text)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { toggleExpansion() }
                    .pointerCursorOnHover()
                    .help(address)
                    .accessibilityLabel(Text("地址"))
                    .accessibilityValue(Text(address))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { toggleExpansion() }
            }

            // Inline text link (underline + pointer on hover) instead of a
            // boxed button: the row is read-only text with one quiet action.
            Button("编辑", action: onEdit)
                .font(.callout)
                .buttonStyle(InlineLinkButtonStyle())
                .disabled(isEditDisabled)
                .opacity(isEditDisabled ? 0.45 : 1)
                .accessibilityLabel(Text("编辑地址"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Inset fill, no stroke: the row sits inside a raised section card
        // (product-spec §4.0), where a second raised layer would vanish.
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(AppTheme.surfaceBase)
        )
    }

    private func toggleExpansion() {
        isExpanded.toggle()
        onLayoutChange?()
    }
}
