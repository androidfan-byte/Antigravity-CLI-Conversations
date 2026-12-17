import SwiftUI
import AppKit
import AntigravityCore

extension Notification.Name {
    static let focusSearchField = Notification.Name("AntigravityFocusSearchField")
    static let moveSelectedToIncinerator = Notification.Name("AntigravityMoveToIncinerator")
    static let openSelectedInAntigravity = Notification.Name("AntigravityOpenSelected")
    static let openIncineratorBox = Notification.Name("AntigravityOpenIncineratorBox")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct AntigravityConversationsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: ConversationStore
    @AppStorage("AntigravityShowSubagents") private var showSubagents: Bool = false

    init() {
        if CommandLine.arguments.contains("--verify-store") {
            let convs = ConversationRepository.loadAllConversations()
            for c in convs.prefix(5) {
                print("VERIFY:", c.id, "|", c.displayTitle, "| steps=\(c.stepCount)", "| ws=\(c.workspaceName ?? "nil")")
            }
            Foundation.exit(convs.contains { $0.stepCount > 0 } ? 0 : 2)
        }
        _store = StateObject(wrappedValue: ConversationStore())
    }

    var body: some Scene {
        WindowGroup("Antigravity Conversations", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 900, minHeight: 580)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1140, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .toolbar) {}
            CommandGroup(replacing: .sidebar) {
                Toggle("Show Subagents", isOn: Binding(
                    get: { showSubagents },
                    set: { newValue in
                        showSubagents = newValue
                        if store.sidebarState.showSubagents != newValue {
                            store.sidebarState.showSubagents = newValue
                        }
                    }
                ))
            }
            CommandMenu("Conversation") {
                Button("Open in Antigravity") {
                    NotificationCenter.default.post(name: .openSelectedInAntigravity, object: nil)
                }
                .keyboardShortcut(.return, modifiers: .command)

                Button("Refresh List") {
                    store.refresh()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Search Conversations") {
                    NotificationCenter.default.post(name: .focusSearchField, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)

                Divider()

                Button(store.isViewingIncinerator ? "Restore from Incinerator" : "Move to Incinerator") {
                    NotificationCenter.default.post(name: .moveSelectedToIncinerator, object: nil)
                }
                .keyboardShortcut(.delete, modifiers: .command)

                Button("Open Incinerator") {
                    NotificationCenter.default.post(name: .openIncineratorBox, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            }
        }

        WindowGroup("Transcript", id: "transcript", for: String.self) { $conversationID in
            if let conversationID {
                TranscriptWindowView(conversationID: conversationID)
                    .environmentObject(store)
            }
        }
        .defaultSize(width: 820, height: 680)
    }
}
