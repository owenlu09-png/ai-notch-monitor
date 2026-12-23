import SwiftUI

struct NotchVisibility: ViewModifier, Animatable {
    var animatableData: Double

    init(visible: Bool) {
        animatableData = visible ? 1 : 0
    }

    func body(content: Content) -> some View {
        let fadeRange = 0.005...0.025
        let opacity = (animatableData - fadeRange.lowerBound) / (fadeRange.upperBound - fadeRange.lowerBound)
        return content.opacity(min(1, max(0, opacity)))
    }
}
