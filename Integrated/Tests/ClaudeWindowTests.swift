import Foundation

@main
struct ClaudeWindowTests {
    static func main() {
        let id = UUID().uuidString.lowercased()
        for base in ["https://claude.ai", "claude://claude.ai", "claude.ai", "app://claude.ai", ""] {
            let route = ClaudeWindow.route("\(base)/chat/\(id)")
            precondition(ClaudeWindow.chatID(route) == id)
        }
        for base in ["https://other.invalid", "https://claude.ai.other.invalid", "file://claude.ai"] {
            precondition(ClaudeWindow.chatID(ClaudeWindow.route("\(base)/chat/\(id)")) == nil)
        }
        precondition(ClaudeWindow.chatID(ClaudeWindow.route("https://claude.ai/chat/bad")) == nil)
        precondition(ClaudeWindow.chatTitle("Greeting — Claude") == "Greeting")
        precondition(ClaudeWindow.chatTitle("Greeting - Claude") == "Greeting")
        precondition(ClaudeWindow.chatTitle("Settings — Claude").isEmpty)
        let first = ["id": id, "name": "Greeting"]
        let other = ["id": UUID().uuidString.lowercased(), "name": "Greeting"]
        precondition(ClaudeWindow.matchingID("Greeting", in: [first]) == id)
        precondition(ClaudeWindow.matchingID("Greeting", in: [first, other]) == nil)
        print("Passed Claude route, window title, sidebar matching and duplicate title checks.")
    }
}
