import AppKit
import Foundation
import LairCore
import SwiftUI
import Testing
@testable import Lair

/// Removing an agent while its form is open.
@MainActor struct RemoveAgentTests {
    private func withStore(_ body: (ConfigStore) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "lair-remove-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try LairConfig(agents: ["a", "b", "c"].map {
            AgentConfig(id: $0, name: $0, preset: .claude, voice: "alba", color: "#D97757", directory: "~")
        }).save(to: file)
        try await body(ConfigStore(url: file))
    }

    private func remove(_ id: String, from store: ConfigStore) {
        var config = store.config
        config.agents.removeAll { $0.id == id }
        store.save(config)
    }

    @Test(arguments: ["a", "b", "c"]) func removingTheAgentShownKeepsSettingsOpen(id: String) async throws {
        try await withStore { store in
            let room = Room(config: store.config)
            SettingsRoute.shared.tab = .agents
            let window = NSWindow(contentRect: .init(x: -3000, y: -3000, width: 660, height: 500), styleMask: .titled,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = NSHostingView(rootView: SettingsView(store: store, room: room, link: GuestLink(room: room),
                                                                      registry: RegistryStore(), selectedAgent: id))
            window.orderFrontRegardless()
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            remove(id, from: store)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            #expect(store.config.agents.count == 2)
        }
    }

    @Test func aLateEditOfARemovedAgentChangesNoOther() async throws {
        try await withStore { store in
            let form = store.binding(to: store.config.agents[1])
            remove("b", from: store)
            form.wrappedValue.name = "late"
            #expect(form.wrappedValue.name == "b")
            #expect(store.config.agents.map(\.name) == ["a", "c"])
        }
    }

    @Test func anEditReachesItsAgent() async throws {
        try await withStore { store in
            store.binding(to: store.config.agents[1]).wrappedValue.name = "new"
            #expect(store.config.agents.map(\.name) == ["a", "new", "c"])
        }
    }
}
