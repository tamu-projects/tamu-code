import Foundation
import simd

/// The camera of the 3D viewer: where it looks from, as the user turns, moves and zooms the model.
///
/// It is plain arithmetic and knows no rendering engine, so the viewer can be moved to another engine without
/// the handling changing. The model is expected to be centered at the origin and about two units across.
///
/// The handling was settled by trying a prototype on a touch screen (see `docs/measurements.md`); moving with two
/// fingers on the screen was never seen to arrive there:
/// - turning is free: the orientation is a quaternion and every drag turns the camera about its own up and
///   right axes, so there is no pole at which it stops;
/// - moving shifts the point the camera looks at, so that the model follows the fingers;
/// - zooming changes the distance, within limits.
package struct OrbitCamera: Equatable, Sendable {
    /// The view a model is first shown from, and comes back to
    package static let homeOrientation = simd_quatf(angle: 0.6, axis: [0, 1, 0]) * simd_quatf(angle: -0.4, axis: [1, 0, 0])
    package static let homeDistance: Float = 6
    package static let distanceRange: ClosedRange<Float> = 1.5...40
    /// Radians turned per point dragged
    private static let turnPerPoint: Float = 0.008
    /// Units moved per point dragged, per unit of distance: the model keeps up with the fingers at any zoom
    private static let movePerPoint: Float = 0.0015

    package private(set) var orientation: simd_quatf
    /// The distance from the point looked at; kept inside `distanceRange`
    package var distance: Float {
        didSet {
            let clamped = min(max(distance, Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
            if clamped != distance { distance = clamped }
        }
    }
    /// The point the camera looks at
    package private(set) var target: SIMD3<Float>

    package init(orientation: simd_quatf = OrbitCamera.homeOrientation, distance: Float = OrbitCamera.homeDistance,
                 target: SIMD3<Float> = .zero) {
        self.orientation = orientation
        self.distance = min(max(distance, Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
        self.target = target
    }

    package var position: SIMD3<Float> { target + orientation.act([0, 0, distance]) }
    private var right: SIMD3<Float> { orientation.act([1, 0, 0]) }
    private var up: SIMD3<Float> { orientation.act([0, 1, 0]) }

    /// Turns the camera around the model by a drag of (dx, dy) points (y grows upward)
    package mutating func turn(dx: Float, dy: Float) {
        orientation = simd_normalize(orientation * simd_quatf(angle: -dx * Self.turnPerPoint, axis: [0, 1, 0])
                                                 * simd_quatf(angle: dy * Self.turnPerPoint, axis: [1, 0, 0]))
    }

    /// Moves the model with a drag of (dx, dy) points (y grows upward)
    package mutating func move(dx: Float, dy: Float) {
        target -= (right * dx + up * dy) * (distance * Self.movePerPoint)
    }

    /// Comes closer by a factor (2 halves the distance); a factor below 1 backs away
    package mutating func zoom(by factor: Float) {
        distance /= max(factor, 0.1)
    }

    /// Back to the view the model was first shown from
    package mutating func reset() {
        self = OrbitCamera()
    }
}
