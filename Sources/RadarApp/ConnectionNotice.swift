internal import RadarCmux
internal import RadarUI
internal import SwiftUI

/// What to tell the user while Radar can't talk to cmux.
nonisolated struct ConnectionMessage: Equatable {
    let title: String
    let steps: [String]
    /// cmux's own words, for troubleshooting.
    let detail: String
}

/// The message for a connection that isn't usable, or nil while connected or connecting.
///
/// The refusal steps follow cmux 0.64.22's Settings: Automation, Socket Control Mode, "Automation
/// mode" (same-user local clients, no ancestry check). cmux applies the change live, and Radar
/// keeps retrying, so it connects on its own. Radar never edits cmux's settings itself.
nonisolated func connectionMessage(_ connection: CmuxConnection) -> ConnectionMessage? {
    var message = ConnectionMessage?.none
    switch connection {
    case .connected, .connecting:
        message = nil
    case let .refused(detail):
        message = ConnectionMessage(
            title: "cmux isn't letting Radar connect",
            steps: [
                "By default cmux only accepts commands from processes started inside its own terminals, and Radar runs on its own.",
                "In cmux, open Settings (⌘,) and go to Automation.",
                "Set Socket Control Mode to \"Automation mode\".",
                "Radar retries every few seconds and connects once the mode changes.",
            ],
            detail: detail,
        )
    case let .unavailable(detail):
        message = ConnectionMessage(
            title: "cmux isn't running",
            steps: ["Start cmux. Radar retries every few seconds and connects when it's up."],
            detail: detail,
        )
    }
    return message
}

/// Shown instead of the session list while cmux can't be reached.
struct ConnectionNotice: View {
    let message: ConnectionMessage

    @Environment(\.radarTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.metrics.space10) {
            Text(message.title)
                .font(theme.type.sessionName)
                .foregroundStyle(theme.color(\.textPrimary))
            ForEach(Array(message.steps.enumerated()), id: \.offset) { item in
                Text(item.element)
                    .font(theme.type.body)
                    .foregroundStyle(theme.color(\.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(message.detail)
                .font(theme.type.caption)
                .foregroundStyle(theme.color(\.textTertiary))
                .textSelection(.enabled)
        }
        .padding(theme.metrics.space16)
        .frame(width: theme.metrics.popoverWidth, alignment: .leading)
        .background(theme.color(\.surfacePopover))
    }
}
