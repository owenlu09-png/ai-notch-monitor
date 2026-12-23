import Foundation
import Observation

struct ClaudeWindowState: Decodable {
    struct Link: Decodable {
        var id: String
        var name: String
    }
    var links: [Link]
    var current: String?
    var name: String?
    var working: Bool
    var active: Bool
    var complete: Bool
    var windowTitle: String?
    var waitingForWindow: Bool?
}

struct ClaudeChats {
    typealias Chat = ActivitySnapshot.Chat
    static let currentWindow = "current-window"
    private var pending: [String: Chat] = [:]
    private var idle = Set<String>()

    func activity(now: Date) -> [Chat] {
        pending.values.filter { !$0.working || now.timeIntervalSince($0.updatedAt ?? .distantPast) < 3600 }
    }

    mutating func observe(_ page: ClaudeWindowState, now: Date = .now) {
        // A window without a conversation URL can be activated, but it cannot
        // serve as a permanent identifier or a link to a specific chat.
        if let name = page.windowTitle, !name.isEmpty, page.current == nil, page.working {
            pending[Self.currentWindow] = Chat(id: Self.currentWindow, name: name, working: true,
                                               turn: "", provider: .claude, updatedAt: now, source: .claudeDesktop)
        } else {
            pending.removeValue(forKey: Self.currentWindow)
        }
        if let id = page.current, UUID(uuidString: id) != nil {
            let fallback = page.links.first { $0.id == id }?.name ?? "Claude chat"
            let title = page.name.flatMap { $0.isEmpty || $0 == "Claude" ? nil : $0 } ?? fallback
            if page.working {
                idle.remove(id)
                let turn = pending[id].flatMap { $0.working ? $0.turn : nil } ?? UUID().uuidString
                pending[id] = Chat(id: id, name: title, working: true, turn: turn, provider: .claude,
                                   updatedAt: now, source: .claudeDesktop)
            } else if page.complete, let last = pending[id] {
                if page.active {
                    pending.removeValue(forKey: id)
                    idle.remove(id)
                } else if last.working && !idle.insert(id).inserted {
                    pending[id] = Chat(id: id, name: title, working: false, turn: last.turn,
                                       provider: .claude, updatedAt: now, source: .claudeDesktop)
                    idle.remove(id)
                }
            }
        }
    }
}

@MainActor @Observable final class ClaudeMonitor {
    static let shared = ClaudeMonitor()
    private var task: Task<Void, Never>?
    private(set) var chats = ClaudeChats()
    private(set) var status = "Off"
    var fetch: (() async throws -> Data?)?
    var authorize: (() async -> Bool)?

    func update(enabled: Bool, requestPermission: Bool = false) {
        task?.cancel()
        guard enabled else {
            task = nil
            chats = ClaudeChats()
            status = "Off"
            return
        }
        status = "Checking…"
        task = Task {
            if requestPermission { _ = await authorize?() }
            while !Task.isCancelled {
                do {
                    let bytes = try await fetch?()
                    guard !Task.isCancelled else { return }
                    if let bytes {
                        if bytes.isEmpty {
                            status = "Open Claude"
                        } else {
                            let window = try JSONDecoder().decode(ClaudeWindowState.self, from: bytes)
                            chats.observe(window)
                            if window.waitingForWindow == true { status = "Waiting for a Claude window" }
                            else if window.windowTitle != nil { status = "Window title only" }
                            else { status = "Live" }
                        }
                    } else {
                        status = "Allow Accessibility"
                        chats = ClaudeChats()
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    status = "Helper unavailable"
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

actor ClaudeActivityReader {
    static let shared = ClaudeActivityReader()
    typealias Chat = ActivitySnapshot.Chat
    typealias Limit = ActivitySnapshot.Limit

    private struct Index: Decodable {
        var cliSessionId: String?
        var title: String?
        var name: String?
        var lastActivityAt: Double?
        var isArchived: Bool?
    }

    private struct Entry: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                let input_tokens: Int64?
                let output_tokens: Int64?
                let cache_creation_input_tokens: Int64?
                let cache_read_input_tokens: Int64?
                var total: Int64 {
                    [input_tokens, output_tokens, cache_creation_input_tokens, cache_read_input_tokens]
                        .compactMap { $0 }.reduce(0) { $0 + min(1_000_000_000, max(0, $1)) }
                }
            }
            var id: String?
            var stop_reason: String?
            var usage: Usage?
        }
        var type: String
        var subtype: String?
        var uuid: String?
        var timestamp: String?
        var customTitle: String?
        var aiTitle: String?
        var message: Message?
        var isMeta: Bool?
        var isApiErrorMessage: Bool?
    }

    private struct Transcript {
        var name: String?
        var custom: String?
        var offset: UInt64 = 0
        var size: UInt64 = 0
        var modified = Date.distantPast
        var fileID: UInt64 = 0
        var messages: [String: Int64] = [:]
        var turn = ""
        var working = false
        var finished = false
        var activity: Date?

        mutating func consume(_ entry: Entry, formatter: ISO8601DateFormatter) {
            if let title = entry.customTitle { custom = title }
            if let title = entry.aiTitle { name = title }
            switch entry.type {
            case "user" where entry.isMeta != true:
                turn = entry.uuid ?? entry.timestamp ?? ""
                working = true
                finished = false
            case "assistant":
                guard let message = entry.message else { return }
                if let id = message.id, let usage = message.usage, usage.total > 0 {
                    messages[id] = usage.total
                }
                let failed = entry.isApiErrorMessage == true
                working = !failed && (message.stop_reason == "tool_use" || message.stop_reason == nil)
                finished = !failed && !working
                if finished { turn = message.id ?? entry.uuid ?? turn }
            case "system" where entry.subtype == "turn_duration":
                working = false
                finished = !turn.isEmpty
            case "system" where ["error", "turn_aborted", "interrupted"].contains(entry.subtype):
                working = false
                finished = false
            default: return
            }
            if let timestamp = entry.timestamp {
                activity = formatter.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp)
            }
        }
    }

    private var cache: [URL: Transcript] = [:]
    private let decoder = JSONDecoder()
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    func clear() { cache.removeAll() }

    private func children(_ directory: URL) -> [URL] {
        guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return [] }
        let entries = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
        return (entries ?? []).filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false }
    }

