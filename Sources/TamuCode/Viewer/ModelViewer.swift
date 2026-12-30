import AppKit
import ModelIO
import SceneKit
import SceneKit.ModelIO
import TamuCore

/// A 3D model read from a file and made ready to be shown: centered at the origin and two units across, which
/// is what `OrbitCamera` expects.
///
/// It is made off the main thread and handed over once; nothing touches it from two threads.
struct LoadedModel: @unchecked Sendable {
    let scene: SCNScene
    /// The nodes that have something to draw
    let geometryCount: Int
}

/// Reads a 3D file into a scene. This is the work that runs off the main thread: a large OBJ file takes
/// seconds to parse (measured: about 1 s per 35 MB), and a model that is the active tab is loaded at launch.
enum ModelLoader {
    /// Larger files are not opened. Reading a model takes several times its size in memory (measured: a
    /// 48 MB STL file peaked at about 640 MB with one frame drawn).
    nonisolated static let maxFileSize = 64 * 1024 * 1024
    /// What the model is scaled to, across its longest side
    nonisolated static let normalizedExtent: Float = 2

    enum Failure: Error, Equatable, Sendable {
        case tooLarge
        /// Not there, not a model, or a model with nothing in it to draw
        case unreadable
    }

    nonisolated static func load(_ file: URL) -> Result<LoadedModel, Failure> {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int else { return .failure(.unreadable) }
        guard size <= maxFileSize else { return .failure(.tooLarge) }
        guard let scene = readScene(file) else { return .failure(.unreadable) }

        var geometryCount = 0
        scene.rootNode.enumerateHierarchy { node, _ in
            // An Alembic file written by Model I/O comes in with an all-zero transform on its mesh, which
            // collapses it to a point: nothing is drawn and the bounding box is empty
            if isAllZero(node.simdTransform) { node.simdTransform = matrix_identity_float4x4 }
            if node.geometry != nil { geometryCount += 1 }
        }
        guard geometryCount > 0 else { return .failure(.unreadable) }

        let (low, high) = scene.rootNode.boundingBox
        let extent = Float(max(high.x - low.x, high.y - low.y, high.z - low.z))
        if extent > 0, extent.isFinite {
            let holder = SCNNode()
            for child in scene.rootNode.childNodes { holder.addChildNode(child) }
            let scale = normalizedExtent / extent
            let center = (simd_float3(low) + simd_float3(high)) / 2
            holder.simdScale = simd_float3(repeating: scale)
            holder.simdPosition = -center * scale
            scene.rootNode.addChildNode(holder)
        }
        return .success(LoadedModel(scene: scene, geometryCount: geometryCount))
    }

    /// A transform that is no transform at all. Only this is repaired: a very small scale, or one that
    /// flattens a node along an axis, is what the file's author asked for.
    nonisolated static func isAllZero(_ transform: simd_float4x4) -> Bool {
        transform == simd_float4x4()
    }

    /// SceneKit reads every format of the first version itself; Model I/O is the second try
    private nonisolated static func readScene(_ file: URL) -> SCNScene? {
        if let scene = try? SCNScene(url: file, options: nil) { return scene }
        let asset = MDLAsset(url: file)
        guard asset.count > 0 else { return nil }
        asset.loadTextures()
        return SCNScene(mdlAsset: asset)
    }
}

/// Shows a 3D model with SceneKit. This type and `ModelLoader` are all that know the rendering engine: the
/// camera's arithmetic is `OrbitCamera`, and the rest of the app sees a `Viewer`.
///
/// The model is handled by touch screen, trackpad and mouse as below. The assignment was taken from a prototype
/// (see `docs/measurements.md`), where some of it was never confirmed, the move with two fingers on the screen
/// among them; none of it has been tried by hand in this viewer yet:
/// - turn: a drag with one finger on the screen, or with the mouse or the trackpad;
/// - move: a drag with two fingers on the screen, or a two-finger scroll on the trackpad;
/// - zoom: a pinch, or the mouse wheel;
/// - back to the first view: a double tap or a double click.
///
/// SceneKit's own camera control is off, so that nothing moves the camera twice. The view draws only when
/// something changed.
///
/// Textures and materials next to the model are read by SceneKit itself. A model that names files elsewhere,
/// or on the web, was tried: nothing was fetched from the network (see `docs/hardening-scope.md`).
@MainActor
final class ModelViewer: NSObject, Viewer, NSGestureRecognizerDelegate {
    enum State: Equatable {
        case loading
        case shown(geometries: Int)
        case failed(ModelLoader.Failure)
    }

    typealias Load = @MainActor (URL) async -> Result<LoadedModel, ModelLoader.Failure>
    /// Reads the file off the main thread
    static let liveLoad: Load = { file in
        await Task.detached(priority: .userInitiated) { ModelLoader.load(file) }.value
    }

    private(set) var state = State.loading
    private(set) var camera = OrbitCamera() { didSet { applyCamera() } }

    private let box = NSView()
    private let sceneView = ModelSceneView()
    private let cameraNode = SCNNode()
    private let language: AppLanguage
    private var loading: Task<Void, Never>?
    private var twoFingerDrag: NSGestureRecognizer?
    private var distanceAtPinchStart = OrbitCamera.homeDistance

    var view: NSView { box }
    /// The scene and the node it is looked at from (for tests, which draw it off screen)
    var scene: SCNScene? { sceneView.scene }
    var pointOfView: SCNNode { cameraNode }

