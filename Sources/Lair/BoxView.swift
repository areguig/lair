import AppKit
import LairCore
import SwiftUI

/// The box in the island: its title, a way to close it, what the agent shows, and the choices. It has none of Lair's own
/// approval buttons, so an agent can't pass it off as a question from Lair.
struct BoxView: View {
    let box: Box
    let agent: String
    let tint: Color
    let choose: (String) -> Void
    let type: (String) -> Void
    let close: () -> Void
    @State private var height: CGFloat = 0
    /// How far down the content has been shown.
    @State private var seen: CGFloat = 0
    @State private var position = ScrollPosition()

    static let width: CGFloat = 560
    private static let margin: CGFloat = 16
    /// Longer content scrolls. The text field takes its room from it, so the largest box still fits the window.
    private static func tallest(_ box: Box) -> CGFloat { box.input == nil ? 340 : 300 }

    /// The first part of `box` you don't see whole until you scroll; nil when it all fits.
    static func firstHidden(in box: Box) -> Box.Block? {
        func height(_ view: some View) -> CGFloat {
            NSHostingView(rootView: view.frame(width: width - 2 * margin)).fittingSize.height
        }
        var bottom: CGFloat = 0
        if box.picture != nil { bottom = height(BoxContent(picture: box.picture, title: box.title)) + BoxContent.spacing }
        for block in box.blocks {
            bottom += height(BoxContent(blocks: [block]))
            if bottom > tallest(box) + 1 { return block }
            bottom += BoxContent.spacing
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(box.title.isEmpty ? "\(agent) shows you" : box.title)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(.quaternary, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Close, or say “close it”")
                .accessibilityLabel("Close the box")
            }
            ScrollView(.vertical) {
                BoxContent(blocks: box.blocks, picture: box.picture, title: box.title, tint: tint)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.visibleRect.maxY } action: { _, bottom in seen = bottom }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(height, Self.tallest(box)))
            .overlay(alignment: .bottom) { if seen > 0, height - seen > 8 { moreBelow } }
            ForEach(Array(box.choices.enumerated()), id: \.offset) { index, choice in
                ChoiceButton(number: index + 1, choice: choice, tint: tint, shortcut: false) { choose(choice) }
            }
            if let hint = box.input { BoxField(hint: hint, tint: tint, send: type) }
        }
        .padding(.horizontal, Self.margin).padding(.bottom, Self.margin)
    }

    /// The content fades out where it's cut, and a click goes on: scroll bars stay hidden until you scroll.
    private var moreBelow: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 64).allowsHitTesting(false)
            Button { withAnimation { position.scrollTo(y: seen - 40) } } label: {
                Label("More below", systemImage: "chevron.down")
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color(white: 0.2), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Show more, or scroll")
        }
    }
}

/// Where you type what speech recognition would get wrong. It takes the keyboard only once you click it, and gives it back
/// when you press Escape.
private struct BoxField: View {
    let hint: String
    let tint: Color
    let send: (String) -> Void
    @State private var draft = ""

    private var text: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 8) {
            TextField(hint, text: $draft)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .onSubmit(submit)
                .onExitCommand { NSApp.keyWindow?.makeFirstResponder(nil) }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.primary.opacity(0.1), in: Capsule())
                .outlined(Capsule(), tint, opacity: 0.35)
            Button(action: submit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(text.isEmpty ? 0.3 : 1), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(text.isEmpty)
            .help("Send (Return)")
            .accessibilityLabel("Send what you typed")
        }
        .font(.system(.callout, design: .rounded))
    }

    private func submit() { if !text.isEmpty { send(text) } }
}

/// What the agent shows, without the frame around it: the same in the box and in the conversation.
struct BoxContent: View {
    var blocks: [Box.Block] = []
    var picture: Box.Picture?
    var title = ""
    var tint = Color.accentColor

    static let spacing: CGFloat = 9

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            if let image = picture?.image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: CGFloat(image.width), maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(false)
                    .accessibilityLabel(title.isEmpty ? "Picture" : "Picture: \(title)")
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(of: block) }
        }
        .font(.system(.callout, design: .rounded))
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(tint)
    }

    @ViewBuilder private func view(of block: Box.Block) -> some View {
        switch block {
        case .heading(let text):
            words(text).font(.system(.headline, design: .rounded)).accessibilityAddTraits(.isHeader)
        case .text(let text):
            words(text)
        case .item(let mark, let text, let level):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(mark).foregroundStyle(tint).monospacedDigit()
                words(text)
            }
            .padding(.leading, CGFloat(min(level, 5)) * 18)
            .accessibilityElement(children: .combine)
        case .quote(let text):
            words(text)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(tint.opacity(0.6)).frame(width: 3) }
        case .line:
            Divider()
        case .code(let code, let language):
            CodeBlock(code: code, isDiff: ["diff", "patch"].contains(language))
        case .table(let header, let rows):
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                row(header).fontWeight(.semibold)
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in row(cells) }
            }
        }
    }

    private func row(_ cells: [String]) -> some View {
        GridRow { ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in words(cell) } }
    }

    private func words(_ text: String) -> some View {
        Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
    }

    /// Only web links open: any other kind could start an app or open a file that the text doesn't name.
    static func inline(_ text: String) -> AttributedString {
        var out = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in out.runs {
            if let link = run.link, !["http", "https"].contains(link.scheme?.lowercased()) { out[run.range].link = nil }
        }
        return out
    }
}

/// Code with a copy button. A change keeps its + and - signs, so its colour is never the only sign.
private struct CodeBlock: View {
    let code: String
    let isDiff: Bool
    @State private var copied = false

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(code.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(background(of: line))
                }
            }
            .font(.system(size: 11.5, design: .monospaced))
            .padding(10)
        }
        .scrollIndicators(.never)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10))
                    .padding(6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(4)
            .help("Copy")
            .accessibilityLabel(copied ? "Copied" : "Copy the code")
        }
    }

    private func background(of line: String) -> Color {
        guard isDiff, !line.hasPrefix("+++"), !line.hasPrefix("---") else { return .clear }
        if line.hasPrefix("+") { return .green.opacity(0.22) }
        if line.hasPrefix("-") { return .red.opacity(0.26) }
        return .clear
    }
}
