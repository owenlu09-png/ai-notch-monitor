import SQLite3
import SwiftUI

@main
struct DesktopActivityTests {
    static func write(_ file: URL, _ sql: String) {
        var handle: OpaquePointer?
        precondition(sqlite3_open(file.path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        precondition(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(handle)))
    }

    @MainActor static func main() async throws {
        let reader = ActivityReader()
        if CommandLine.arguments.contains("--live") {
            let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
            let result = try await reader.combinedSnapshot(root)
            print("Sources:", result.sources.map(\.rawValue).sorted(), "usage windows:", result.usage[.chatGPT]?.limits.count ?? 0)
            for source in result.sources {
                let activity = result.chats.filter { $0.source == source }
                print(source.rawValue, "working:", activity.filter(\.working).count,
                      "finished:", activity.filter { !$0.working }.count)
                precondition(activity.allSatisfy {
                    result.link(for: $0)?.scheme == (source == .desktop ? "https" : "codex")
                })
            }
            return
        }
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let catalog = root.appendingPathComponent("sqlite/codex.db")
        try files.createDirectory(at: catalog.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let active = UUID().uuidString
        let done = UUID().uuidString
        let recent = UUID().uuidString
        write(catalog, """
            CREATE TABLE local_thread_catalog(host_id,thread_id,display_title,source_kind,missing_candidate,
                                               source_updated_at,source_recency_at,chatgpt_async_status);
            CREATE TABLE active_chat_turns(thread_id,account_id,user_id,observed_at_ms);
            INSERT INTO local_thread_catalog VALUES
              ('chatgpt:a:u','\(active)','Active','chatgpt',0,4,4,NULL),
              ('chatgpt:a:u','\(done)','Done','chatgpt',0,6,6,4),
              ('chatgpt:a:u','\(recent)','Read','chatgpt',0,1,1,NULL),
              ('chatgpt:a:u','\(UUID().uuidString)','Missing','chatgpt',1,2,2,4),
              ('local','\(UUID().uuidString)','Local task','vscode',0,3,3,4),
              ('chatgpt:a:u','bad/path','Bad ID','chatgpt',0,5,5,4);
            INSERT INTO active_chat_turns VALUES
              ('\(active)','a','u',unixepoch()*1000),
              ('\(recent)','other','u',unixepoch()*1000),
              ('\(recent)','a','u',(unixepoch()-90000)*1000);
            """)
        let initial = try await reader.desktopSnapshot(root)
        precondition(!initial.chats.contains { $0.id == recent })
        precondition(initial.chats.map(\.id) == [active, done] && initial.chats.map(\.working) == [true, false])
        precondition(initial.localWorkTokens == nil && initial.usage[.chatGPT]?.limits.isEmpty == true)
        precondition(initial.link(for: initial.chats[0])?.absoluteString == "https://chatgpt.com/c/\(active)")
        let desktopOnly = try await reader.combinedSnapshot(root)
        precondition(desktopOnly.sources == [.desktop] && desktopOnly.chats.count == 2)
        write(catalog, """
            UPDATE local_thread_catalog SET display_title=NULL WHERE thread_id='\(active)';
            INSERT INTO local_thread_catalog VALUES ('chatgpt:a:u',NULL,'No identifier','chatgpt',0,5,5,4);
            """)
        let incomplete = try await reader.combinedSnapshot(root)
        precondition(incomplete.chats.count == 2 && incomplete.chats.first?.name == "Untitled chat")
        write(catalog, """
            DELETE FROM active_chat_turns;
            UPDATE local_thread_catalog SET chatgpt_async_status=NULL WHERE thread_id='\(done)';
            UPDATE local_thread_catalog SET chatgpt_async_status=4 WHERE thread_id='\(active)';
            """)
        let finished = try await reader.desktopSnapshot(root)
        precondition(finished.chats.count == 1 && finished.chats.first?.id == active && finished.chats.first?.working == false)
        write(catalog, """
            UPDATE local_thread_catalog SET chatgpt_async_status=NULL;
            INSERT INTO active_chat_turns VALUES ('\(done)','a','u',unixepoch()*1000);
            """)
        let log = root.appendingPathComponent("sessions/sample.jsonl")
        try files.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let reset = Int(Date.now.timeIntervalSince1970) + 3600
        let event = """
            {"type":"event_msg","timestamp":"2026-01-01T12:00:00Z","payload":{"type":"task_complete","turn_id":"completed"}}
            {"type":"event_msg","timestamp":"2026-01-01T12:00:00Z","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","plan_type":"pro","primary":{"used_percent":32,"window_minutes":10080,"resets_at":\(reset)}}}}

            """
        try event.write(to: log, atomically: true, encoding: .utf8)
        let state = root.appendingPathComponent("state_5.sqlite")
        let quotedPath = log.path.replacingOccurrences(of: "'", with: "''")
        write(state, """
            CREATE TABLE threads(creator_account_id,creator_user_id,originator,thread_source,tokens_used,rollout_path,source,archived,updated_at);
            INSERT INTO threads VALUES
                ('a','u','codex_work_desktop','chatgpt_handoff',123,'','vscode',0,unixepoch()),
                ('a','u','Codex Desktop','user',998,'\(quotedPath)','vscode',0,unixepoch()),
                ('other','u','codex_work_desktop','user',222,'','vscode',0,unixepoch()),
                ('other','u','Codex Desktop','user',444,'\(quotedPath)','vscode',0,unixepoch()),
                ('a','u','Codex Desktop','guardian_review',888,'\(quotedPath)','vscode',0,unixepoch());
            ALTER TABLE threads ADD COLUMN id;
            ALTER TABLE threads ADD COLUMN name;
            ALTER TABLE threads ADD COLUMN agent_nickname;
            ALTER TABLE threads ADD COLUMN title;
            UPDATE threads SET id='\(UUID().uuidString)', name='Excluded';
            UPDATE threads SET id='\(done)',name='Update music controls' WHERE tokens_used=998;
            CREATE TABLE thread_read_receipts(thread_id,first_unread_turn);
            INSERT INTO thread_read_receipts VALUES ('\(done)',1);
            """)
        let resumed = try await reader.desktopSnapshot(root)
        precondition(resumed.chats.count == 1 && resumed.chats.first?.id == done && resumed.chats.first?.working == true)
        precondition(resumed.localWorkTokens == 123 && resumed.usage[.chatGPT]?.limits.first?.remaining == 68)
        let together = try await reader.combinedSnapshot(root)
        precondition(together.combined && together.chats.map(\.source) == [.desktop, .codex])
        precondition(together.chats.map(\.working) == [true, false])
        precondition(!together.chats.contains { $0.id == recent })
        precondition(Set(together.chats.map(\.rowKey)).count == 2)
        precondition(together.link(for: together.chats[0])?.absoluteString == "https://chatgpt.com/c/\(done)")
        precondition(together.link(for: together.chats[1])?.absoluteString == "codex://threads/\(done)")
        precondition(together.usage[.chatGPT]?.tokens == 998 && together.localWorkTokens == 123)
        precondition(together.usage[.chatGPT]?.limits.count == 1)
        write(state, "UPDATE thread_read_receipts SET first_unread_turn=NULL")
        let read = try await reader.combinedSnapshot(root)
        precondition(read.chats.map(\.source) == [.desktop])
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("""
            {"type":"event_msg","timestamp":"2026-01-01T12:01:00Z","payload":{"type":"task_started","turn_id":"new"}}

            """.utf8))
        try handle.close()
        let working = try await reader.combinedSnapshot(root)
        precondition(working.chats.map(\.source) == [.codex, .desktop] && working.chats.allSatisfy(\.working))
        let dashboard = ActivityDashboard(data: together)
            .frame(width: 578, height: 138).foregroundStyle(.white).background(.black)
        let renderer = ImageRenderer(content: dashboard)
        renderer.scale = 2
        guard let rendered = renderer.cgImage else { fatalError("Cannot render dashboard") }
        if let index = CommandLine.arguments.firstIndex(of: "--render") {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])?.write(to: output)
        }
        try event.replacingOccurrences(of: "pro", with: "plus").write(to: log, atomically: true, encoding: .utf8)
        let otherPlan = try await reader.desktopSnapshot(root)
        precondition(otherPlan.usage[.chatGPT]?.limits.isEmpty == true)
        write(catalog, "INSERT INTO local_thread_catalog VALUES ('chatgpt:b:u','\(UUID().uuidString)','Other','chatgpt',0,5,5,4);")
        do {
            _ = try await reader.combinedSnapshot(root)
            preconditionFailure("Unexpectedly mixed multiple accounts")
        } catch ActivityReader.DesktopError.multipleAccounts {}
        write(state, "DELETE FROM threads WHERE creator_account_id='other'")
        try files.moveItem(at: catalog, to: root.appendingPathComponent("offline.db"))
        let codexOnly = try await reader.combinedSnapshot(root)
        precondition(codexOnly.sources == [.codex] && codexOnly.chats.isEmpty)
        write(state, "UPDATE thread_read_receipts SET first_unread_turn=1")
        let unreadOnly = try await reader.combinedSnapshot(root)
        precondition(unreadOnly.chats.map(\.id) == [done] && !unreadOnly.chats[0].working)
        // Replacing a log at the same path and size must invalidate the cached turn.
        let replacement = event.replacingOccurrences(of: "pro", with: "plus")
            .replacingOccurrences(of: "completed", with: "different")
        try replacement.write(to: log, atomically: true, encoding: .utf8)
        let replaced = try await reader.combinedSnapshot(root)
        precondition(replaced.chats.first?.turn == "different")
        print("Passed mixed activity, sorting, read sync, resume, links, limits, fallback, layout and account checks.")
    }
}
