import SwiftUI

/// Switch drawn in the exact brand accent. The system `.switch` style
/// ignores or re-shades a custom `.tint` (it rendered a darker navy than
/// `AppTheme.accent` next to indigo buttons and links), so the settings
/// switches draw their own track and knob. VoiceOver still sees a native
/// toggle through `accessibilityRepresentation`, and the hit target is a
/// plain Button so keyboard activation keeps working.
struct AppSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        AppSwitch(configuration: configuration)
    }
}

private struct AppSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    private static let trackWidth: CGFloat = 34
    private static let trackHeight: CGFloat = 20
    private static let knobInset: CGFloat = 2

    var body: some View {
        HStack(spacing: 6) {
            configuration.label
            Button {
                configuration.isOn.toggle()
            } label: {
                track
            }
            .buttonStyle(.plain)
        }
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
        }
    }

    private var track: some View {
        let knobSize = Self.trackHeight - Self.knobInset * 2
        let travel = Self.trackWidth - Self.trackHeight
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(configuration.isOn ? AppTheme.accent : Color.primary.opacity(0.14))
            Capsule()
                .strokeBorder(Color.primary.opacity(configuration.isOn ? 0 : 0.08), lineWidth: 1)
            Circle()
                .fill(Color.white)
                .shadow(color: Color.black.opacity(0.22), radius: 0.8, x: 0, y: 0.5)
                .frame(width: knobSize, height: knobSize)
                .padding(Self.knobInset)
                .offset(x: configuration.isOn ? travel : 0)
        }
        .frame(width: Self.trackWidth, height: Self.trackHeight)
        .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        .contentShape(Capsule())
    }
}
