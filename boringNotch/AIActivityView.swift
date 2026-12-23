import SwiftUI
import SQLite3

enum AIProvider: String, CaseIterable {
    case chatGPT = "ChatGPT"
    case claude = "Claude"
    case gemini = "Gemini"
    case grok = "Grok"

    var iconName: String { self == .chatGPT ? "OpenAIMark" : rawValue + "Mark" }

    // Use the installed app's icon without redistributing vendor artwork.
    @MainActor private static let installedIcons: [AIProvider: NSImage] = {
        let workspace = NSWorkspace.shared
        let bundles: [AIProvider: [String]] = [
            .chatGPT: ["com.openai.codex", "com.openai.chat"],
            .claude: ["com.anthropic.claudefordesktop"]
        ]
        return bundles.compactMapValues { identifiers in
            for identifier in identifiers {
                if let app = workspace.urlForApplication(withBundleIdentifier: identifier) {
                    return workspace.icon(forFile: app.path)
                }
            }
            return nil
        }
    }()

    @MainActor func icon(size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        return ZStack {
            if let image = NSImage(named: iconName) ?? Self.installedIcons[self] {
                Image(nsImage: image).renderingMode(.original).resizable().interpolation(.high)
                    .scaledToFit().scaleEffect(self == .chatGPT ? 1.24 : 1)
            } else {
                shape.fill(self == .claude ? Color(red: 0.82, green: 0.37, blue: 0.23) : .white)
                Text(String(rawValue.prefix(1)))
                    .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                    .foregroundStyle(self == .claude ? Color.white : .black)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

enum AIActivityLayout: String, CaseIterable {
    case usageGrid, sideBySide

    var title: String { self == .usageGrid ? "Usage grid" : "Side by side" }
}

// Save a full ordering so disconnecting one app doesn't discard its position.
struct AIProviderOrder: RawRepresentable, Equatable {
    private var providers: [AIProvider] = []

    init(rawValue: String = "") {
        let saved = rawValue.split(separator: ",").compactMap { AIProvider(rawValue: String($0)) }
        for provider in saved + AIProvider.allCases where !providers.contains(provider) {
            providers.append(provider)
        }
    }

    var rawValue: String { providers.map(\.rawValue).joined(separator: ",") }

    func visible(_ connected: [AIProvider]) -> [AIProvider] {
        providers.filter(connected.contains)
    }

    func moving(_ provider: AIProvider, to target: AIProvider, among connected: [AIProvider]) -> Self {
        var items = visible(connected)
        guard provider != target, let from = items.firstIndex(of: provider),
              let to = items.firstIndex(of: target) else { return self }
        items.remove(at: from)
        items.insert(provider, at: to)
        var result = self
        let slots = providers.indices.filter { connected.contains(providers[$0]) }
        for (slot, item) in zip(slots, items) { result.providers[slot] = item }
        return result
    }
}

struct AIDisplayPreferences: DynamicProperty {
    @AppStorage("ai.activityLayout") var layout = AIActivityLayout.usageGrid
    @AppStorage("ai.providerOrder") var order = AIProviderOrder()
}

enum ActivitySource: String {
    case desktop = "Desktop"
    case codex = "Codex"
    case claudeDesktop = "Claude"
    case claudeCode = "Code"
}

struct ActivitySnapshot {
    struct Chat: Identifiable {
        let id: String
        let name: String
        let working: Bool
        let turn: String
        var provider: AIProvider = .chatGPT
        var updatedAt: Date? = nil
        var source: ActivitySource = .codex
        var desktopCodeID: String? = nil

        var rowKey: String {
            switch source {
            case .desktop: return "desktop." + id
            case .codex: return id
            case .claudeDesktop: return "claude." + id
            case .claudeCode: return "claudeCode." + id
            }
        }
    }

    struct Limit: Decodable {
        let used_percent: Double
        let window_minutes: Int
        let resets_at: Double?

        var remaining: Double { min(100, max(0, 100 - used_percent)) }
        var label: String {
            if window_minutes == 10080 { return "Weekly" }
            if window_minutes % 60 == 0 { return "\(window_minutes / 60)h" }
            return "\(window_minutes)m"
        }

        var resetDate: Date? { resets_at.map { Date(timeIntervalSince1970: $0) } }

        func resetLabel(now: Date) -> String {
            guard let resetDate else { return "Reset unavailable" }
            let calendar = Calendar.current
            let time = resetDate.formatted(date: .omitted, time: .shortened)
            if calendar.isDate(resetDate, inSameDayAs: now) { return "Resets \(time)" }
            let week = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: now)) ?? now
            let day = resetDate < week
                ? resetDate.formatted(.dateTime.weekday(.abbreviated))
                : resetDate.formatted(.dateTime.month(.abbreviated).day())
            return "Resets \(day) \(time)"
        }
    }

    struct Usage {
        let tokens: Int64
        let limits: [Limit]

        init(tokens: Int64, limits: [Limit], now: Date = .now) {
            self.tokens = tokens
            self.limits = limits.filter { ($0.resetDate ?? .distantFuture) > now }
        }
    }

    var sources: Set<ActivitySource> = [.codex]
    var combined: Bool { sources.contains(.desktop) && sources.contains(.codex) }
    var usage: [AIProvider: Usage] = [:]
    var chats: [Chat] = []
    var localWorkTokens: Int64?
    var claudeTokensAvailable = false
    var claudeQuotaSample: Date?
    var quotaSample: Date?
    var readStateAvailable = false

    var connectedProviders: [AIProvider] {
        AIProvider.allCases.filter { usage[$0] != nil }
    }

    func link(for chat: Chat) -> URL? {
        guard UUID(uuidString: chat.id) != nil else { return nil }
        switch chat.source {
        case .desktop: return URL(string: "https://chatgpt.com/c/\(chat.id)")
        case .codex: return URL(string: "codex://threads/\(chat.id)")
        case .claudeDesktop: return URL(string: "claude://claude.ai/chat/\(chat.id)")
        case .claudeCode:
            guard let local = chat.desktopCodeID, UUID(uuidString: local) != nil else { return nil }
            return URL(string: "claude://claude.ai/code/local_\(local)")
        }
    }
}

actor ActivityReader {
    enum DesktopError: Error { case multipleAccounts }

    private struct Event: Decodable {
        struct Payload: Decodable {
            struct Limits: Decodable {
                let limit_id: String?
                let plan_type: String?
                let primary: ActivitySnapshot.Limit?
                let secondary: ActivitySnapshot.Limit?
            }
            let type: String
            let turn_id: String?
            let rate_limits: Limits?
        }
        let timestamp: String
        let payload: Payload
    }

    private struct Log {
        var fileID: UInt64?
        var size: UInt64 = 0
        var modified = Date.distantPast
        var offset: UInt64 = 0
        var status: String?
        var turn = ""
        var limits: [ActivitySnapshot.Limit] = []
        var sample = ""
        var plan: String?
    }

    private var logs: [URL: Log] = [:]

    private func readLog(_ url: URL) throws -> Log {
        let info = try FileManager.default.attributesOfItem(atPath: url.path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              let fileID = info[.systemFileNumber] as? UInt64,
              let modified = info[.modificationDate] as? Date else { throw CocoaError(.fileReadUnknown) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        var log = logs[url] ?? Log()
        if fileID != log.fileID || end < log.size || (end == log.size && modified != log.modified) {
            log = Log()
        }
        log.fileID = fileID
        log.size = end
        log.modified = modified
        guard end > log.offset else { return log }
        let decoder = JSONDecoder()
        var position = end
        var fragment = Data()
        var foundStatus = false
        var foundLimits = false
        var lastComplete = log.offset
        while position > log.offset && !(foundStatus && foundLimits) {
            try Task.checkCancellation()
            let size = min(position - log.offset, 65536)
            position -= size
            try file.seek(toOffset: position)
            var chunk = try file.read(upToCount: Int(size)) ?? Data()
            guard chunk.count == size else { throw CocoaError(.fileReadUnknown) }
            if lastComplete == log.offset, let newline = chunk.lastIndex(of: 10) {
                lastComplete = position + UInt64(newline) + 1
            }
            chunk.append(fragment)
            let lines = chunk.split(separator: 10, omittingEmptySubsequences: false)
            fragment = position == log.offset ? Data() : Data(lines[0])
            for line in lines.dropFirst(position == log.offset ? 0 : 1).reversed() {
                guard line.prefix(128).contains(Data("\"event_msg\"".utf8)),
                      let event = try? decoder.decode(Event.self, from: line) else { continue }
                let payload = event.payload
                if !foundStatus, ["task_started", "task_complete", "turn_aborted", "task_failed"].contains(payload.type) {
                    log.status = payload.type
                    log.turn = payload.turn_id ?? event.timestamp
                    foundStatus = true
                }
                if !foundLimits, payload.type == "token_count", let limits = payload.rate_limits,
                   limits.limit_id == nil || limits.limit_id == "codex" {
                    log.limits = [limits.primary, limits.secondary].compactMap { $0 }
                    log.plan = limits.plan_type
                    log.sample = event.timestamp
                    foundLimits = true
                }
            }
        }
        log.offset = lastComplete
        logs[url] = log
        return log
    }

    private func query(_ file: URL, _ sql: String, binding: String? = nil, row: (OpaquePointer) -> Void) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadNoPermission)
        }
        sqlite3_busy_timeout(database, 300)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let binding {
            guard sqlite3_bind_text(statement, 1, binding, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else {
                throw CocoaError(.fileReadUnknown)
            }
        }
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw CocoaError(.fileReadUnknown)
            }
        }
    }

