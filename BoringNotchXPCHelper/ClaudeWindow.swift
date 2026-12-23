import AppKit
import ApplicationServices

extension BoringNotchXPCHelper {
    func claudeActivity(with reply: @escaping (Data?) -> Void) {
        guard AXIsProcessTrusted() else { reply(nil); return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop")
        guard let app = apps.first(where: \.isActive) ?? apps.first else { reply(Data()); return }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.25)
        // Electron can expose a native window without its web content until an
        // assistive client asks it to enable the accessibility tree.
        if claudeAccessibilityPID != app.processIdentifier {
            if AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
                claudeAccessibilityPID = app.processIdentifier
            }
        }
        var reader = ClaudeWindow()
        reply(reader.snapshot(application, active: app.isActive))
    }
}

struct ClaudeWindow {
    private var remaining = 600
    private let deadline = ProcessInfo.processInfo.systemUptime + 0.9
    private var current: String?
    private var title = ""
    private var busy = false
    private var links: [[String: String]] = []
    private var foundPage = false
    private var foundChats = false
    private var incomplete = false

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func label(_ element: AXUIElement) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let text = attribute(element, key) as? String, !text.isEmpty {
                return String(text.prefix(160))
            }
        }
        return ""
    }

    static func chatTitle(_ raw: String) -> String {
        let name = raw.replacingOccurrences(of: #" (?:-|–|—) Claude$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ["claude", "new chat", "settings", "chats", "recents", "projects", "artifacts", "home"].contains(name.lowercased()) ? "" : name
    }

    static func route(_ raw: String) -> [String] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("/chat/") { return text.split(separator: "/").map(String.init) }
        let address = text.hasPrefix("claude.ai/") ? "https://" + text : text
        guard let url = URL(string: address), url.host?.lowercased() == "claude.ai",
              ["https", "claude", "app"].contains(url.scheme?.lowercased()) else { return [] }
        return url.path.split(separator: "/").map(String.init)
    }

    private func path(_ element: AXUIElement, link: Bool = false) -> [String] {
        let keys = link ? [kAXURLAttribute, kAXValueAttribute] : [kAXURLAttribute, kAXDocumentAttribute]
        for key in keys {
            guard let raw = attribute(element, key),
                  let value = (raw as? URL)?.absoluteString ?? (raw as? String) else { continue }
            let route = Self.route(value)
            if !route.isEmpty { return route }
        }
        return []
    }

    static func chatID(_ path: [String]) -> String? {
        guard path.count == 2, path[0] == "chat", UUID(uuidString: path[1]) != nil else { return nil }
        return path[1].lowercased()
    }

    private mutating func visit(_ element: AXUIElement, depth: Int, navigation: Bool) {
        guard remaining > 0, depth < 30, ProcessInfo.processInfo.systemUptime < deadline else {
            incomplete = true
            return
        }
        remaining -= 1
        guard let role = attribute(element, kAXRoleAttribute) as? String else { return }
        var insideNavigation = navigation
        switch role {
        case "AXWebArea":
            guard !foundPage else { return }
            foundPage = true
            let route = path(element)
            current = Self.chatID(route) ?? current
            if let section = route.first {
                insideNavigation = ["chats", "recents"].contains(section)
                if section != "chat" { title = "" }
            }
            if current != nil {
                let name = Self.chatTitle(label(element))
                if !name.isEmpty { title = name }
            }
        case "AXGroup", "AXLandmarkRegion", "AXLandmarkNavigation":
            if !navigation, depth < 17 {
                let group = label(element)
                if group == "Chat messages" { foundChats = true; return }
                if ["Sidebar", "Navigation", "Chats and tasks"].contains(group) || role == "AXLandmarkNavigation" {
                    insideNavigation = true
                }
            }
        case "AXLink":
            guard insideNavigation, links.count < 30, let id = Self.chatID(path(element, link: true)) else { return }
            let name = label(element)
            if !name.isEmpty, !links.contains(where: { $0["id"] == id }) {
                links.append(["id": id, "name": name])
            }
            return
        case "AXButton":
            if !navigation {
                let name = label(element)
                if ["stop", "stop response", "stop generating", "stop streaming"].contains(name.lowercased()) {
                    busy = true
                } else if name.hasSuffix(", rename chat") {
                    title = String(name.dropLast(", rename chat".count))
                    foundChats = true
                }
            }
            return
        case "AXTextArea", "AXTextField", "AXStaticText", "AXImage", "AXMenuBar", "AXCode", "AXArticle":
            return
        default: break
        }
        guard let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
        if children.count > 100 { incomplete = true }
        for child in children.prefix(100) {
            visit(child, depth: depth + 1, navigation: insideNavigation)
        }
    }

    static func matchingID(_ title: String, in links: [[String: String]]) -> String? {
        guard !title.isEmpty else { return nil }
        let matches = links.filter { $0["name"] == title }
        return matches.count == 1 ? matches.first?["id"] : nil
    }

    mutating func snapshot(_ app: AXUIElement, active: Bool) -> Data {
        var windows = (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if let main = attribute(app, kAXMainWindowAttribute), CFGetTypeID(main) == AXUIElementGetTypeID() {
            let window = main as! AXUIElement
            windows.removeAll { CFEqual(window, $0) }
            windows.insert(window, at: 0)
        }
        for window in windows.prefix(4) {
            let raw = label(window)
            let name = Self.chatTitle(raw)
            let windowID = Self.chatID(path(window))
            title = name != raw || windowID != nil ? name : ""
            current = windowID
            visit(window, depth: 0, navigation: false)
            if title.isEmpty && foundChats { title = name }
            current = current ?? Self.matchingID(title, in: links)
            if current != nil || foundPage || !links.isEmpty || !title.isEmpty { break }
        }
        var result: [String: Any] = ["links": links, "active": active, "working": busy,
                                     "complete": foundPage && !incomplete && remaining > 0 &&
                                         ProcessInfo.processInfo.systemUptime < deadline]
        if let current {
            result["current"] = current
            result["name"] = title
        } else if !title.isEmpty {
            result["windowTitle"] = title
        } else if !foundPage && links.isEmpty {
            result["waitingForWindow"] = true
        }
        return (try? JSONSerialization.data(withJSONObject: result)) ?? Data()
    }
}
