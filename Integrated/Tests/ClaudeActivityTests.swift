import SwiftUI

@main
struct ClaudeActivityTests {
    static func save(_ string: String, to file: URL) throws {
        try string.write(to: file, atomically: true, encoding: .utf8)
    }

    @MainActor static func render(_ view: some View, _ name: String) throws {
        let renderer = ImageRenderer(content: view.frame(width: 578, height: 134)
            .foregroundStyle(.white).padding(8).background(.black).preferredColorScheme(.dark))
        renderer.scale = 2
        guard let image = renderer.cgImage else { fatalError("No render") }
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: "build/integrated/\(name).png"))
    }

    @MainActor static func main() async throws {
        let files = FileManager.default
        let reader = ClaudeActivityReader()
        if CommandLine.arguments.contains("--live") {
            let root = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude")
            let code = files.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
            let result = try await reader.snapshot(desktop: root, code: files.fileExists(atPath: code.path) ? code : nil, live: nil)
            print("Code activity:", result.chats.count, "tokens available:", result.claudeTokensAvailable,
                  "reported quota windows:", result.usage[.claude]?.limits.count ?? 0)
            return
        }
        let now = Date()
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let desktop = root.appendingPathComponent("Claude")
        let code = root.appendingPathComponent(".claude")
        let projects = code.appendingPathComponent("projects/test-project")
        let organization = desktop.appendingPathComponent("claude-code-sessions/\(UUID().uuidString)/\(UUID().uuidString)")
        try files.createDirectory(at: projects, withIntermediateDirectories: true)
        try files.createDirectory(at: organization, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let id = UUID().uuidString.lowercased()
        var partial = ClaudeChats()
        var titleOnly = ClaudeWindowState(links: [], working: true, active: false,
                                          complete: false, windowTitle: "Test window")
        partial.observe(titleOnly, now: now)
        precondition(partial.activity(now: now).count == 1)
        precondition(ActivitySnapshot().link(for: partial.activity(now: now)[0]) == nil)
        titleOnly.windowTitle = nil
        titleOnly.current = id
        titleOnly.name = "Test window"
        partial.observe(titleOnly, now: now)
        precondition(partial.activity(now: now).map(\.id) == [id])
        let local = UUID().uuidString.lowercased()
        let index = organization.appendingPathComponent("local_\(local).json")
        let log = projects.appendingPathComponent("\(id).jsonl")
        let history = desktop.appendingPathComponent("plan-usage-history.json")
        let timestamp = Int(now.timeIntervalSince1970 * 1000)
        try save(#"{"samples":[{"t":\#(timestamp),"org":"test","u":{}}]}"#, to: history)
        try save(#"{"cliSessionId":"\#(id)","title":"Refine animation","lastActivityAt":\#(timestamp)}"#, to: index)
        var live = ClaudeChats()
        var window = ClaudeWindowState(links: [.init(id: id, name: "Review notes")], current: id, name: "Review notes",
                                       working: true, active: false, complete: true)
        live.observe(window, now: now)
        let free = try await reader.snapshot(desktop: desktop, code: nil, live: live, now: now)
        precondition(free.connectedProviders == [.claude] && free.usage[.claude]?.limits.isEmpty == true)
        precondition(free.claudeQuotaSample == nil)
        precondition(!free.claudeTokensAvailable && free.chats.count == 1 && free.chats[0].working)
        precondition(free.link(for: free.chats[0])?.absoluteString == "claude://claude.ai/chat/\(id)")
        let firstTurn = free.chats[0].turn
        window.working = false
        live.observe(window)
        live.observe(window)
        precondition(live.activity(now: now).first?.working == false)
        window.active = true
        live.observe(window)
        precondition(live.activity(now: now).isEmpty)
        precondition(!window.links.isEmpty && live.activity(now: now).isEmpty, "Read sidebar chats must stay out of Activity")
        window.working = true
        live.observe(window)
        precondition(live.activity(now: now).first?.turn != firstTurn)
        try save(#"{"type":"assistant","message":{"id":"empty","stop_reason":"end_turn","usage":{}}}"#, to: log)
        let noTokens = try await reader.snapshot(desktop: nil, code: code, live: nil)
        precondition(!noTokens.claudeTokensAvailable)
        let assistant = #"{"type":"assistant","message":{"id":"reply1","stop_reason":"end_turn","usage":{"input_tokens":18,"output_tokens":46,"cache_creation_input_tokens":7,"cache_read_input_tokens":3}}}"#
        try save([#"{"type":"user","uuid":"turn1","message":{"content":"ignored"}}"#, assistant, assistant, ""].joined(separator: "\n"), to: log)
        let both = try await reader.snapshot(desktop: desktop, code: code, live: live)
        precondition(both.claudeTokensAvailable && both.usage[.claude]?.tokens == 74)
        precondition(both.chats.count == 2 && Set(both.chats.map(\.rowKey)).count == 2)
        precondition(both.link(for: both.chats[1])?.absoluteString == "claude://claude.ai/code/local_\(local)")
        var merged = ActivitySnapshot(sources: [.codex, .desktop])
        merged.usage[.chatGPT] = .init(tokens: 45678, limits: [.init(used_percent: 40, window_minutes: 10080,
                                                                    resets_at: now.timeIntervalSince1970 + 50000)])
        merged.chats = [.init(id: UUID().uuidString, name: "Calendar integration", working: true, turn: "work")]
        merged.addClaude(both)
        precondition(merged.connectedProviders == [.chatGPT, .claude] && merged.chats.count == 3 && merged.combined)
        let file = try FileHandle(forWritingTo: log)
        try file.seekToEnd()
        try file.write(contentsOf: Data("{\"type\":\"user\",\"uuid\":\"turn2\"}\n".utf8))
        try file.close()
        let resumed = try await reader.snapshot(desktop: nil, code: code, live: nil)
        precondition(resumed.chats.first?.working == true && resumed.chats.first?.turn == "turn2")
        precondition(resumed.link(for: resumed.chats[0]) == nil)
        try save(#"{"five_hour":{"used_percentage":30,"resets_at":\#(timestamp/1000 + 60)},"seven_day":{"used_percentage":22,"resets_at":1}}"#,
                 to: code.appendingPathComponent("boring-notch-limits.json"))
        let paid = try await reader.snapshot(desktop: nil, code: code, live: nil)
        precondition(paid.usage[.claude]?.limits.count == 1 && paid.usage[.claude]?.limits.first?.remaining == 70)
        let empty = try await reader.snapshot(desktop: nil, code: nil, live: nil)
        precondition(empty.usage.isEmpty && empty.chats.isEmpty)
        if CommandLine.arguments.contains("--render") {
            let icons = ["OpenAIMark": "OpenAIMark@2x.png", "ClaudeMark": "ClaudeMark.jpg"].compactMap { name, file -> NSImage? in
                let icon = NSImage(contentsOfFile: "boringNotch/Assets.xcassets/\(name).imageset/\(file)")
                icon?.setName(name)
                return icon
            }
            try render(ActivityDashboard(data: merged), "claude-merged")
            try render(ActivityDashboard(data: free), "claude-free")
            try render(AIActivityView(openConnections: {}), "ai-disconnected")
            withExtendedLifetime(icons) {}
        }
        print("Passed free plan, Desktop activity, Code transcript, duplicate tokens, resume, deep links, merge and disconnect.")
    }
}