    private func unreadIDs(_ root: URL) -> Set<String>? {
        struct ReadState: Decodable { let unreadByIdentity: [String: [String: [String]]] }
        var result: Set<String>?
        try? query(root.appendingPathComponent(".codex-global-state.sqlite"),
                   "SELECT value FROM settings WHERE key='electron-thread-read-state-v1'") { statement in
            guard let text = sqlite3_column_text(statement, 0),
                  let state = try? JSONDecoder().decode(ReadState.self, from: Data(String(cString: text).utf8)) else { return }
            var ids = result ?? []
            for groups in state.unreadByIdentity.values {
                for (host, threads) in groups where host.hasPrefix("local:") { ids.formUnion(threads) }
            }
            result = ids
        }
        return result
    }

    private func desktopHost(_ root: URL) throws -> String? {
        let database = root.appendingPathComponent("sqlite/codex.db")
        var hosts: [String] = []
        try query(database, """
            SELECT DISTINCT host_id FROM local_thread_catalog
            WHERE source_kind='chatgpt' AND host_id LIKE 'chatgpt:%' AND missing_candidate=0 LIMIT 2
            """) { statement in
            hosts.append(String(cString: sqlite3_column_text(statement, 0)))
        }
        guard hosts.count <= 1 else { throw DesktopError.multipleAccounts }
        return hosts.first
    }

