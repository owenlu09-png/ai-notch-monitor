import SwiftUI

struct ConnectionsSettings: View {
    private typealias Folder = AIConnectionPreferences.Folder
    private var preferences = AIConnectionPreferences()
    private let monitor = ClaudeMonitor.shared
    @State private var folderIssue: String?

    var body: some View {
        Form {
            Section {
                folderRow(.chatGPT, title: "ChatGPT Desktop and Codex", detail: "Local chats, tokens and usage limits")
            } header: {
                providerHeading(.chatGPT)
            }

            Section {
                HStack {
                    rowLabel("Claude Desktop", preferences.live ? monitor.status : "Visible chat titles and response status")
                    Spacer()
                    if preferences.live && monitor.status == "Allow Accessibility" {
                        Button("Allow…") { monitor.update(enabled: true, requestPermission: true) }
                    }
                    Button(preferences.live ? "Disconnect chats" : "Connect chats…", action: toggleLive)
                }
                if preferences.live && monitor.status == "Allow Accessibility" {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Already enabled? After a local update, remove AI Notch Monitor from Accessibility and add the current copy again.")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Open Accessibility") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Button("Show App in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                            }
                        }
                    }
                }
                folderRow(.desktop, title: "Desktop usage and Code links", detail: "Optional usage history and session links")
                folderRow(.code, title: "Claude Code", detail: "Local sessions and token counts")
            } header: {
                providerHeading(.claude)
            } footer: {
                Text("Claude Desktop uses Accessibility to check chat activity while the notch is closed. Usage appears only when Claude reports it.")
            }
            if let folderIssue {
                Label(folderIssue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        .navigationTitle("Connections")
    }

    private func providerHeading(_ provider: AIProvider) -> some View {
        HStack(spacing: 7) {
            provider.icon(size: 22)
            Text(provider.rawValue)
        }
    }

    private func rowLabel(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func folderRow(_ folder: Folder, title: String, detail: String) -> some View {
        let connected = preferences.selection.bookmarks[folder]?.isEmpty == false
        return HStack {
            rowLabel(title, connected ? "Connected · Read-only" : detail)
            Spacer()
            Button(connected ? "Disconnect" : "Connect…") {
                folderIssue = nil
                if connected {
                    preferences.storeBookmark(Data(), for: folder)
                    if folder != .chatGPT { Task { await ClaudeActivityReader.shared.clear() } }
                } else {
                    chooseFolder(folder)
                }
            }
            .help(connected ? "Remove folder access" : "Choose ~/\(folder.rawValue)")
        }
    }

    @MainActor private func toggleLive() {
        folderIssue = nil
        if !preferences.live {
            let alert = NSAlert()
            alert.messageText = "Show Claude Desktop chats?"
            alert.informativeText = "AI Notch Monitor uses macOS Accessibility to check Claude’s visible chat titles, links and response status every three seconds, even while the notch is closed. It keeps this list in memory. Turn it off here at any time."
            alert.addButton(withTitle: "Connect")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        preferences.live.toggle()
        monitor.update(enabled: preferences.live, requestPermission: preferences.live)
    }

    @MainActor private func chooseFolder(_ folder: Folder) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        let home = URL(fileURLWithPath: NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory())
        panel.directoryURL = home.appendingPathComponent(folder.rawValue)
        panel.message = folder == .code
            ? "Choose ~/.claude or ~/.claude/projects after your first Claude Code session."
            : "Select ~/\(folder.rawValue) for read-only access."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard folder.valid(url) else {
            folderIssue = folder == .code ? "Start Claude Code first, then select ~/.claude." : "Choose ~/\(folder.rawValue)."
            return
        }
        do {
            let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                            includingResourceValuesForKeys: nil, relativeTo: nil)
            preferences.storeBookmark(data, for: folder)
        } catch { folderIssue = "Could not save folder access. Try again." }
    }
}
