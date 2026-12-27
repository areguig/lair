import LairCore
import SwiftUI

/// What was said in this call: the newest line stays in view unless you scrolled up to read.
struct Transcript: View {
    let lines: [Call.Line]
    /// Shown in turn while there are no words yet.
    let tips: [String]
    let perform: (Call.Line.Action) -> Void
    @Environment(\.renderTime) private var renderTime
    @State private var position = ScrollPosition(edge: .bottom)
    /// False once you scroll up; true again when you reach the bottom.
    @State private var following = true

    var body: some View {
        Group {
            if lines.isEmpty {
                TimelineView(.periodic(from: .now, by: 6)) { timeline in
                    let tick = Int(renderTime ?? timeline.date.timeIntervalSinceReferenceDate) / 6
                    Text(tips.isEmpty ? "" : tips[tick % tips.count])
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                        .motion(.easeInOut(duration: 0.4), value: tick)
                }
            } else if renderTime == nil {
                ScrollView(showsIndicators: false) {
                    column(lines)
                }
                .defaultScrollAnchor(.bottom)
                .scrollPosition($position)
                .onScrollPhaseChange { _, phase, context in
                    guard phase == .idle else { return }
                    let geometry = context.geometry
                    following = geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 24
                }
                .onChange(of: lines.last?.text) { if following { position.scrollTo(edge: .bottom) } }
                .onChange(of: lines.count) { if following { position.scrollTo(edge: .bottom) } }
                .environment(\.openURL, OpenURLAction(handler: ShownText.open))
            } else {
                // Scroll views don't render offscreen: the newest lines, bottom-aligned, instead.
                column(Array(lines.suffix(6)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Older lines scroll away under a clean edge, not a fade.
        .clipped()
    }

    private func column(_ lines: [Call.Line]) -> some View {
        VStack(spacing: 12) {
            ForEach(lines) { row($0) }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func row(_ line: Call.Line) -> some View {
        switch line.role {
        case .you:
            Text(line.text)
                .textSelection(.enabled)
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
        case .agent:
            Text(line.text.isEmpty && line.shown.isEmpty ? AttributedString("…") : ShownText.attributed(line))
                .lineSpacing(2)
                .textSelection(.enabled)
                .foregroundStyle(.primary)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 24)
        case .info:
            Text(line.text)
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
        case .box:
            if let box = line.box {
                VStack(alignment: .leading, spacing: 8) {
                    if !box.title.isEmpty { Text(box.title).font(.system(.callout, design: .rounded, weight: .semibold)) }
                    BoxContent(blocks: box.blocks, picture: box.picture, title: box.title)
                    ForEach(Array(box.choices.enumerated()), id: \.offset) { index, choice in Text("\(index + 1). \(choice)") }
                }
                .padding(12)
                .outlined(RoundedRectangle(cornerRadius: 16, style: .continuous), .secondary, opacity: 0.35)
                .accessibilityElement(children: .contain)
            }
        case .problem:
            VStack(alignment: .leading, spacing: 6) {
                Label(line.text, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(LairColors.problem)
                    .textSelection(.enabled)
                if let action = line.action {
                    Button(action.title) { perform(action) }.buttonStyle(PillButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private extension Call.Line.Action {
    var title: String {
        switch self {
        case .openSettings: "Open Settings"
        case .showLog: "Show log"
        }
    }
}