    func desktopSnapshot(_ root: URL) throws -> ActivitySnapshot {
        try readDesktop(root, host: desktopHost(root))
    }

    private func readDesktop(_ root: URL, host: String?) throws -> ActivitySnapshot {
        let database = root.appendingPathComponent("sqlite/codex.db")
        var result = ActivitySnapshot(sources: [.desktop])
        result.readStateAvailable = true
        result.usage[.chatGPT] = .init(tokens: 0, limits: [])
        guard let host else { return result }
        let sql = """
            WITH activity AS (
                SELECT thread_id, substr(display_title,1,100) AS title,
                       source_updated_at, source_recency_at, chatgpt_async_status=4 AS unread,
                       EXISTS (SELECT 1 FROM active_chat_turns t
                               WHERE t.thread_id=c.thread_id AND c.host_id='chatgpt:'||t.account_id||':'||t.user_id
                                 AND t.observed_at_ms BETWEEN (unixepoch()-86400)*1000 AND (unixepoch()+60)*1000) AS working
                FROM local_thread_catalog c
                WHERE host_id=?1 AND source_kind='chatgpt' AND missing_candidate=0
            )
            SELECT thread_id, title, source_updated_at, working
            FROM activity WHERE working OR unread
            ORDER BY working DESC, source_recency_at DESC, source_updated_at DESC
            """
        try query(database, sql, binding: host) { statement in
            guard let rawID = sqlite3_column_text(statement, 0) else { return }
            let id = String(cString: rawID)
            guard UUID(uuidString: id) != nil else { return }
            let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            let updated = sqlite3_column_double(statement, 2)
            let working = sqlite3_column_int(statement, 3) != 0
            let chat = ActivitySnapshot.Chat(id: id, name: title.isEmpty ? "Untitled chat" : title,
                                             working: working, turn: String(updated),
                                             updatedAt: Date(timeIntervalSince1970: updated), source: .desktop)
            result.chats.append(chat)
        }
        try? addDesktopUsage(root, host: host, to: &result)
        try Task.checkCancellation()
        return result
    }

    private func addDesktopUsage(_ root: URL, host: String, to result: inout ActivitySnapshot) throws {
        let database = root.appendingPathComponent("state_5.sqlite")
        let account = "'chatgpt:'||creator_account_id||':'||creator_user_id=?1"
        try query(database, """
            SELECT SUM(tokens_used) FROM threads WHERE \(account)
              AND originator='codex_work_desktop' AND thread_source IN ('user','chatgpt_handoff','voice_chat')
            """, binding: host) { statement in
            if sqlite3_column_type(statement, 0) != SQLITE_NULL {
                result.localWorkTokens = sqlite3_column_int64(statement, 0)
            }
        }
        let sessions = root.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        var latest: Log?
        try query(database, """
            SELECT rollout_path FROM threads WHERE \(account) AND archived=0 AND source='vscode'
              AND originator IN ('Codex Desktop','codex_work_desktop')
              AND updated_at >= unixepoch()-604800 ORDER BY updated_at DESC LIMIT 12
            """, binding: host) { statement in
            guard let path = sqlite3_column_text(statement, 0) else { return }
            let url = URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
            guard url.path.hasPrefix(sessions), url.pathExtension == "jsonl",
                  let log = try? readLog(url), log.sample > (latest?.sample ?? "") else { return }
            latest = log
        }
        guard let latest, latest.plan == "pro" || latest.plan == "prolite" else { return }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        result.quotaSample = formatter.date(from: latest.sample) ?? ISO8601DateFormatter().date(from: latest.sample)
        result.usage[.chatGPT] = .init(tokens: 0, limits: latest.limits.filter { $0.resets_at != nil })
    }

    func combinedSnapshot(_ root: URL) throws -> ActivitySnapshot {
        let host: String?
        do {
            host = try desktopHost(root)
        } catch DesktopError.multipleAccounts {
            throw DesktopError.multipleAccounts
        } catch {
            try Task.checkCancellation()
            return try snapshot(root, codexOnly: true)
        }
        guard var desktop = try? readDesktop(root, host: host) else {
            try Task.checkCancellation()
            return try snapshot(root, codexOnly: true, host: host)
        }
        guard let codex = try? snapshot(root, codexOnly: true, host: host),
              let usage = codex.usage[.chatGPT] else {
            try Task.checkCancellation()
            return desktop
        }
        desktop.sources.insert(.codex)
        desktop.readStateAvailable = codex.readStateAvailable
        let shared = desktop.usage[.chatGPT]?.limits ?? []
        desktop.usage[.chatGPT] = .init(tokens: usage.tokens, limits: shared.isEmpty ? usage.limits : shared)
        if shared.isEmpty { desktop.quotaSample = nil }
        desktop.chats.append(contentsOf: codex.chats)
        desktop.chats.sort { first, second in
            if first.working != second.working { return first.working }
            return (first.updatedAt ?? .distantPast) > (second.updatedAt ?? .distantPast)
        }
        return desktop
    }

