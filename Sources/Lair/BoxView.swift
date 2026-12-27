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
    let close: () -> Void
    @State private var height: CGFloat = 0

    /// Longer content scrolls.
    private static let tallest: CGFloat = 340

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
                BoxContent(box: box, tint: tint)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(height, Self.tallest))
            ForEach(Array(box.choices.enumerated()), id: \.offset) { index, choice in
                ChoiceButton(number: index + 1, choice: choice, tint: tint, shortcut: false) { choose(choice) }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
    }
}

/// What the agent shows, without the frame around it: the same in the box and in the conversation.
struct BoxContent: View {
    let box: Box
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let image = box.picture?.image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: CGFloat(image.width), maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(false)
                    .accessibilityLabel(box.title.isEmpty ? "Picture" : "Picture: \(box.title)")
            }
            ForEach(Array(box.blocks.enumerated()), id: \.offset) { _, block in view(of: block) }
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
        case .item(let mark, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(mark).foregroundStyle(tint).monospacedDigit()
                words(text)
            }
            .accessibilityElement(children: .combine)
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
