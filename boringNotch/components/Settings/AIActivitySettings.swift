import SwiftUI

struct AIActivitySettings: View {
    private var connections = AIConnectionPreferences()
    private var display = AIDisplayPreferences()
    private let manageConnections: () -> Void
    @GestureState private var drag: ModelDrag?

    init(manageConnections: @escaping () -> Void) {
        self.manageConnections = manageConnections
    }

    private var models: [AIProvider] {
        display.order.visible(connections.selection.providers)
    }

    private var previewOrder: [AIProvider] {
        guard let drag, let target = drag.destination(in: models) else { return models }
        return display.order.moving(drag.model, to: target, among: models).visible(models)
    }

    var body: some View {
        Form {
            Section("Layout") {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(AIActivityLayout.allCases, id: \.self) { layout in
                        LayoutChoice(layout: layout, providers: previewOrder, selected: display.layout == layout) {
                            withAnimation(.easeInOut(duration: 0.16)) { display.layout = layout }
                        }
                    }
                }
                .padding(.vertical, 5)
            }

            Section {
                if !models.isEmpty {
                    VStack(spacing: ModelDrag.spacing) {
                        ForEach(models, id: \.self) { model in
                            modelRow(model)
                        }
                    }
                    .coordinateSpace(name: "aiModelOrder")
                    .padding(.vertical, 2)
                }
                HStack {
                    Button("Manage Connections…", action: manageConnections)
                    Spacer()
                    Button("Reset to Defaults") {
                        withAnimation(.snappy) {
                            display.layout = .usageGrid
                            display.order = AIProviderOrder()
                        }
                    }
                    .disabled(display.layout == .usageGrid && display.order == AIProviderOrder())
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Model order")
            } footer: {
                if models.count < 2 {
                    Text(models.isEmpty ? "Connect an app to show it in the notch." : "Connect another app to rearrange the order.")
                } else {
                    Text(display.layout == .usageGrid
                         ? "Drag the rows to change the order from top to bottom."
                         : "Drag the rows to change the order from left to right.")
                }
            }
        }
        .navigationTitle("AI Activity")
    }

    private func move(_ model: AIProvider, to target: AIProvider) {
        withAnimation(.snappy(duration: 0.22)) {
            display.order = display.order.moving(model, to: target, among: models)
        }
    }