    func snapshot(_ root: URL, codexOnly: Bool = false, host: String? = nil) throws -> ActivitySnapshot {
        let database = root.appendingPathComponent("state_5.sqlite")
        let unread = unreadIDs(root)
        var snapshot = ActivitySnapshot()
        snapshot.readStateAvailable = unread != nil
        var tokens: Int64 = 0
        var limits: [ActivitySnapshot.Limit] = []
        var scope = "1"
        if codexOnly {
            scope = "COALESCE(originator,'') != 'codex_work_desktop' AND COALESCE(thread_source,'') != 'guardian_review'"
            if host != nil {
                scope += " AND 'chatgpt:'||creator_account_id||':'||creator_user_id=?1"
            } else {
                var accounts = 0
                try query(database, "SELECT COUNT(DISTINCT creator_account_id||':'||creator_user_id) FROM threads WHERE \(scope)") {
                    accounts = Int(sqlite3_column_int($0, 0))
                }
                guard accounts <= 1 else { throw DesktopError.multipleAccounts }
            }
        }
        try query(database, "SELECT SUM(tokens_used) FROM threads WHERE \(scope)", binding: host) { statement in
            tokens = sqlite3_column_int64(statement, 0)
        }
        var rows: [(String, String, String, Bool?, Date)] = []
        let sql = """
        SELECT id, COALESCE(NULLIF(name,''), agent_nickname, substr(title,1,100), ''), rollout_path,
               CASE WHEN thread_id IS NOT NULL THEN first_unread_turn IS NOT NULL END,
               updated_at
        FROM threads LEFT JOIN thread_read_receipts ON id=thread_id
        WHERE archived=0 AND source NOT LIKE '%"guardian"%' AND \(scope)
        ORDER BY updated_at DESC
        """
        try query(database, sql, binding: host) { statement in
            func text(_ index: Int32) -> String { sqlite3_column_text(statement, index).map { String(cString: $0) } ?? "" }
            let receipt = sqlite3_column_type(statement, 3) == SQLITE_NULL ? nil : sqlite3_column_int(statement, 3) != 0
            rows.append((text(0), text(1), text(2), receipt, Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))))
        }
        var sample = ""
        let sessions = root.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        for (id, name, path, receipt, updatedAt) in rows {
            try Task.checkCancellation()
            guard UUID(uuidString: id) != nil else { continue }
            let recent = updatedAt > Date.now.addingTimeInterval(-86400)
            let pending = receipt ?? unread?.contains(id)
            guard recent || pending == true || sample.isEmpty else { continue }
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard url.path.hasPrefix(sessions), url.pathExtension == "jsonl",
                  let log = try? readLog(url) else { continue }
            if log.sample > sample {
                sample = log.sample
                limits = log.limits
            }
            let chat = ActivitySnapshot.Chat(id: id, name: name.isEmpty ? "Untitled chat" : name,
                                             working: log.status == "task_started" && recent,
                                             turn: log.turn, updatedAt: updatedAt)
            if chat.working || (log.status == "task_complete" && (pending ?? recent)) {
                snapshot.chats.append(chat)
            }
        }
        snapshot.chats.sort { $0.working && !$1.working }
        snapshot.usage[.chatGPT] = .init(tokens: tokens, limits: limits)
        return snapshot
    }
}

struct AIConnectionPreferences: DynamicProperty {
    @AppStorage("ai.codexBookmark") private var bookmark = Data()
    @AppStorage("ai.claudeDesktopBookmark") private var desktopBookmark = Data()
    @AppStorage("ai.claudeCodeBookmark") private var codeBookmark = Data()
    @AppStorage("ai.claudeLive") var live = false

    enum Folder: String {
        case chatGPT = ".codex"
        case desktop = "Library/Application Support/Claude"
        case code = ".claude"

        func valid(_ url: URL) -> Bool {
            let manager = FileManager.default
            switch self {
            case .chatGPT:
                return ["state_5.sqlite", "sqlite/codex.db"].contains { manager.fileExists(atPath: url.appendingPathComponent($0).path) }
            case .desktop:
                return ["plan-usage-history.json", "claude-code-sessions"].contains { manager.fileExists(atPath: url.appendingPathComponent($0).path) }
            case .code:
                return url.lastPathComponent == "projects" || manager.fileExists(atPath: url.appendingPathComponent("projects").path)
            }
        }
    }

    struct Selection: Equatable {
        let bookmarks: [Folder: Data]
        let live: Bool
        var empty: Bool { !live && bookmarks.values.allSatisfy(\.isEmpty) }

