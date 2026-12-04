public import SwiftUI

/// What the agent is at, in two lines. With a `detail` (the whole reply: prose, and code in
/// monospace), a click expands it into a scrollable area, opened at its end where the ask is;
/// another click collapses it.
///
/// Only this block takes the click, so the reply field, chips and permission buttons below it
/// keep theirs. Expanding moves what's below it, so the container reports it (`resized`) and the
/// moved controls stay inert until they settle.
public struct SummaryBlock: View {
    let summary: String
    let detail: [DetailBlock]
    @Binding var expanded: Bool

    @Environment(\.radarTheme) private var theme

    public init(_ summary: String, detail: [DetailBlock] = [], expanded: Binding<Bool>) {
        self.summary = summary
        self.detail = detail
        _expanded = expanded
    }

    public var body: some View {
        if !detail.isEmpty {
            HStack(alignment: .top, spacing: theme.metrics.space6) {
                if expanded {
                    expandedText(detail)
                } else {
                    text(summary).lineLimit(2)
                }
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(theme.type.caption)
                    .foregroundStyle(theme.color(\.textTertiary))
                    .padding(.top, theme.metrics.space2)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onTapGesture { expanded.toggle() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(expanded ? "Collapses the reply" : "Shows the whole reply")
        } else {
            text(summary).lineLimit(2)
        }
    }

    /// The whole reply at its natural height up to the cap, scrolling beyond it.
    private func expandedText(_ detail: [DetailBlock]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.metrics.space8) {
                ForEach(detail.indices, id: \.self) { index in
                    block(detail[index])
                }
            }
        }
        .defaultScrollAnchor(.bottom)
        .frame(maxWidth: .infinity, maxHeight: theme.metrics.summaryExpandedMaxHeight, alignment: .leading)
        // Hug the text when it's shorter than the cap, instead of taking all the height offered.
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func block(_ block: DetailBlock) -> some View {
        if block.isCode {
            text(block.text, font: theme.type.mono)
                .padding(theme.metrics.space6)
                .background(RoundedRectangle(cornerRadius: theme.metrics.radiusControl).fill(theme.color(\.surfaceInset)))
        } else {
            text(block.text)
        }
    }

    private func text(_ value: String, font: Font? = nil) -> some View {
        Text(value)
            .font(font ?? theme.type.body)
            .foregroundStyle(theme.color(\.textSecondary))
            .lineSpacing(theme.type.bodyLineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
