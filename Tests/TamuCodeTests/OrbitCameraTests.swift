import Foundation
import Testing
import simd
import TamuCore

@Suite struct OrbitCameraTests {
    private let facing = simd_quatf(angle: 0, axis: [0, 1, 0]) // looking down -z, x to the right, y up

    private func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 0.001) -> Bool {
        simd_distance(a, b) < tolerance
    }

    @Test func itStartsAtTheHomeViewLookingAtTheModel() {
        let camera = OrbitCamera()
        #expect(camera.distance == OrbitCamera.homeDistance)
        #expect(camera.target == .zero)
        #expect(abs(simd_length(camera.position) - OrbitCamera.homeDistance) < 0.001)
    }

    @Test func turningKeepsTheDistanceAndThePointLookedAt() {
        var camera = OrbitCamera(orientation: facing)
        camera.turn(dx: 120, dy: -45)
        #expect(camera.target == .zero)
        #expect(abs(simd_length(camera.position) - OrbitCamera.homeDistance) < 0.001)
        #expect(!near(camera.position, [0, 0, OrbitCamera.homeDistance]))
    }

    /// The model turns with the drag, which means the camera goes round it the other way: a drag to the right
    /// takes the camera to the left of the model
    @Test func aDragTurnsTheCameraAgainstIt() {
        var camera = OrbitCamera(orientation: facing)
        camera.turn(dx: 50, dy: 0)
        #expect(camera.position.x < 0)
        #expect(abs(camera.position.y) < 0.001)
        camera = OrbitCamera(orientation: facing)
        camera.turn(dx: 0, dy: 50)
        #expect(camera.position.y < 0)
        #expect(abs(camera.position.x) < 0.001)
    }

    /// With a pole, dragging up would stop when the camera is straight above the model. It must go on, over
    /// the top and down the far side.
    @Test func turningDoesNotStopAtThePoles() {
        var camera = OrbitCamera(orientation: facing)
        var highest: Float = 0, lowest: Float = 0
        for _ in 0..<157 {
            camera.turn(dx: 0, dy: -5) // 0.04 rad a step: 157 steps are one full turn
            highest = max(highest, camera.position.y)
            lowest = min(lowest, camera.position.y)
        }
        #expect(highest > OrbitCamera.homeDistance * 0.99) // passed straight above
        #expect(lowest < -OrbitCamera.homeDistance * 0.99) // and straight below
        // Back where it started, having gone all the way round
        #expect(near(camera.position, [0, 0, OrbitCamera.homeDistance], 0.1))
    }

    @Test func movingShiftsThePointLookedAtAgainstTheDrag() {
        var camera = OrbitCamera(orientation: facing)
        camera.move(dx: 100, dy: 0)
        // The model follows the fingers to the right, so the camera looks at a point to the left
        #expect(camera.target.x < 0)
        #expect(camera.target.y == 0 && camera.target.z == 0)
        let moved = camera.target.x
        camera.move(dx: 0, dy: 100)
        #expect(camera.target.y < 0)
        #expect(camera.target.x == moved)
        // The camera moves with the point, at the same distance
        #expect(abs(simd_distance(camera.position, camera.target) - OrbitCamera.homeDistance) < 0.001)
    }

    @Test func aDragMovesTheModelFurtherWhenTheCameraIsFurtherAway() {
        var close = OrbitCamera(orientation: facing, distance: 3)
        var far = OrbitCamera(orientation: facing, distance: 12)
        close.move(dx: 100, dy: 0)
        far.move(dx: 100, dy: 0)
        #expect(abs(far.target.x / close.target.x - 4) < 0.001)
    }

    @Test func zoomingChangesTheDistanceWithinLimits() {
        var camera = OrbitCamera()
        camera.zoom(by: 2)
        #expect(camera.distance == OrbitCamera.homeDistance / 2)
        camera.zoom(by: 0.5)
        #expect(camera.distance == OrbitCamera.homeDistance)
        for _ in 0..<20 { camera.zoom(by: 2) }
        #expect(camera.distance == OrbitCamera.distanceRange.lowerBound)
        for _ in 0..<20 { camera.zoom(by: 0.5) }
        #expect(camera.distance == OrbitCamera.distanceRange.upperBound)
        camera.zoom(by: 0) // a pinch reported as "all the way closed" must not divide by zero
        #expect(camera.distance == OrbitCamera.distanceRange.upperBound)
        camera.distance = -3
        #expect(camera.distance == OrbitCamera.distanceRange.lowerBound)
    }

    @Test func resetComesBackToTheHomeView() {
        var camera = OrbitCamera()
        camera.turn(dx: 300, dy: 120)
        camera.move(dx: 40, dy: -70)
        camera.zoom(by: 3)
        camera.reset()
        #expect(camera == OrbitCamera())
    }
}
