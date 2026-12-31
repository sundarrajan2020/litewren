import SwiftUI

/// One family of springs, so everything in the app moves alike.
enum Motion {
    static let quick = Animation.spring(response: 0.24, dampingFraction: 0.86)
    static let glide = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let pop = Animation.spring(response: 0.42, dampingFraction: 0.74)
}

private struct MotionSpace: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    /// Lets rows and tiles hand shapes to each other as they move.
    var motionSpace: Namespace.ID? { get { self[MotionSpace.self] } set { self[MotionSpace.self] = newValue } }
}

private struct Matched: ViewModifier {
    @Environment(\.motionSpace) private var space
    let id: String
    func body(content: Content) -> some View {
        if let space { content.matchedGeometryEffect(id: id, in: space) } else { content }
    }
}

/// Focuses in from a slight blur, the way system panels do.
private struct Haze: ViewModifier {
    let amount: Double, scale: Double, y: Double
    func body(content: Content) -> some View {
        content.scaleEffect(1 - (1 - scale) * amount).blur(radius: 10 * amount).opacity(1 - amount).offset(y: y * amount)
    }
}

/// Fades and rises shortly after its neighbours.
private struct Arrive: ViewModifier {
    let order: Int
    @State private var shown = false
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 12).scaleEffect(shown ? 1 : 0.94)
            .onAppear { withAnimation(Motion.pop.delay(Double(order) * 0.025)) { shown = true } }
    }
}

extension AnyTransition {
    static func haze(scale: Double = 0.95, y: Double = 0) -> AnyTransition {
        .modifier(active: Haze(amount: 1, scale: scale, y: y), identity: Haze(amount: 0, scale: scale, y: y))
    }
}

extension View {
    func matched(_ id: String) -> some View { modifier(Matched(id: id)) }
    func arrive(_ order: Int) -> some View { modifier(Arrive(order: order)) }
}
