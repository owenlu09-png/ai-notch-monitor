import SwiftUI

extension ActivitySnapshot {
    static func example(now: Date = .now) -> Self {
        var example = ActivitySnapshot()
        func add(_ provider: AIProvider, _ remaining: Double, _ tokens: Int64, _ hours: Double, _ title: String, working: Bool = true) {
            let reset = now.addingTimeInterval(hours * 3600)
            let limit = Limit(used_percent: 100 - remaining, window_minutes: 10080, resets_at: reset.timeIntervalSince1970)
            example.usage[provider] = Usage(tokens: tokens, limits: [limit], now: now)
            example.chats.append(Chat(id: provider.rawValue, name: title, working: working, turn: "sample", provider: provider))
        }
        add(.chatGPT, 72, 1_284_630, 103, "Notch animation")
        add(.claude, 46, 862_410, 2, "Calendar sync")
        add(.gemini, 88, 318_202, 26, "Study guide")
        add(.grok, 31, 542_708, 5, "Workout playlist", working: false)
        return example
    }
}

@MainActor final class PreviewController: NSObject, NSApplicationDelegate, ObservableObject {
    @Published var expanded = false
    @Published var sample: ActivitySnapshot?
    private var panel: NSPanel!
    private var item: NSStatusItem!
    private var timer: Timer?
    private var lastHover = Date.distantPast
    private var top: CGFloat = 34
    private var width: CGFloat = 190
    var expandedSize: CGSize { CGSize(width: 640, height: top + 156) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AI Notch")
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit AI Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.ignoresMouseEvents = true
        position()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(self, selector: #selector(position), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
    }

    @objc private func position() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        top = max(26, screen.safeAreaInsets.top)
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            width = max(180, right.minX - left.maxX + 10)
        }
        let size = expandedSize
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2 - 12, y: screen.frame.maxY - size.height - 18,
                              width: size.width + 24, height: size.height + 18), display: true)
        panel.contentView = NSHostingView(rootView: PreviewSurface(controller: self, top: top, width: width))
    }

    private func track() {
        let frame = panel.frame
        let size = expanded ? expandedSize : CGSize(width: width, height: top)
        let area = NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height + 1)
        let inside = area.contains(NSEvent.mouseLocation)
        if inside { lastHover = Date() }
        let open = inside || Date().timeIntervalSince(lastHover) < 0.24
        guard open != expanded else { return }
        panel.ignoresMouseEvents = !open
        withAnimation(.spring(response: 0.34, dampingFraction: open ? 0.76 : 1)) { expanded = open }
    }
}

private struct PreviewSurface: View {
    @ObservedObject var controller: PreviewController
    let top: CGFloat
    let width: CGFloat

    var body: some View {
        let size = controller.expandedSize
        Color.black
            .frame(width: controller.expanded ? size.width : width, height: controller.expanded ? size.height : top)
            .overlay(alignment: .top) {
                if controller.expanded {
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            Label(controller.sample == nil ? "Usage left" : "Sample data", systemImage: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Button(controller.sample == nil ? "Show sample" : "Back to live") {
                                controller.sample = controller.sample == nil ? .example() : nil
                            }
                            .font(.system(size: 11, weight: .medium)).buttonStyle(.plain)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(.white.opacity(0.11), in: Capsule())
                            Button { NSApp.terminate(nil) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).help("Quit AI Notch")
                        }.padding(.horizontal, 24).frame(height: top)
                        AIActivityView(sample: controller.sample)
                            .id(controller.sample != nil)
                            .padding(.horizontal, 24)
                    }.frame(width: size.width).transition(.opacity)
                }
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: controller.expanded ? 28 : 12, bottomTrailingRadius: controller.expanded ? 28 : 12))
            .shadow(color: .black.opacity(controller.expanded ? 0.3 : 0), radius: 9, y: 4)
            .modifier(NotchVisibility(visible: controller.expanded))
            .frame(width: size.width + 24, height: size.height + 18, alignment: .top).preferredColorScheme(.dark)
    }
}

@main struct NotchPreview {
    @MainActor static func main() {
        let app = NSApplication.shared
        let controller = PreviewController()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