    init(file: URL, language: AppLanguage, load: @escaping Load = ModelViewer.liveLoad) {
        self.language = language
        super.init()
        let lens = SCNCamera()
        // The camera comes closer than the default near plane, and into the model's bounds
        lens.automaticallyAdjustsZRange = true
        cameraNode.camera = lens

        sceneView.frame = box.bounds
        sceneView.autoresizingMask = [.width, .height]
        sceneView.backgroundColor = NSColor(white: 0.18, alpha: 1)
        sceneView.autoenablesDefaultLighting = true
        sceneView.allowsCameraControl = false
        sceneView.allowedTouchTypes = [.direct, .indirect]
        sceneView.onScroll = { [weak self] dx, dy, precise in self?.scrolled(deltaX: dx, deltaY: dy, precise: precise) }
        box.addSubview(sceneView)
        addGestures()

        loading = Task { [weak self] in
            let result = await load(file)
            guard let self, !Task.isCancelled else { return }
            self.finish(result)
        }
    }

    func close() {
        loading?.cancel()
        loading = nil
        sceneView.scene = nil
    }

    private func finish(_ result: Result<LoadedModel, ModelLoader.Failure>) {
        switch result {
        case .success(let model):
            model.scene.rootNode.addChildNode(cameraNode)
            sceneView.scene = model.scene
            sceneView.pointOfView = cameraNode
            applyCamera()
            state = .shown(geometries: model.geometryCount)
        case .failure(let failure):
            state = .failed(failure)
            let message = MessageViewer(L10n.string(failure == .tooLarge ? .fileTooLarge : .unreadableFile, language))
            sceneView.removeFromSuperview()
            message.view.frame = box.bounds
            message.view.autoresizingMask = [.width, .height]
            box.addSubview(message.view)
        }
    }

    private func applyCamera() {
        cameraNode.simdOrientation = camera.orientation
        cameraNode.simdPosition = camera.position
    }

    // MARK: - Handling

    private func addGestures() {
        let turn = NSPanGestureRecognizer(target: self, action: #selector(turned(_:)))
        turn.minimumNumberOfTouches = 1
        turn.maximumNumberOfTouches = 1
        let move = NSPanGestureRecognizer(target: self, action: #selector(moved(_:)))
        move.minimumNumberOfTouches = 2
        move.maximumNumberOfTouches = 2
        move.delegate = self
        twoFingerDrag = move
        let pinch = NSMagnificationGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let reset = NSClickGestureRecognizer(target: self, action: #selector(resetView(_:)))
        reset.numberOfClicksRequired = 2
        for recognizer in [turn, move, pinch, reset] as [NSGestureRecognizer] {
            // Only direct touches can be asked for; asking for indirect ones raises an exception
            recognizer.allowedTouchTypes = [.direct]
            sceneView.addGestureRecognizer(recognizer)
        }
    }

    /// The two-finger drag is for the touch screen only. The number of touches does not tell a mouse or
    /// trackpad drag apart: without this it took those drags too, and they moved the model instead of
    /// turning it.
    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        let isTouch = event.type == .directTouch
        return gestureRecognizer === twoFingerDrag ? isTouch : true
    }

    @objc private func turned(_ recognizer: NSPanGestureRecognizer) {
        let drag = recognizer.translation(in: sceneView)
        recognizer.setTranslation(.zero, in: sceneView)
        turn(dx: drag.x, dy: drag.y)
    }

    @objc private func moved(_ recognizer: NSPanGestureRecognizer) {
        let drag = recognizer.translation(in: sceneView)
        recognizer.setTranslation(.zero, in: sceneView)
        move(dx: drag.x, dy: drag.y)
    }

    @objc private func pinched(_ recognizer: NSMagnificationGestureRecognizer) {
        if recognizer.state == .began { distanceAtPinchStart = camera.distance }
        pinch(magnification: recognizer.magnification)
    }

    @objc private func resetView(_ recognizer: NSClickGestureRecognizer) { resetCamera() }

    /// A drag of (dx, dy) points, y growing upward, turns the model
    func turn(dx: CGFloat, dy: CGFloat) { camera.turn(dx: Float(dx), dy: Float(dy)) }

    /// A drag of (dx, dy) points, y growing upward, moves the model with it
    func move(dx: CGFloat, dy: CGFloat) { camera.move(dx: Float(dx), dy: Float(dy)) }

    /// A pinch, as the magnification since it began (0: fingers where they started)
    func pinch(magnification: CGFloat) {
        var pinched = camera
        pinched.distance = distanceAtPinchStart
        pinched.zoom(by: 1 + Float(magnification))
        camera = pinched
    }

    func resetCamera() { camera.reset() }

    /// A scroll: on the trackpad (precise deltas, two fingers) it moves the model, on a mouse wheel it zooms
    func scrolled(deltaX: CGFloat, deltaY: CGFloat, precise: Bool) {
        if precise {
            camera.move(dx: Float(deltaX), dy: Float(-deltaY))
        } else {
            camera.distance *= 1 - Float(deltaY) * 0.05
        }
    }
}

/// The SceneKit view, with its scroll events handed to the viewer
private final class ModelSceneView: SCNView {
    var onScroll: ((_ deltaX: CGFloat, _ deltaY: CGFloat, _ precise: Bool) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        if let onScroll {
            onScroll(event.scrollingDeltaX, event.scrollingDeltaY, event.hasPreciseScrollingDeltas)
        } else {
            super.scrollWheel(with: event)
        }
    }
}