        var providers: [AIProvider] {
            var result: [AIProvider] = []
            if bookmarks[.chatGPT]?.isEmpty == false { result.append(.chatGPT) }
            if live || bookmarks[.desktop]?.isEmpty == false || bookmarks[.code]?.isEmpty == false {
                result.append(.claude)
            }
            return result
        }
    }

    var selection: Selection {
        Selection(bookmarks: [.chatGPT: bookmark, .desktop: desktopBookmark, .code: codeBookmark], live: live)
    }

    func storeBookmark(_ value: Data, for folder: Folder) {
        switch folder {
        case .chatGPT: bookmark = value
        case .desktop: desktopBookmark = value
        case .code: codeBookmark = value
        }
    }
}

struct AIActivityView: View {
    private var preferences = AIConnectionPreferences()
    private var display = AIDisplayPreferences()
    @State private var reader = ActivityReader()
    @State private var snapshot: ActivitySnapshot?
    @State private var error: String?
    let sample: ActivitySnapshot?
    let openConnections: (() -> Void)?

    init(sample: ActivitySnapshot? = nil, openConnections: (() -> Void)? = nil) {
        self.sample = sample
        self.openConnections = openConnections
    }

    private var connections: AIConnectionPreferences.Selection { preferences.selection }

    var body: some View {
        Group {
            if let sample {
                ActivityDashboard(data: sample, isSample: true)
            } else {
                #if NOTCH_PREVIEW
                if let snapshot {
                    ActivityDashboard(data: snapshot)
                } else if let error {
                    Text(error)
                } else {
                    ProgressView().controlSize(.small)
                }
                #else
                if connections.empty || (error != nil && snapshot == nil) {
                    VStack(spacing: 10) {
                        Text(connections.empty ? "Connect an AI app to see its activity." : error ?? "")
                            .font(.system(size: 13, weight: .medium))
                        if let openConnections {
                            Button(action: openConnections) {
                                Label("Open Settings", systemImage: "gearshape")
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                            .help("Open Settings → Connections")
                        }
                    }
                } else if let snapshot, !snapshot.usage.isEmpty {
                    ActivityDashboard(data: snapshot, layout: display.layout, order: display.order,
                                      openConnections: openConnections, warning: error)
                } else {
                    ProgressView().controlSize(.small)
                }
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if NOTCH_PREVIEW
        .frame(height: 132)
        #endif
        .foregroundStyle(.white).tint(.white)
        .task(id: connections) { await refresh(connections) }
    }

    @MainActor private func refresh(_ requested: AIConnectionPreferences.Selection) async {
        guard sample == nil else { return }
        #if NOTCH_PREVIEW
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        while !Task.isCancelled {
            do { snapshot = try await reader.snapshot(root); error = nil }
            catch { self.error = "Could not read local Codex activity." }
            try? await Task.sleep(for: .seconds(2))
        }
        #else
        snapshot = nil
        error = nil
        guard !requested.empty else { return }
        var folders: [AIConnectionPreferences.Folder: URL] = [:]
        var accessIssue: String?
        defer { folders.values.forEach { $0.stopAccessingSecurityScopedResource() } }
        for (key, data) in requested.bookmarks where !data.isEmpty {
            var stale = false
            guard let selected = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                          relativeTo: nil, bookmarkDataIsStale: &stale), !stale,
                  selected.startAccessingSecurityScopedResource() else {
                accessIssue = "Reconnect ~/\(key.rawValue)."
                continue
            }
            folders[key] = selected
        }
        while !Task.isCancelled {
            var latest = ActivitySnapshot(sources: [])
            var issue = accessIssue
            if let root = folders[.chatGPT] {
                do { latest = try await reader.combinedSnapshot(root) }
                catch ActivityReader.DesktopError.multipleAccounts { issue = "Multiple ChatGPT accounts. Chats hidden." }
                catch { issue = "Check your .codex folder." }
            }
            guard !Task.isCancelled else { return }
            let monitorStatus = ClaudeMonitor.shared.status
            let watching = requested.live && ["Live", "Window title only", "Waiting for a Claude window", "Open Claude"].contains(monitorStatus)
            if requested.live && monitorStatus == "Allow Accessibility" { issue = "Allow Accessibility for Claude Desktop." }
            if requested.live && monitorStatus == "Helper unavailable" { issue = "Restart AI Notch Monitor to reconnect its helper." }
            if folders[.desktop] != nil || folders[.code] != nil || watching {
                do {
                    let claude = try await ClaudeActivityReader.shared.snapshot(desktop: folders[.desktop],
                        code: folders[.code], live: watching ? ClaudeMonitor.shared.chats : nil)
                    latest.addClaude(claude)
                } catch ActivityReader.DesktopError.multipleAccounts { issue = "Multiple Claude accounts. Code history hidden." }
                catch { issue = "Check your Claude folder." }
            }
            guard !Task.isCancelled else { return }
            snapshot = latest.usage.isEmpty ? nil : latest
            error = issue
            try? await Task.sleep(for: .seconds(2))
        }
        #endif
    }
}

struct ActivityDashboard: View {
    let data: ActivitySnapshot
    var isSample = false
    var layout = AIActivityLayout.usageGrid
    var order = AIProviderOrder()
    var openConnections: (() -> Void)? = nil
    var warning: String? = nil
    @State private var selected: AIProvider?
    @State private var openFailed = false
    @State private var copiedResume = false
    @State private var dismissed = UserDefaults.standard.dictionary(forKey: "ai.viewedTurns") as? [String: String] ?? [:]

    private var chats: [ActivitySnapshot.Chat] {
        data.chats.filter { chat in
            data.usage[chat.provider] != nil &&
                (selected == nil || selected == chat.provider) &&
                (chat.working || dismissed[chat.rowKey] != chat.turn)
        }
    }

    var body: some View {
        let providers = order.visible(data.connectedProviders)
        Group {
            if layout == .sideBySide, selected == nil {
                providerColumns(providers)
            } else {
                HStack(spacing: 16) {
                    VStack(spacing: 10) {
                        if let provider = layout == .sideBySide ? selected : (providers.count == 1 ? providers.first : nil),
                           let usage = data.usage[provider] {
                            singleProvider(provider, usage)
                        } else {
                            usageRow(providers.prefix(providers.count / 2))
                            usageRow(providers.dropFirst(providers.count / 2))
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                    Divider().overlay(.white.opacity(0.12))
                    activity.frame(minWidth: 0, maxWidth: .infinity)
                }
            }
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .onChange(of: layout) { _, _ in selected = nil }
        .onChange(of: providers) { _, connected in
            if let selected, !connected.contains(selected) || connected.count < 2 && layout == .usageGrid {
                self.selected = nil
            }
        }
    }

    private func providerColumns(_ providers: [AIProvider]) -> some View {
        let visible = chats
        let hasNotice = copiedResume || openFailed || warning != nil
        return VStack(spacing: 4) {
            HStack(spacing: providers.count > 2 ? 9 : 16) {
                ForEach(providers, id: \.self) { provider in
                    if provider != providers.first { Divider().overlay(.white.opacity(0.12)) }
                    if let usage = data.usage[provider] {
                        let rows = visible.filter { $0.provider == provider }
                        VStack(spacing: 8) {
                            tile(provider, usage, wide: providers.count <= 2)
                                .accessibilityHint("Show usage details and activity")
                            if rows.isEmpty {
                                Text("No active or unread chats")
                                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if rows.count <= 2 && !hasNotice {
                                VStack(spacing: 4) {
                                    ForEach(rows, id: \.rowKey) { chat in chatRow(chat, inColumn: true) }
                                }
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 4) {
                                        ForEach(rows, id: \.rowKey) { chat in
                                            chatRow(chat, inColumn: true)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            if hasNotice {
                HStack {
                    if copiedResume { Text("Resume copied") }
                    if openFailed { Text("Couldn’t open chat") }
                    if let warning, let openConnections {
                        Button(action: openConnections) {
                            Label(warning, systemImage: "exclamationmark.circle")
                        }.buttonStyle(.plain)
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func singleProvider(_ provider: AIProvider, _ usage: ActivitySnapshot.Usage) -> some View {
        let compact = usage.limits.count > 1
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                provider.icon(size: compact ? 22 : 28)
                Text(provider.rawValue).font(.system(size: 15, weight: .semibold))
            }
            Spacer(minLength: 4)
            if usage.limits.isEmpty {
                if provider == .claude {
                    claudeSummary
                } else {
                    Text(data.sources.contains(.desktop) ? "Check Settings → Usage in ChatGPT" : "No current quota")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }
            ForEach(usage.limits.indices, id: \.self) { index in
                let limit = usage.limits[index]
                VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                    HStack {
                        Text(provider == .claude ? limit.label : data.quotaSample != nil ? "Shared · \(limit.label)" : data.combined ? "Codex · \(limit.label)" : limit.label)
                        Spacer()
                        Text("\(limit.remaining, specifier: "%.0f")% left").fontWeight(.semibold)
                    }
                    meter(limit).frame(height: compact ? 4 : 6)
                    Text(limit.resetLabel(now: .now)).foregroundStyle(.white.opacity(0.8))
                }
                Spacer(minLength: 4)
            }
            if provider == .claude && !isSample {
                if data.claudeTokensAvailable {
                    HStack {
                        Text("Code tokens").foregroundStyle(.secondary)
                        Spacer()
                        Text(usage.tokens.formatted())
                    }
                } else if !usage.limits.isEmpty {
                    claudeSummary
                }
            } else if data.combined {
                HStack(spacing: 12) {
                    tokenColumn("Local Work tokens", data.localWorkTokens, alignment: .leading)
                        .help("Local ChatGPT Work sessions only. Regular chat tokens are unavailable.")
                    tokenColumn("Codex tokens", usage.tokens, alignment: .trailing)
                        .help("Local Codex chats and agents, excluding ChatGPT Work.")
                }
            } else if data.sources.contains(.desktop) {
                HStack {
                    Text("Local Work tokens").foregroundStyle(.secondary)
                    Spacer()
                    Text(data.localWorkTokens?.formatted() ?? "Unavailable")
                }
                .help("Local ChatGPT Work sessions only. Desktop does not report total tokens for regular chats.")
            } else {
                HStack {
                    Text("Total tokens").foregroundStyle(.secondary)
                    Spacer()
                    Text(usage.tokens.formatted())
                }
            }
        }
        .font(.system(size: compact ? 11 : 12, weight: .medium))
        .help(usageHint(provider, usage))
    }

    private var claudeSummary: some View {
        HStack(spacing: 6) {
            let active = data.chats.filter { $0.provider == .claude && $0.working }.count
            if active > 0 {
                Image(systemName: "waveform")
                Text("\(active) working")
            } else {
                Text(data.sources.contains(.claudeDesktop) ? "Desktop" : "Claude Code")
                if data.sources.contains(.claudeDesktop) && data.sources.contains(.claudeCode) {
                    Text("· Code")
                }
            }
            Spacer()
            if let newChat = URL(string: "claude://claude.ai/new"), data.sources.contains(.claudeDesktop) {
                Button { _ = NSWorkspace.shared.open(newChat) } label: {
                    Label("New chat", systemImage: "square.and.pencil")
                }.buttonStyle(.plain)
            }
        }.foregroundStyle(.white.opacity(0.76))
    }

    private func tokenColumn(_ label: String, _ count: Int64?, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).foregroundStyle(.secondary).font(.system(size: 10.5, weight: .medium))
            Text(count?.formatted() ?? "Unavailable").fontWeight(.semibold)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
    }

    private func meter(_ limit: ActivitySnapshot.Limit?) -> some View {
        Capsule().fill(.white.opacity(0.19))
            .overlay(alignment: .leading) {
                if let limit {
                    GeometryReader { proxy in
                        Capsule().fill(.white).frame(width: proxy.size.width * limit.remaining / 100)
                    }
                }
            }
    }

    private func usageRow(_ providers: ArraySlice<AIProvider>) -> some View {
        HStack(spacing: 16) {
            ForEach(providers, id: \.self) { provider in
                if let usage = data.usage[provider] {
                    tile(provider, usage, wide: providers.count == 1)
                }
            }
        }
    }

    private func tile(_ provider: AIProvider, _ usage: ActivitySnapshot.Usage, wide: Bool) -> some View {
        let limit = usage.limits.min { $0.remaining < $1.remaining }
        let active = selected == provider
        let reset = limit?.resetLabel(now: .now)
        return Button {
            selected = active ? nil : provider
        } label: {
            VStack(alignment: .leading, spacing: wide ? 6 : 3) {
                HStack(spacing: 5) {
                    provider.icon(size: wide ? 23 : 19)
                    Text(provider.rawValue).font(.system(size: wide ? 13 : 12, weight: .semibold))
                    Spacer(minLength: 1)
                    if let limit {
                        Text("\(limit.remaining, specifier: "%.0f")% left")
                    } else if provider == .claude && data.claudeTokensAvailable {
                        Text("\(usage.tokens.formatted()) Code tokens").foregroundStyle(.secondary)
                    } else if provider != .claude {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                if limit == nil && provider == .claude && !isSample {
                    Divider().overlay(.white.opacity(0.15))
                    HStack {
                        Text(claudeSources).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(data.chats.filter { $0.provider == .claude && $0.working }.count) working")
                    }
                } else {
                    meter(limit).frame(height: wide ? 5 : 4)
                    let details = wide ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                    details {
                        if provider == .claude && !isSample {
                            Text(data.claudeTokensAvailable ? "\(usage.tokens.formatted()) Code tokens" : claudeSources).foregroundStyle(.secondary)
                        } else if provider == .chatGPT && data.combined && !isSample {
                            Text("\(usage.tokens.formatted()) Codex tokens").foregroundStyle(.secondary)
                                .help("Codex tokens · Local Work tokens \(data.localWorkTokens?.formatted() ?? "unavailable")")
                        } else {
                            Text("\(usage.tokens.formatted()) tokens").foregroundStyle(.secondary)
                        }
                        if wide { Spacer(minLength: 2) }
                        Text(reset ?? "No current quota").foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .font(.system(size: wide ? 11 : 10.5))
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(height: 61)
            .background {
                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(active ? 0.12 : 0)).padding(-5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(usageHint(provider, usage))
    }

    private var claudeSources: String {
        if data.sources.contains(.claudeCode) && data.sources.contains(.claudeDesktop) { return "Desktop · Code" }
        return data.sources.contains(.claudeCode) ? "Code" : "Desktop"
    }

    private func usageHint(_ provider: AIProvider, _ usage: ActivitySnapshot.Usage) -> String {
        var source = provider.rawValue
        if provider == .claude && !isSample {
            source += " · " + claudeSources
            if usage.limits.isEmpty { source += "\nNo usage percentage reported by Claude." }
            if let date = data.claudeQuotaSample { source += "\nUpdated " + date.formatted() }
        } else if let sample = data.quotaSample, !usage.limits.isEmpty {
            source += "\nShared ChatGPT and Codex allowance last reported \(sample.formatted(date: .abbreviated, time: .shortened))"
        }
        let details = usage.limits.map { limit in
            let date = limit.resetDate?.formatted(date: .abbreviated, time: .shortened)
            return "\(limit.label) · \(Int(limit.remaining.rounded()))% left · \(date.map { "Resets " + $0 } ?? "Reset unavailable")"
        }
        return ([source] + details).joined(separator: "\n")
    }

    private var activity: some View {
        let visible = chats
        let working = visible.filter(\.working).count
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if selected != nil {
                    Button { selected = nil } label: {
                        Label("All chats", systemImage: "chevron.left")
                    }.buttonStyle(.plain)
                } else {
                    Text("Activity").font(.system(size: 12, weight: .semibold))
                }
                Spacer(minLength: 2)
                if copiedResume {
                    Text("Resume copied").foregroundStyle(.secondary)
                } else if openFailed {
                    Text("Couldn’t open chat").foregroundStyle(.secondary)
                } else if !data.readStateAvailable && !isSample {
                    Text("Limited read sync").foregroundStyle(.secondary)
                } else {
                    Text("\(working) working · \(visible.count - working) finished").foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.82)
                }
                if let warning, let openConnections {
                    Button(action: openConnections) {
                        Image(systemName: "exclamationmark.circle")
                            .frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.8))
                    .accessibilityLabel("Open Settings for a connection issue").help(warning)
                }
            }
            if layout == .usageGrid, selected == .chatGPT, data.combined, let count = data.localWorkTokens {
                HStack {
                    Text("Local Work tokens")
                    Spacer()
                    Text(count.formatted())
                }.font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            let windows = layout == .usageGrid ? (selected.flatMap { data.usage[$0]?.limits } ?? []) : []
            if windows.count > 1 {
                ForEach(windows.indices, id: \.self) { index in
                    let limit = windows[index]
                    HStack {
                        Text("\(limit.label) · \(limit.remaining, specifier: "%.0f")% left")
                        Spacer()
                        Text(limit.resetLabel(now: .now)).foregroundStyle(.secondary)
                    }.font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            if visible.isEmpty {
                Text("No active or unread chats")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.count <= 4 && windows.count < 2 && selected == nil {
                VStack(spacing: 4) {
                    ForEach(visible, id: \.rowKey) { chat in chatRow(chat) }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visible, id: \.rowKey) { chat in chatRow(chat) }
                    }
                }.id(selected)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func markViewed(_ chat: ActivitySnapshot.Chat) {
        guard !chat.working, !chat.turn.isEmpty else { return }
        dismissed[chat.rowKey] = chat.turn
        if !isSample { UserDefaults.standard.set(dismissed, forKey: "ai.viewedTurns") }
    }

    private func open(_ chat: ActivitySnapshot.Chat) {
        openFailed = false
        copiedResume = false
        if isSample { markViewed(chat); return }
        #if !NOTCH_PREVIEW
        if chat.source == .claudeDesktop, chat.id == ClaudeChats.currentWindow {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first {
                openFailed = !app.activate()
            } else { openFailed = true }
            return
        }
        #endif
        if chat.source == .claudeCode, chat.desktopCodeID == nil, UUID(uuidString: chat.id) != nil {
            NSPasteboard.general.clearContents()
            copiedResume = NSPasteboard.general.setString("claude --resume \(chat.id)", forType: .string)
            if copiedResume { markViewed(chat) }
            return
        }
        guard let link = data.link(for: chat) else { openFailed = true; return }
        if chat.source == .desktop || chat.provider == .claude {
            let bundle = chat.provider == .claude ? "com.anthropic.claudefordesktop" : "com.openai.codex"
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
                openFailed = true
                return
            }
            NSWorkspace.shared.open([link], withApplicationAt: app, configuration: .init()) { application, error in
                DispatchQueue.main.async {
                    if application != nil && error == nil { markViewed(chat) }
                    else { openFailed = true }
                }
            }
        } else if NSWorkspace.shared.open(link) {
            markViewed(chat)
        } else {
            openFailed = true
        }
    }

    private func chatRow(_ chat: ActivitySnapshot.Chat, inColumn: Bool = false) -> some View {
        let compact = inColumn && data.connectedProviders.count > 2
        let multipleSources = chat.provider == .chatGPT ? data.combined :
            data.sources.contains(.claudeDesktop) && data.sources.contains(.claudeCode)
        return Button {
            open(chat)
        } label: {
            HStack(spacing: 6) {
                if !inColumn && data.connectedProviders.count > 1 && !isSample {
                    chat.provider.icon(size: 15)
                }
                if !compact && !isSample && (inColumn ? multipleSources : data.sources.count > 1) {
                    Text(chat.source.rawValue)
                        .font(.system(size: 9.5, weight: .semibold))
                        .frame(width: 45, height: 16)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                } else if !inColumn {
                    chat.provider.icon(size: 16)
                }
                Text(chat.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: chat.working ? "waveform" : "checkmark.circle.fill")
                    .symbolEffect(.variableColor, isActive: chat.working).frame(width: 13)
                if !compact { Text(chat.working ? "Working" : "Finished").fixedSize() }
            }
            .foregroundStyle(.white.opacity(chat.working ? 1 : 0.73))
            .padding(.horizontal, 8).frame(height: 25)
            .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityValue(chat.working ? "Working" : "Finished")
        .help(isSample ? "Sample · \(chat.name)" : chat.source == .claudeCode && chat.desktopCodeID == nil
              ? "Copy the Claude Code resume command for \(chat.name)" : "Open \(chat.name) in \(chat.source.rawValue)")
    }
}
