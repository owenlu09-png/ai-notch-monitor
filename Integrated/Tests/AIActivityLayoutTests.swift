import SwiftUI

@main
struct AIActivityLayoutTests {
    @MainActor static func render(_ view: some View, _ name: String, width: CGFloat = 578, height: CGFloat = 134) throws {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height)
            .foregroundStyle(.white).padding(10).background(.black).preferredColorScheme(.dark))
        renderer.scale = 2
        guard let image = renderer.cgImage else { fatalError("Failed to render \(name)") }
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try png?.write(to: URL(fileURLWithPath: "build/integrated/\(name).png"))
    }

    @MainActor static func main() throws {
        let original = AIProviderOrder()
        let both: [AIProvider] = [.chatGPT, .claude]
        let down = ModelDrag(model: .chatGPT, translation: 55, models: both)
        let up = ModelDrag(model: .claude, translation: -500, models: both)
        precondition(down.destination(in: both) == .claude && up.destination(in: both) == .chatGPT)
        precondition(ModelDrag(model: .claude, translation: -3, models: both).destination(in: both) == .claude)
        precondition(up.destination(in: [.chatGPT]) == nil)
        let reversed = original.moving(.chatGPT, to: .claude, among: both)
        precondition(reversed.visible(both) == [.claude, .chatGPT])
        precondition(reversed.visible([.chatGPT]) == [.chatGPT] && reversed.visible([]).isEmpty)
        precondition(AIProviderOrder(rawValue: reversed.rawValue) == reversed)
        precondition(AIProviderOrder(rawValue: "Claude,unknown,Claude").visible(both) == [.claude, .chatGPT])
        precondition(reversed.moving(.claude, to: .chatGPT, among: both) == original)
        let sparse = original.moving(.grok, to: .chatGPT, among: [.grok, .gemini, .chatGPT])
        precondition(sparse.visible(AIProvider.allCases) == [.grok, .claude, .chatGPT, .gemini])
        typealias Selection = AIConnectionPreferences.Selection
        let data = Data([1])
        precondition(Selection(bookmarks: [:], live: false).providers.isEmpty)
        precondition(Selection(bookmarks: [.chatGPT: data], live: true).providers == both)
        precondition(Selection(bookmarks: [.desktop: data, .code: data], live: true).providers == [.claude])
        precondition(Selection(bookmarks: [.desktop: data], live: false).providers == [.claude])
        precondition(Selection(bookmarks: [.code: data], live: false).providers == [.claude])
        let prefs = AIDisplayPreferences()
        precondition(prefs.layout == .usageGrid && prefs.order == original)
        prefs.layout = .sideBySide
        prefs.order = reversed
        defer { prefs.layout = .usageGrid; prefs.order = original }
        let reloaded = AIDisplayPreferences()
        precondition(reloaded.layout == .sideBySide && reloaded.order == reversed)

        if CommandLine.arguments.contains("--render") {
            let icons = AIProvider.allCases.compactMap { provider -> NSImage? in
                let file = provider == .chatGPT ? "OpenAIMark@2x.png" : provider.iconName + ".jpg"
                let icon = NSImage(contentsOfFile: "boringNotch/Assets.xcassets/\(provider.iconName).imageset/\(file)")
                icon?.setName(provider.iconName)
                return icon
            }
            var sample = ActivitySnapshot(sources: [.codex, .desktop, .claudeDesktop])
            let limit = ActivitySnapshot.Limit(used_percent: 28, window_minutes: 10080,
                                               resets_at: Date.now.timeIntervalSince1970 + 9000)
            sample.usage[.chatGPT] = .init(tokens: 1284630, limits: [limit])
            sample.usage[.claude] = .init(tokens: 0, limits: [])
            sample.readStateAvailable = true
            sample.chats = [
                .init(id: "a", name: "Notch animation", working: true, turn: "a"),
                .init(id: "b", name: "Calendar sync", working: true, turn: "b", provider: .claude, source: .claudeDesktop),
                .init(id: "c", name: "Update app icon", working: false, turn: "c", source: .desktop),
                .init(id: "d", name: "File shelf fixes", working: false, turn: "d", provider: .claude, source: .claudeDesktop)
            ]
            for layout in AIActivityLayout.allCases {
                try render(ActivityDashboard(data: sample, layout: layout, order: reversed), layout.rawValue)
                try render(AILayoutThumbnail(layout: layout, providers: reversed.visible(both)),
                           "thumbnail-" + layout.rawValue, width: 196, height: 94)
            }
            sample.usage[.claude] = nil
            try render(ActivityDashboard(data: sample, layout: .sideBySide), "one-column")
            sample.usage[.claude] = .init(tokens: 0, limits: [])
            sample.usage[.gemini] = .init(tokens: 318202, limits: [limit])
            sample.usage[.grok] = .init(tokens: 542708, limits: [limit])
            try render(ActivityDashboard(data: sample, layout: .sideBySide), "four-columns")
            withExtendedLifetime(icons) {}
        }
        print("Passed drag targets, ordering, reconnection, saved preferences and connected provider checks.")
    }
}