    private func smallFile(_ url: URL) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isSymbolicLink == false, values.isRegularFile == true,
              let size = values.fileSize, size < 4_194_304 else { return nil }
        return try? Data(contentsOf: url)
    }

    private func transcript(_ url: URL) throws -> Transcript {
        let info = try FileManager.default.attributesOfItem(atPath: url.path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              let size = info[.size] as? UInt64, let modified = info[.modificationDate] as? Date,
              let identifier = info[.systemFileNumber] as? UInt64 else { throw CocoaError(.fileReadUnknown) }
        var state = cache[url] ?? Transcript()
        if state.fileID == identifier && state.size == size && state.modified == modified { return state }
        if state.fileID != identifier || state.size >= size { state = Transcript() }
        state.fileID = identifier
        state.size = size
        state.modified = modified
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: state.offset)
        var partial = Data()
        var skipping = false
        var position = state.offset
        while position < size {
            try Task.checkCancellation()
            guard let block = try handle.read(upToCount: Int(min(262144, size - position))), !block.isEmpty else { break }
            var start = block.startIndex
            while let end = block[start...].firstIndex(of: 10) {
                if !skipping {
                    partial.append(block[start..<end])
                    if let entry = try? decoder.decode(Entry.self, from: partial) {
                        state.consume(entry, formatter: formatter)
                    }
                }
                partial.removeAll(keepingCapacity: true)
                skipping = false
                start = end + 1
                state.offset = position + UInt64(start)
            }
            if !skipping {
                partial.append(block[start...])
                skipping = partial.count > 8_388_608
            }
            position += UInt64(block.count)
        }
        cache[url] = state
        if !skipping, !partial.isEmpty, let entry = try? decoder.decode(Entry.self, from: partial) {
            state.consume(entry, formatter: formatter)
            cache[url] = state
        }
        return state
    }

    private func index(_ root: URL) throws -> [String: Chat] {
        let sessions = root.appendingPathComponent("claude-code-sessions")
        var records: [String: Chat] = [:]
        var profile: URL?
        for account in children(sessions) where UUID(uuidString: account.lastPathComponent) != nil {
            for organization in children(account) where UUID(uuidString: organization.lastPathComponent) != nil {
                for url in children(organization) where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
                    try Task.checkCancellation()
                    let local = String(url.deletingPathExtension().lastPathComponent.dropFirst(6)).lowercased()
                    guard UUID(uuidString: local) != nil, let bytes = smallFile(url),
                          let entry = try? decoder.decode(Index.self, from: bytes), entry.isArchived != true else { continue }
                    if let profile, profile != organization { throw ActivityReader.DesktopError.multipleAccounts }
                    profile = organization
                    let id = entry.cliSessionId?.lowercased() ?? local
                    guard UUID(uuidString: id) != nil else { continue }
                    let date = entry.lastActivityAt.map { Date(timeIntervalSince1970: $0 / 1000) }
                    let name = entry.title ?? entry.name ?? "Code · \(id.prefix(6))"
                    records[id] = Chat(id: id, name: String(name.prefix(100)), working: false, turn: "",
                                       provider: .claude, updatedAt: date, source: .claudeCode, desktopCodeID: local)
                }
            }
        }
        return records
    }

    private func limits(_ data: Data, history: Bool, now: Date) -> ([Limit], Date?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], nil) }
        var values = json
        var sample: Date?
        if history {
            guard let last = (json["samples"] as? [[String: Any]])?.last,
                  let utilization = last["u"] as? [String: Any],
                  let timestamp = last["t"] as? Double else { return ([], nil) }
            sample = Date(timeIntervalSince1970: timestamp / 1000)
            values = utilization
        }
        var result: [Limit] = []
        for (key, minutes) in [("five_hour", 300), ("seven_day", 10080)] {
            let item = values[key] as? [String: Any]
            guard let used = (item?["used_percentage"] ?? item?["utilization"] ?? values[key]) as? Double,
                  (0...100).contains(used) else { continue }
            let raw = item?["resets_at"]
            var reset = raw as? Double
            if let timestamp = raw as? String {
                reset = (formatter.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp))?.timeIntervalSince1970
            }
            if let value = reset, value > 1e12 { reset = value / 1000 }
            if let reset {
                guard reset > now.timeIntervalSince1970 else { continue }
            } else {
                guard let sample, abs(sample.timeIntervalSince(now)) < 300 else { continue }
            }
            result.append(.init(used_percent: used, window_minutes: minutes, resets_at: reset))
        }
        return (result, result.isEmpty ? nil : sample)
    }

    func snapshot(desktop: URL?, code: URL?, live: ClaudeChats?, now: Date = .now) throws -> ActivitySnapshot {
        var snapshot = ActivitySnapshot(sources: [])
        guard desktop != nil || code != nil || live != nil else { return snapshot }
        var codeChats: [String: Chat] = [:]
        var usage: [Limit] = []
        var totals: [String: Int64] = [:]
        var seen = Set<URL>()
        if let desktop {
            snapshot.sources.insert(.claudeDesktop)
            codeChats = try index(desktop)
            if let bytes = smallFile(desktop.appendingPathComponent("plan-usage-history.json")) {
                (usage, snapshot.claudeQuotaSample) = limits(bytes, history: true, now: now)
            }
        }
        if let code {
            snapshot.sources.insert(.claudeCode)
            if let data = smallFile(code.appendingPathComponent("boring-notch-limits.json")) {
                let saved = limits(data, history: false, now: now).0
                if !saved.isEmpty && usage.isEmpty { usage = saved }
            }
            let projects = code.lastPathComponent == "projects" ? code : code.appendingPathComponent("projects")
            for project in children(projects) where project.hasDirectoryPath {
                for file in children(project) where file.pathExtension == "jsonl" {
                    try Task.checkCancellation()
                    let id = file.deletingPathExtension().lastPathComponent.lowercased()
                    guard UUID(uuidString: id) != nil, let log = try? transcript(file) else { continue }
                    seen.insert(file)
                    for (key, value) in log.messages { totals[key] = max(totals[key] ?? 0, value) }
                    let entry = codeChats[id]
                    let title = log.custom ?? log.name ?? entry?.name ?? "Code · \(id.prefix(6))"
                    let updated = log.activity ?? log.modified
                    let age = now.timeIntervalSince(updated)
                    let working = log.working && age < 3600
                    let chat = Chat(id: id, name: String(title.prefix(100)), working: working, turn: log.turn,
                                    provider: .claude, updatedAt: updated, source: .claudeCode, desktopCodeID: entry?.desktopCodeID)
                    if working || (log.finished && age < 86400) { snapshot.chats.append(chat) }
                }
            }
        }
        cache = cache.filter { seen.contains($0.key) }
        if !codeChats.isEmpty { snapshot.sources.insert(.claudeCode) }
        if let live {
            snapshot.sources.insert(.claudeDesktop)
            snapshot.chats.append(contentsOf: live.activity(now: now))
        }
        snapshot.readStateAvailable = true
        snapshot.claudeTokensAvailable = !totals.isEmpty
        snapshot.usage[.claude] = .init(tokens: totals.values.reduce(0, +), limits: usage, now: now)
        snapshot.sortActivity()
        return snapshot
    }
}

extension ActivitySnapshot {
    mutating func sortActivity() {
        chats.sort { first, second in
            if first.working != second.working { return first.working }
            return (first.updatedAt ?? .distantPast) > (second.updatedAt ?? .distantPast)
        }
    }

    mutating func addClaude(_ claude: ActivitySnapshot) {
        guard let usage = claude.usage[.claude] else { return }
        if self.usage.isEmpty { readStateAvailable = claude.readStateAvailable }
        sources.formUnion(claude.sources)
        self.usage[.claude] = usage
        claudeTokensAvailable = claude.claudeTokensAvailable
        claudeQuotaSample = claude.claudeQuotaSample
        chats.append(contentsOf: claude.chats)
        sortActivity()
    }
}
