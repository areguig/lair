import LairCore
import SwiftUI

/// What you can say to Lair, with your own agents' names, in the languages they speak.
struct VoiceGuideView: View {
    let agents: [AgentConfig]
    let canAsk: Bool
    @State private var picked: Language?

    private var languages: [Language] { Language.allCases.filter { language in agents.contains { $0.spokenLanguage == language } } }
    private var language: Language { picked.flatMap { languages.contains($0) ? $0 : nil } ?? languages.first ?? .english }

    var body: some View {
        let guide = VoiceGuide(language: language, agents: agents.map(\.name), canAsk: canAsk)
        Form {
            Section {
                Text(VoiceGuide.intro).foregroundStyle(.secondary)
                if let missing = guide.missing { Text(missing).foregroundStyle(.secondary) }
                if languages.count > 1 {
                    Picker("Language", selection: Binding(get: { language }, set: { picked = $0 })) {
                        ForEach(languages, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            ForEach(guide.sections) { section in
                Section {
                    ForEach(section.entries) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.sentences.map { "“\($0)”" }.joined(separator: "  "))
                                .fontWeight(.medium)
                                .textSelection(.enabled)
                            Text(entry.does).font(.callout).foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(section.title)
                } footer: {
                    if let note = section.note { Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