    private func modelRow(_ model: AIProvider) -> some View {
        let position = models.firstIndex(of: model) ?? 0
        let preview = previewOrder.firstIndex(of: model) ?? position
        let lifted = drag?.model == model
        let offset = lifted ? drag?.translation ?? 0 : CGFloat(preview - position) * ModelDrag.stride
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 10) {
            if models.count > 1 {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            model.icon(size: 26)
            Text(model.rawValue).fontWeight(.medium)
            Spacer()
            if models.count > 1 {
                Text(positionLabel(preview))
                    .font(.callout).foregroundStyle(.secondary)
                Divider().frame(height: 15)
                HStack(spacing: 4) {
                    moveButton(model, index: position - 1, earlier: true)
                    moveButton(model, index: position + 1, earlier: false)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: ModelDrag.height)
        .background(.background, in: shape)
        .overlay(shape.strokeBorder(lifted ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)),
                                    lineWidth: lifted ? 2 : 1))
        .contentShape(shape)
        .shadow(color: .black.opacity(lifted ? 0.20 : 0), radius: 6, y: 3)
        .offset(y: offset)
        .zIndex(lifted ? 1 : 0)
        .animation(lifted ? nil : .snappy(duration: 0.18), value: offset)
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("aiModelOrder"))
                .updating($drag) { value, state, _ in
                    state = ModelDrag(model: model, translation: value.translation.height, models: models)
                }
                .onEnded { value in
                    let drop = ModelDrag(model: model, translation: value.translation.height, models: models)
                    if let target = drop.destination(in: models) { move(model, to: target) }
                },
            including: models.count > 1 ? .all : .subviews
        )
    }

    private func moveButton(_ model: AIProvider, index: Int, earlier: Bool) -> some View {
        let label = "Move \(model.rawValue) \(earlier ? "earlier" : "later")"
        return Button {
            if models.indices.contains(index) { move(model, to: models[index]) }
        } label: {
            Image(systemName: earlier ? "chevron.up" : "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!models.indices.contains(index))
        .accessibilityLabel(label).help(label)
    }

    private func positionLabel(_ index: Int) -> String {
        guard models.count == 2 else { return String(index + 1) }
        if display.layout == .usageGrid { return index == 0 ? "Top" : "Bottom" }
        return index == 0 ? "Left" : "Right"
    }
}

struct ModelDrag {
    static let height: CGFloat = 48
    static let spacing: CGFloat = 6
    static let stride = height + spacing
    let model: AIProvider
    let translation: CGFloat

    init(model: AIProvider, translation: CGFloat, models: [AIProvider]) {
        self.model = model
        let index = models.firstIndex(of: model) ?? 0
        self.translation = min(CGFloat(models.count - index - 1) * Self.stride,
                               max(-CGFloat(index) * Self.stride, translation))
    }

    func destination(in models: [AIProvider]) -> AIProvider? {
        guard let index = models.firstIndex(of: model) else { return nil }
        let destination = index + Int((translation / Self.stride).rounded())
        return models.indices.contains(destination) ? models[destination] : nil
    }
}

private struct LayoutChoice: View {
    let layout: AIActivityLayout
    let providers: [AIProvider]
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let caption = layout == .usageGrid ? "One shared chat list" : "Chats under each app"
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 9) {
                AILayoutThumbnail(layout: layout, providers: providers)
                    .padding(4)
                    .overlay(outline.strokeBorder(.tint, lineWidth: selected ? 2 : 0))
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Text(layout.title).fontWeight(.semibold)
                }
                .padding(.horizontal, 5)
                Text(caption).font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.top, -5)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(layout.title)
        .accessibilityHint(caption)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Schematic rows keep private conversation names and account numbers out of Settings.
struct AILayoutThumbnail: View {
    let layout: AIActivityLayout
    let providers: [AIProvider]

    private var slots: [AIProvider?] {
        providers.isEmpty ? [nil, nil] : providers.map { Optional($0) }
    }

    var body: some View {
        HStack(spacing: 9) {
            if layout == .usageGrid {
                VStack(spacing: 12) {
                    ForEach(slots.indices, id: \.self) { index in
                        usage(slots[index])
                    }
                }.frame(maxWidth: .infinity)
                divider
                VStack(alignment: .leading, spacing: 5) {
                    Text("Activity").font(.system(size: 9, weight: .semibold))
                    row(width: 0.68)
                    row(width: 0.45)
                    row(width: 0.57)
                }.frame(maxWidth: .infinity)
            } else {
                ForEach(slots.indices, id: \.self) { index in
                    if index != 0 { divider }
                    VStack(spacing: 5) {
                        usage(slots[index]).padding(.bottom, 3)
                        row(width: 0.60)
                        row(width: 0.42)
                    }.frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity).frame(height: 94)
        .foregroundStyle(.white)
        .background(.black, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.19)).frame(width: 1, height: 64)
    }

    private func usage(_ provider: AIProvider?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                if let provider {
                    provider.icon(size: 14)
                    Text(provider.rawValue).font(.system(size: 9.5, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.5)).frame(width: 14, height: 14)
                    Capsule().fill(.white.opacity(0.6)).frame(width: 35, height: 4)
                }
            }
            Capsule().fill(.white.opacity(0.2)).frame(height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(.white).frame(width: proxy.size.width * (provider == .claude ? 0.5 : 0.74))
                    }
                }
        }
    }

    private func row(width: CGFloat) -> some View {
        GeometryReader { proxy in
            HStack(spacing: 4) {
                Capsule().fill(.white.opacity(0.64)).frame(width: proxy.size.width * width, height: 3)
                Spacer(minLength: 1)
                Circle().fill(.white.opacity(0.76)).frame(width: 5, height: 5)
            }
            .padding(.horizontal, 5)
            .frame(height: 14)
            .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
        }.frame(height: 14)
    }
}
