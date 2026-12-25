import Foundation
import UIKit
import ARKit
import RealityKit
import Combine
import simd

enum HitmarkerKind {
    case none
    case hit
    case ricochet
}

/// Owns the AR session, LiDAR mesh visualization, floor tracking, bow ballistics, and mode controllers.
final class ARAirsoftEngine: NSObject, ObservableObject, ARSessionDelegate {

    // HUD state
    @Published private(set) var playerScore = 0
    @Published private(set) var botScore = 0
    @Published private(set) var statusText = "Scan your room"
    @Published private(set) var trackingText = "Initializing"
    @Published private(set) var meshMode: MeshDisplayMode = .wireframe
    @Published private(set) var playerWeapon: WeaponKind = .bow
    @Published private(set) var ammo: Int = WeaponKind.bow.magazineSize
    @Published private(set) var isReloading = false
    @Published private(set) var reloadProgress: Float = 0
    @Published private(set) var playerHits = 0
    @Published private(set) var botHits = 0
    @Published private(set) var hitmarker: HitmarkerKind = .none
    @Published private(set) var callout: String = ""
    @Published private(set) var playerDamagePulse = 0
    @Published private(set) var botPlaced = false
    @Published private(set) var floorCount = 0
    @Published private(set) var meshAnchorCount = 0
    @Published private(set) var lidarAvailable = true
    @Published private(set) var roundOver = false
    @Published private(set) var playMode: PlayMode = .soldier
    @Published private(set) var wave = 1
    @Published private(set) var kills = 0
    @Published private(set) var duckStreak = 0
    @Published private(set) var bowDrawProgress: Float = 0
    @Published private(set) var hudPaused = false
    @Published private(set) var phase: AppPhase = .mainMenu
    @Published private(set) var selectedMode: PlayMode = .soldier
    @Published private(set) var savedMapAvailable = false
    @Published private(set) var mapStatusText = "No saved map"
    @Published private(set) var mappingText = "Mapping"
    @Published private(set) var relocalizing = false
    @Published private(set) var mapReady = false
    @Published private(set) var mirageActive = false
    @Published var moveStick = SIMD2<Float>(repeating: 0)
    @Published var lookStick = SIMD2<Float>(repeating: 0)

    let settings = GameSettings()
    let arView: ARView
    let sound = SoundSynth()
    private(set) var ballistics: BallisticsSystem!
    let bot = TacticalBotController()
    let mirage = MirageCharacterController()
    let ducks = DuckHuntController()

    private var updateSub: Cancellable?
    private var settingsSubs: [AnyCancellable] = []
    private(set) var cameraTransform: simd_float4x4 = matrix_identity_float4x4

    // Floors / surfaces
    private var planePoints: [UUID: [SIMD3<Float>]] = [:]
    private var meshFloorPoints: [UUID: [SIMD3<Float>]] = [:]
    private var meshVisuals: [UUID: ModelEntity] = [:]
    private var meshAnchorRefs: [UUID: ARMeshAnchor] = [:]
    private let meshVisualRoot = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let botAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let mirageAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let duckAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let markerAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private var mirageMarker: ModelEntity?

    // Player weapon state
    private var triggerDown = false
    private var fireCooldown: Float = 0
    private var reloadTimer: Float = 0

    // Match state
    private var hitsToEliminate: Int { settings.rules.hitsToEliminate }
    private var roundResetTimer: Float = 0
    private var hitmarkerTimer: Float = 0
    private var calloutTimer: Float = 0
    private var regenTimer: Float = 0
    private var timeSincePlayerHit: Float = 99
    private var autoPlaceTimer: Float = 0
    private var hudSyncTimer: Float = 0
    private var elapsed: Float = 0
    private var bowDrawing = false
    private var bowHalfTick = false
    private var bowFullTick = false
    private var loadedWorldMap: ARWorldMap?
    private var sessionStarted = false
    private var pendingPlayAfterLoad = false

    private let worldMapFileName = "saved_world_map.arworldmap"

    var cameraPosition: SIMD3<Float> { GameMath.position(of: cameraTransform) }

    override init() {
        arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        super.init()
        arView.session.delegate = self
        arView.session.delegateQueue = .main
        arView.renderOptions.insert(.disableMotionBlur)
        arView.scene.addAnchor(meshVisualRoot)
        arView.scene.addAnchor(botAnchor)
        botAnchor.addChild(bot.root)
        arView.scene.addAnchor(mirageAnchor)
        mirageAnchor.addChild(mirage.root)
        arView.scene.addAnchor(duckAnchor)
        duckAnchor.addChild(ducks.root)
        arView.scene.addAnchor(markerAnchor)

        ballistics = BallisticsSystem(arView: arView)
        ballistics.isBotEntity = { [weak self] e in self?.bot.contains(e) ?? false }
        ballistics.isTargetEntity = { [weak self] e in self?.ducks.contains(e) ?? false }
        ballistics.targetSphereHit = { [weak self] a, b in
            guard let self = self, self.playMode == .duckHunt else { return nil }
            return self.ducks.sphereHit(from: a, to: b)
        }
        ballistics.onBotHit = { [weak self] bounces, headshot in self?.handleBotHit(bounces: bounces, headshot: headshot) }
        ballistics.onTargetHit = { [weak self] entity, bounces, damage in self?.handleDuckHit(entity: entity, bounces: bounces, damage: damage) }
        ballistics.onPlayerHit = { [weak self] in self?.handlePlayerHit() }
        ballistics.onRicochet = { [weak self] p in self?.handleRicochetSound(at: p) }
        ballistics.onPaintSplat = { [weak self] p in self?.handlePaintSplatSound(at: p) }
        ballistics.onArrowThud = { [weak self] p in self?.handleArrowThud(at: p) }
        ballistics.botHeadSphere = { [weak self] in
            guard let self = self, self.botPlaced, !self.bot.isEliminated else { return nil }
            return (self.bot.headWorldCenter, self.bot.headHitRadius)
        }
        ballistics.botTorsoSphere = { [weak self] in
            guard let self = self, self.botPlaced, !self.bot.isEliminated else { return nil }
            return (self.bot.torsoWorldCenter, self.bot.torsoHitRadius)
        }
        ballistics.playerHitOrigin = { [weak self] in
            guard let self = self else { return SIMD3<Float>(repeating: 0) }
            if self.playMode == .mirage && self.mirage.isActive {
                return self.mirage.position + SIMD3<Float>(0, 0.10, 0)
            }
            return self.cameraPosition
        }

        bot.lineOfSight = { [weak self] a, b in self?.ballistics.hasLineOfSight(from: a, to: b) ?? false }
        bot.muzzleLineOfSight = { [weak self] muzzle, player in
            self?.muzzleHasClearShot(from: muzzle, to: player) ?? false
        }
        bot.surfaceBelow = { [weak self] p in self?.ballistics.surfaceBelow(p) }
        bot.candidatePoints = { [weak self] in self?.floorCandidates() ?? [] }
        bot.fireBB = { [weak self] origin, dir, weapon in self?.botFired(origin: origin, dir: dir, weapon: weapon) }
        bot.onReloadSound = { [weak self] in self?.sound.play(.reload, volume: 0.5) }
        bot.onRespawn = { [weak self] in self?.respawnBot() }
        bot.setHeight(GameSettings.defaultToyHeight)

        mirage.surfaceBelow = { [weak self] p in self?.ballistics.surfaceBelow(p, up: 0.12, depth: 1.6) }
        mirage.lineOfSight = { [weak self] a, b in self?.ballistics.hasLineOfSight(from: a, to: b) ?? true }

        ducks.candidatePoints = { [weak self] in self?.floorCandidates() ?? [] }
        ducks.surfaceBelow = { [weak self] p in self?.ballistics.surfaceBelow(p, up: 0.4, depth: 3.0) }
        ducks.lineOfSight = { [weak self] a, b in self?.ballistics.hasLineOfSight(from: a, to: b) ?? true }
        ducks.onPop = { [weak self] p, color in
            self?.ballistics.paintBurst(at: p, color: color)
            self?.sound.play(.duckHit)
            self?.kills = self?.ducks.score ?? 0
            self?.duckStreak = self?.ducks.streak ?? 0
            self?.playerScore = self?.ducks.score ?? 0
        }
        ducks.onWaveStart = { [weak self] w, _ in
            self?.wave = w
            self?.statusText = "Wave \(w)"
            self?.showCallout("WAVE \(w)")
            self?.sound.play(.quack, volume: 0.55)
        }

        updateSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(dt: Float(event.deltaTime))
        }

        settings.$botHeight.sink { [weak self] h in self?.bot.setHeight(h) }.store(in: &settingsSubs)
        settings.$botWeapon.sink { [weak self] w in
            guard let self = self, self.bot.combatRole != .sniper else { return }
            self.bot.setWeapon(w)
        }.store(in: &settingsSubs)
        settings.$difficulty.sink { [weak self] d in self?.bot.difficulty = d }.store(in: &settingsSubs)
        settings.$playstyle.sink { [weak self] p in self?.bot.playstyle = p }.store(in: &settingsSubs)
        settings.$maxBounces.sink { [weak self] b in self?.ballistics.maxBounces = max(0, min(4, b)) }.store(in: &settingsSubs)
        settings.$playMode.sink { [weak self] m in self?.applyPlayMode(m) }.store(in: &settingsSubs)
        settings.$soundOn.sink { [weak self] s in self?.sound.enabled = s }.store(in: &settingsSubs)
        settings.$hapticsOn.sink { [weak self] h in self?.sound.hapticsEnabled = h }.store(in: &settingsSubs)
        settings.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &settingsSubs)
        settings.$rules.sink { [weak self] _ in
            guard let self = self else { return }
            self.playerHits = 0
            self.botHits = 0
        }.store(in: &settingsSubs)

        refreshSavedMapFlag()
        playerWeapon = .bow
        ammo = WeaponKind.bow.magazineSize
    }

    // MARK: - Session

    func start() {
        refreshSavedMapFlag()
        runSession(reset: true, worldMap: nil)
        sessionStarted = true
        sound.start()
        phase = .mainMenu
        statusText = lidarAvailable ? "Scan a room or hallway" : "No LiDAR — using detected planes"
    }

    func pause() {
        arView.session.pause()
        triggerDown = false
        bowDrawing = false
        bowDrawProgress = 0
        moveStick = .zero
        lookStick = .zero
    }

    private func makeConfiguration(worldMap: ARWorldMap?) -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravity
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        if let worldMap {
            config.initialWorldMap = worldMap
        }

        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
            lidarAvailable = true
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            lidarAvailable = true
        } else {
            lidarAvailable = false
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            config.frameSemantics.insert(.personSegmentationWithDepth)
        }
        return config
    }

    private func runSession(reset: Bool, worldMap: ARWorldMap?) {
        let config = makeConfiguration(worldMap: worldMap)
        let options: ARSession.RunOptions = reset ? [.resetTracking, .removeExistingAnchors] : []
        arView.session.run(config, options: options)

        var opts: ARView.Environment.SceneUnderstanding.Options = []
        opts.insert(.occlusion)
        opts.insert(.physics)
        opts.insert(.collision)
        opts.insert(.receivesLighting)
        arView.environment.sceneUnderstanding.options = opts
        applyMeshMode()
        relocalizing = worldMap != nil
        if worldMap != nil {
            trackingText = "Relocalizing"
            mapStatusText = "Loaded map — look around to relocalize"
        }
    }

    // MARK: - Flow

    func openMainMenu() {
        phase = .mainMenu
        stopGameplay()
        hudPaused = false
        triggerDown = false
        bowDrawing = false
        bowDrawProgress = 0
        moveStick = .zero
        lookStick = .zero
        sound.tap()
    }

    func openScanRoom(for mode: PlayMode? = nil) {
        if let mode {
            selectedMode = mode
            settings.playMode = mode
        }
        phase = .scanRoom
        stopGameplay()
        statusText = "Walk the room or hallway to map it"
        sound.tap()
    }

    func chooseMode(_ mode: PlayMode) {
        selectedMode = mode
        settings.playMode = mode
        sound.tap()
        if mapReady {
            startPlaying()
        } else {
            openScanRoom(for: mode)
        }
    }

    func startPlaying() {
        guard mapReady || meshAnchorCount > 0 || floorCount > 0 else {
            showCallout("SCAN OR LOAD A MAP FIRST")
            phase = .scanRoom
            return
        }
        phase = .playing
        playMode = selectedMode
        settings.playMode = selectedMode
        resetMatch()
        deployMode()
        sound.tap()
    }

    func saveWorldMap() {
        arView.session.getCurrentWorldMap { [weak self] worldMap, error in
            guard let self = self else { return }
            guard let worldMap else {
                self.mapStatusText = error?.localizedDescription ?? "Map not ready to save"
                self.showCallout("KEEP SCANNING")
                return
            }
            do {
                let data = try NSKeyedArchiver.archivedData(withRootObject: worldMap, requiringSecureCoding: true)
                try data.write(to: self.worldMapURL(), options: [.atomic])
                self.savedMapAvailable = true
                self.mapStatusText = "Saved map ready"
                self.showCallout("MAP SAVED")
                self.sound.tap()
            } catch {
                self.mapStatusText = "Save failed"
                self.showCallout("SAVE FAILED")
            }
        }
    }

    func loadWorldMap() {
        let url = worldMapURL()
        guard FileManager.default.fileExists(atPath: url.path) else {
            savedMapAvailable = false
            mapStatusText = "No saved map"
            showCallout("NO SAVED MAP")
            return
        }
        do {
            let data = try Data(contentsOf: url)
            guard let map = try NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
                mapStatusText = "Could not read saved map"
                return
            }
            loadedWorldMap = map
            planePoints.removeAll()
            meshFloorPoints.removeAll()
            meshAnchorRefs.removeAll()
            for (_, v) in meshVisuals { v.removeFromParent() }
            meshVisuals.removeAll()
            meshAnchorCount = 0
            floorCount = 0
            runSession(reset: false, worldMap: map)
            pendingPlayAfterLoad = false
            mapReady = false
            showCallout("MAP LOADED")
            sound.tap()
        } catch {
            mapStatusText = "Load failed"
            showCallout("LOAD FAILED")
        }
    }

    private func worldMapURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return docs.appendingPathComponent(worldMapFileName)
    }

    private func refreshSavedMapFlag() {
        savedMapAvailable = FileManager.default.fileExists(atPath: worldMapURL().path)
        if savedMapAvailable {
            if mapStatusText == "No saved map" { mapStatusText = "Saved map available" }
        } else {
            mapStatusText = "No saved map"
        }
    }

    private func refreshMapReady() {
        let scanned = meshAnchorCount >= ScanRange.readyMeshAnchors || (floorCount >= 2 && meshAnchorCount >= 2)
        let loadedOK = loadedWorldMap != nil && !relocalizing && trackingText == "Tracking"
        let ready = scanned || loadedOK
        if mapReady != ready { mapReady = ready }
        if savedMapAvailable && mapStatusText != "Saved map ready" && mapStatusText != "Loaded map — look around to relocalize" && !relocalizing {
            mapStatusText = "Saved map available"
        }
    }

    // MARK: - Mesh display

    func cycleMeshMode() {
        meshMode = meshMode.next
        applyMeshMode()
        sound.tap()
    }

    func setMeshVisible(_ visible: Bool) {
        meshMode = visible ? .wireframe : .off
        applyMeshMode()
    }

    func setHUDPaused(_ paused: Bool) {
        hudPaused = paused
        if paused {
            triggerDown = false
            bowDrawing = false
            bowDrawProgress = 0
            moveStick = .zero
            lookStick = .zero
        }
    }

    private func applyMeshMode() {
        switch meshMode {
        case .wireframe:
            arView.debugOptions.insert(.showSceneUnderstanding)
        case .subtle, .off:
            arView.debugOptions.remove(.showSceneUnderstanding)
        }
        let showSubtle = meshMode == .subtle
        for (_, e) in meshVisuals { e.isEnabled = showSubtle }
        if showSubtle {
            for (id, anchor) in meshAnchorRefs where meshVisuals[id] == nil {
                rebuildMeshVisual(anchor)
            }
        }
    }

    // MARK: - ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        cameraTransform = frame.camera.transform
        switch frame.worldMappingStatus {
        case .notAvailable: mappingText = "Not mapped"
        case .limited: mappingText = "Limited map"
        case .extending: mappingText = "Extending map"
        case .mapped: mappingText = "Mapped"
        @unknown default: mappingText = "Mapping"
        }

        let text: String
        switch frame.camera.trackingState {
        case .normal:
            text = "Tracking"
            if relocalizing {
                relocalizing = false
                mapStatusText = savedMapAvailable ? "Saved map available" : "Map ready"
            }
        case .notAvailable: text = "Not tracking"
        case .limited(let reason):
            switch reason {
            case .initializing: text = "Initializing"
            case .excessiveMotion: text = "Move slower"
            case .insufficientFeatures: text = "Low features"
            case .relocalizing:
                text = "Relocalizing"
                relocalizing = true
            @unknown default: text = "Limited"
            }
        }
        if trackingText != text { trackingText = text }
        refreshMapReady()
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { handleAnchors(anchors) }
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) { handleAnchors(anchors) }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        for a in anchors {
            planePoints.removeValue(forKey: a.identifier)
            meshFloorPoints.removeValue(forKey: a.identifier)
            meshAnchorRefs.removeValue(forKey: a.identifier)
            if let v = meshVisuals.removeValue(forKey: a.identifier) { v.removeFromParent() }
        }
        floorCount = planePoints.count
        meshAnchorCount = meshAnchorRefs.count
        refreshMapReady()
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        trackingText = "AR error"
    }

    private func handleAnchors(_ anchors: [ARAnchor]) {
        for a in anchors {
            if let plane = a as? ARPlaneAnchor {
                if plane.alignment == .horizontal {
                    planePoints[plane.identifier] = samplePlane(plane)
                }
            } else if let mesh = a as? ARMeshAnchor {
                meshAnchorRefs[mesh.identifier] = mesh
                meshFloorPoints[mesh.identifier] = sampleMeshFloor(mesh)
                if meshMode == .subtle { rebuildMeshVisual(mesh) }
            }
        }
        floorCount = planePoints.count
        meshAnchorCount = meshAnchorRefs.count
        refreshMapReady()
    }

    private func samplePlane(_ plane: ARPlaneAnchor) -> [SIMD3<Float>] {
        var pts: [SIMD3<Float>] = []
        let c = plane.center
        let ext = plane.planeExtent
        let hw = max(0, ext.width * 0.5 - 0.08)
        let hh = max(0, ext.height * 0.5 - 0.08)
        var offsets: [SIMD2<Float>] = [SIMD2<Float>(0, 0)]
        let steps = 4
        for ix in 0...steps {
            for iz in 0...steps {
                let fx = (Float(ix) / Float(steps) - 0.5) * 2
                let fz = (Float(iz) / Float(steps) - 0.5) * 2
                offsets.append(SIMD2<Float>(hw * fx, hh * fz))
            }
        }
        for o in offsets {
            let local = SIMD4<Float>(c.x + o.x, c.y, c.z + o.y, 1)
            let w = plane.transform * local
            let p = SIMD3<Float>(w.x, w.y, w.z)
            if GameMath.isFinite(p) { pts.append(p) }
        }
        return pts
    }

    /// Pulls upward-facing (floor/table) vertices out of a classified LiDAR mesh chunk.
    private func sampleMeshFloor(_ mesh: ARMeshAnchor) -> [SIMD3<Float>] {
        let geo = mesh.geometry
        guard let classification = geo.classification else { return sampleUnclassifiedFloor(mesh) }
        let faces = geo.faces
        let faceCount = faces.count
        guard faceCount > 0, classification.count > 0 else { return [] }
        var pts: [SIMD3<Float>] = []
        let strideN = max(1, faceCount / 48)
        var f = 0
        while f < faceCount && pts.count < 28 {
            let cls = classificationValue(classification, at: f)
            // ARMeshClassification: 1 = wall, 2 = floor, 3 = ceiling, 4 = table, 5 = seat
            if cls == 2 || cls == 4 || cls == 5 {
                let vi = faces.vertexIndex(ofFace: f, vertex: 0)
                if let local = meshVertex(geo, at: vi) {
                    let w = mesh.transform * SIMD4<Float>(local.x, local.y, local.z, 1)
                    let p = SIMD3<Float>(w.x, w.y, w.z)
                    if GameMath.isFinite(p) { pts.append(p) }
                }
            }
            f += strideN
        }
        return pts
    }

    private func sampleUnclassifiedFloor(_ mesh: ARMeshAnchor) -> [SIMD3<Float>] {
        let geo = mesh.geometry
        let faces = geo.faces
        let faceCount = faces.count
        guard faceCount > 0 else { return [] }
        var pts: [SIMD3<Float>] = []
        let strideN = max(1, faceCount / 36)
        var f = 0
        while f < faceCount && pts.count < 16 {
            let i0 = faces.vertexIndex(ofFace: f, vertex: 0)
            let i1 = faces.vertexIndex(ofFace: f, vertex: 1)
            let i2 = faces.vertexIndex(ofFace: f, vertex: 2)
            if let a = meshVertex(geo, at: i0), let b = meshVertex(geo, at: i1), let c = meshVertex(geo, at: i2) {
                let wa = mesh.transform * SIMD4<Float>(a.x, a.y, a.z, 1)
                let wb = mesh.transform * SIMD4<Float>(b.x, b.y, b.z, 1)
                let wc = mesh.transform * SIMD4<Float>(c.x, c.y, c.z, 1)
                let n = simd_cross(SIMD3<Float>(wb.x - wa.x, wb.y - wa.y, wb.z - wa.z),
                                   SIMD3<Float>(wc.x - wa.x, wc.y - wa.y, wc.z - wa.z))
                if n.y > 0.55 * max(simd_length(n), 1e-4) {
                    let p = SIMD3<Float>((wa.x + wb.x + wc.x) / 3, (wa.y + wb.y + wc.y) / 3, (wa.z + wb.z + wc.z) / 3)
                    if GameMath.isFinite(p) { pts.append(p) }
                }
            }
            f += strideN
        }
        return pts
    }

    private func classificationValue(_ source: ARGeometrySource, at index: Int) -> UInt8 {
        guard index >= 0, index < source.count else { return 0 }
        let ptr = source.buffer.contents().advanced(by: source.offset + source.stride * index)
        return ptr.assumingMemoryBound(to: UInt8.self).pointee
    }

    /// ARMeshGeometry has no vertex(at:) API; read SIMD3<Float> from the vertices buffer.
    private func meshVertex(_ geo: ARMeshGeometry, at vi: UInt32) -> SIMD3<Float>? {
        let vertices = geo.vertices
        guard Int(vi) >= 0, Int(vi) < vertices.count else { return nil }
        let ptr = vertices.buffer.contents().advanced(by: vertices.offset + vertices.stride * Int(vi))
        let f = ptr.assumingMemoryBound(to: Float.self)
        return SIMD3<Float>(f[0], f[1], f[2])
    }

    private func rebuildMeshVisual(_ mesh: ARMeshAnchor) {
        guard let resource = MeshGeometry.makeMesh(from: mesh.geometry) else { return }
        var material = UnlitMaterial(color: UIColor(red: 0.2, green: 0.95, blue: 0.85, alpha: 1))
        material.blending = .transparent(opacity: .init(floatLiteral: 0.16))
        let model: ModelEntity
        if let existing = meshVisuals[mesh.identifier] {
            model = existing
            model.model = ModelComponent(mesh: resource, materials: [material])
        } else {
            model = ModelEntity(mesh: resource, materials: [material])
            model.name = "fx"
            meshVisualRoot.addChild(model)
            meshVisuals[mesh.identifier] = model
        }
        model.transform = Transform(matrix: mesh.transform)
        model.isEnabled = meshMode == .subtle
    }

    private func floorCandidates() -> [SIMD3<Float>] {
        var pts: [SIMD3<Float>] = []
        for (_, arr) in planePoints { pts.append(contentsOf: arr) }
        for (_, arr) in meshFloorPoints { pts.append(contentsOf: arr) }
        return pts
    }

    // MARK: - Player input

    func triggerPressed() {
        if hudPaused || phase != .playing { return }
        if playMode == .mirage { return }
        triggerDown = true
        bowDrawing = true
        bowDrawProgress = 0
        bowHalfTick = false
        bowFullTick = false
    }

    func triggerReleased() {
        if hudPaused || phase != .playing {
            triggerDown = false
            return
        }
        if playMode == .mirage {
            triggerDown = false
            return
        }
        triggerDown = false
        if bowDrawing {
            fireBow(fromMirage: false)
        }
        bowDrawing = false
        bowDrawProgress = 0
    }

    func reload() {
        guard !isReloading, ammo < playerWeapon.magazineSize else { return }
        isReloading = true
        reloadTimer = playerWeapon.reloadTime
        sound.play(.reload)
        sound.tap()
    }

    func throwMirage() {
        guard phase == .playing, playMode == .mirage else { return }
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cameraTransform)
        var spot: SIMD3<Float>? = nil
        if let hit = ballistics.nearestWorldHit(origin: origin + forward * 0.05, direction: SIMD3<Float>(forward.x, min(forward.y, Float(-0.15)), forward.z), length: ScanRange.hallway) {
            spot = hit.position
        } else if let hit = ballistics.castRay(origin: origin + forward * 0.05, direction: forward, length: ScanRange.hallway, ignoreBot: true) {
            spot = hit.position
        } else {
            let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
            if center != .zero {
                let results = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
                if let r = results.first { spot = GameMath.position(of: r.worldTransform) }
            }
        }
        guard var p = spot, GameMath.isFinite(p) else {
            showCallout("AIM AT THE FLOOR")
            return
        }
        if let below = ballistics.surfaceBelow(p + SIMD3<Float>(0, 0.08, 0), up: 0.2, depth: 3.0) {
            p = below
        }
        placeMirageMarker(at: p)
        mirage.setHeight(GameSettings.mirageHeight)
        mirage.spawn(at: p + SIMD3<Float>(0, 0.004, 0), facing: origin + forward * 2)
        mirageActive = true
        showCallout("MIRAGE READY")
        sound.play(.mirageToss)
        sound.tap()
        if !botPlaced {
            autoPlaceBotIfNeeded(preferNear: p)
        }
    }

    func recallMirage() {
        mirage.recall()
        mirageActive = false
        mirageMarker?.removeFromParent()
        mirageMarker = nil
        showCallout("MIRAGE RECALLED")
        sound.tap()
    }

    func mirageJump() {
        guard playMode == .mirage, mirage.isActive else { return }
        mirage.queueJump()
        sound.tap()
    }

    func mirageShoot() {
        guard playMode == .mirage, mirage.isActive else { return }
        fireBow(fromMirage: true, forcedDraw: 0.85)
    }

    private func placeMirageMarker(at p: SIMD3<Float>) {
        mirageMarker?.removeFromParent()
        let marker = ModelEntity(mesh: .generateSphere(radius: 0.045), materials: [UnlitMaterial(color: Palette.mirageGlow)])
        marker.name = "mirage-marker"
        marker.position = p + SIMD3<Float>(0, 0.03, 0)
        markerAnchor.addChild(marker)
        mirageMarker = marker
    }

    private func fireBow(fromMirage: Bool, forcedDraw: Float? = nil) {
        guard !roundOver else { return }
        if isReloading { return }
        if fireCooldown > 0 { return }
        if ammo <= 0 {
            reload()
            return
        }
        let draw = GameMath.clamp(forcedDraw ?? bowDrawProgress, 0.05, 1)
        fireCooldown = playerWeapon.fireInterval
        ammo -= 1
        let shot = fromMirage ? mirageAimShot() : aimShot()
        ballistics.fireArrow(from: shot.muzzle, direction: shot.dir, draw: draw)
        sound.play(.bowTwang)
        sound.recoil(.bow)
        if ammo <= 0 { reload() }
    }

    private func aimShot() -> (muzzle: SIMD3<Float>, dir: SIMD3<Float>) {
        let cam = cameraTransform
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cam)
        let right = GameMath.cameraRight(cam)
        let muzzle = origin + forward * 0.25 + right * 0.06 - SIMD3<Float>(0, 0.08, 0)
        var aimPoint = origin + forward * ScanRange.aimCast
        if let hit = ballistics.castRay(origin: origin + forward * 0.05, direction: forward, length: ScanRange.aimCast) {
            if hit.distance > 0.3 { aimPoint = hit.position }
        }
        let baseDir = GameMath.safeNormalize(aimPoint - muzzle, fallback: forward)
        return (muzzle, baseDir)
    }

    private func mirageAimShot() -> (muzzle: SIMD3<Float>, dir: SIMD3<Float>) {
        let muzzle = mirage.shoulderWorld
        let dir = mirage.aimDirection
        return (muzzle, dir)
    }

    private func muzzleHasClearShot(from muzzle: SIMD3<Float>, to player: SIMD3<Float>) -> Bool {
        let delta = player - muzzle
        let dist = simd_length(delta)
        guard dist.isFinite, dist > 0.05 else { return true }
        let dir = delta / dist
        if let hit = ballistics.nearestWorldHit(origin: muzzle, direction: dir, length: dist) {
            return hit.distance >= dist - 0.25
        }
        return true
    }

    // MARK: - Mode deployment

    func setPlayMode(_ mode: PlayMode) {
        selectedMode = mode
        guard settings.playMode != mode else { return }
        settings.playMode = mode
    }

    private func applyPlayMode(_ mode: PlayMode) {
        playMode = mode
        selectedMode = mode
        if phase == .playing {
            resetMatch()
            deployMode()
        }
    }

    private func deployMode() {
        switch selectedMode {
        case .soldier:
            bot.combatRole = .soldier
            bot.setWeapon(settings.botWeapon)
            statusText = "Soldier deployed"
            autoPlaceBotIfNeeded()
        case .sniper:
            bot.combatRole = .sniper
            bot.setWeapon(.shotgun)
            statusText = "Sniper hiding"
            autoPlaceBotIfNeeded()
        case .mirage:
            bot.combatRole = .target
            bot.setWeapon(settings.botWeapon)
            statusText = "Throw Mirage onto the floor"
            throwMirage()
        case .duckHunt:
            bot.remove()
            botPlaced = false
            ducks.start()
            wave = ducks.wave
            statusText = "Ducks incoming"
        }
    }

    private func stopGameplay() {
        ballistics.clearAll()
        bot.remove()
        botPlaced = false
        mirage.recall()
        mirageActive = false
        mirageMarker?.removeFromParent()
        mirageMarker = nil
        ducks.stop()
        roundOver = false
        bowDrawing = false
        bowDrawProgress = 0
    }

    @discardableResult
    func placeBotAtReticle() -> Bool {
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cameraTransform)
        var spot: SIMD3<Float>? = nil
        if let hit = ballistics.castRay(origin: origin + forward * 0.05, direction: forward, length: ScanRange.hallway, ignoreBot: true) {
            spot = hit.position
        } else {
            let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
            if center != .zero {
                let results = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
                if let r = results.first { spot = GameMath.position(of: r.worldTransform) }
            }
        }
        guard var p = spot, GameMath.isFinite(p) else {
            showCallout("AIM AT A FLOOR OR TABLE")
            return false
        }
        if let below = ballistics.surfaceBelow(p + SIMD3<Float>(0, 0.02, 0), up: 0.05, depth: 2.5), p.y - below.y > 0.4 {
            p = below
        }
        let face = (playMode == .mirage && mirage.isActive) ? mirage.position : origin
        bot.place(at: p + SIMD3<Float>(0, 0.005, 0), facing: face)
        botPlaced = true
        botHits = 0
        roundOver = false
        statusText = selectedMode == .sniper ? "Sniper hiding" : "Bot deployed"
        sound.tap()
        return true
    }

    private func autoPlaceBotIfNeeded(preferNear: SIMD3<Float>? = nil) {
        guard selectedMode.usesBot, !botPlaced else { return }
        let cam = preferNear ?? cameraPosition
        let pts = floorCandidates()
        var best: SIMD3<Float>? = nil
        var bestScore = Float.greatestFiniteMagnitude
        for p in pts {
            let d = GameMath.horizontalDistance(p, cam)
            if d < ScanRange.spawnMin || d > ScanRange.spawnMax { continue }
            if preferNear == nil && p.y > cameraPosition.y - 0.3 { continue }
            let target: Float = selectedMode == .sniper ? 6.0 : 3.2
            let score = abs(d - target)
            if score < bestScore {
                bestScore = score
                best = p
            }
        }
        if let b = best {
            let face = (playMode == .mirage && mirage.isActive) ? mirage.position : cameraPosition
            bot.place(at: b + SIMD3<Float>(0, 0.005, 0), facing: face)
            botPlaced = true
            statusText = selectedMode == .sniper ? "Sniper hiding" : "Bot deployed"
        }
    }

    private func respawnBot() {
        let cam = (playMode == .mirage && mirage.isActive) ? mirage.position : cameraPosition
        let pts = floorCandidates()
        var options: [SIMD3<Float>] = []
        for p in pts {
            let d = GameMath.horizontalDistance(p, cam)
            if d > ScanRange.spawnMin && d < ScanRange.spawnMax { options.append(p) }
        }
        if let p = options.randomElement() {
            bot.place(at: p + SIMD3<Float>(0, 0.005, 0), facing: cam)
        } else {
            bot.place(at: bot.position, facing: cam)
        }
        botHits = 0
        botPlaced = true
    }

    func resetMatch() {
        playerScore = 0
        botScore = 0
        playerHits = 0
        botHits = 0
        roundOver = false
        roundResetTimer = 0
        ballistics.clearAll()
        bot.remove()
        botPlaced = false
        mirage.recall()
        mirageActive = false
        mirageMarker?.removeFromParent()
        mirageMarker = nil
        ducks.stop()
        bowDrawing = false
        bowDrawProgress = 0
        wave = 1
        kills = 0
        duckStreak = 0
        ammo = WeaponKind.bow.magazineSize
        playerWeapon = .bow
        isReloading = false
        statusText = "Ready"
        sound.tap()
    }

    // MARK: - Hit handling

    private func handleBotHit(bounces: Int, headshot: Bool) {
        guard botPlaced, !bot.isEliminated, !roundOver else { return }
        botHits += headshot ? 2 : 1
        if headshot {
            sound.play(.headshot)
            hitmarker = .hit
            showCallout("HEADSHOT!")
        } else if bounces >= 1 {
            sound.play(.bankShot)
            hitmarker = .ricochet
            showCallout(bounces >= 2 ? "BANK SHOT! ×\(bounces)" : "RICOCHET HIT!")
        } else {
            sound.play(.hit)
            hitmarker = .hit
        }
        sound.hitConfirm()
        hitmarkerTimer = 0.35
        bot.applyHit()
        if botHits >= hitsToEliminate {
            bot.eliminate()
            playerScore += 1
            roundOver = true
            roundResetTimer = 3.0
            statusText = "Bot eliminated"
            showCallout("BOT DOWN")
            sound.play(.eliminated)
            sound.roundEnd(won: true)
        }
    }

    private func handleDuckHit(entity: Entity, bounces: Int, damage: Int) {
        guard playMode == .duckHunt else { return }
        _ = damage
        let popped = ducks.applyHit(to: entity)
        kills = ducks.score
        duckStreak = ducks.streak
        wave = ducks.wave
        playerScore = ducks.score
        sound.hitConfirm()
        if bounces >= 1 {
            hitmarker = .ricochet
            showCallout(bounces >= 2 ? "BANK SHOT! ×\(bounces)" : "RICOCHET HIT!")
            sound.play(.bankShot)
        } else {
            hitmarker = .hit
            if popped { showCallout(duckStreak >= 3 ? "STREAK ×\(duckStreak)" : "QUACK!") }
        }
        hitmarkerTimer = 0.35
    }

    private func handlePlayerHit() {
        if playMode == .duckHunt { return }
        guard !roundOver else { return }
        playerHits += 1
        timeSincePlayerHit = 0
        playerDamagePulse += 1
        sound.play(.playerHit)
        sound.tookHit()
        if playerHits >= hitsToEliminate {
            botScore += 1
            roundOver = true
            roundResetTimer = 3.0
            statusText = "You were hit"
            showCallout("YOU'RE HIT — RESPAWNING")
            sound.roundEnd(won: false)
        }
    }

    private func handleRicochetSound(at p: SIMD3<Float>) {
        let d = simd_distance(p, cameraPosition)
        let vol = GameMath.clamp(1.0 - d / 16.0, 0.15, 1.0)
        sound.play(.ricochet, volume: vol)
    }

    private func handleArrowThud(at p: SIMD3<Float>) {
        let d = simd_distance(p, cameraPosition)
        let vol = GameMath.clamp(1.0 - d / 16.0, 0.12, 0.8)
        sound.play(.arrowThud, volume: vol)
        if playMode == .duckHunt {
            ducks.noteMiss()
            duckStreak = ducks.streak
        }
    }

    private func handlePaintSplatSound(at p: SIMD3<Float>) {
        let d = simd_distance(p, cameraPosition)
        let vol = GameMath.clamp(1.0 - d / 16.0, 0.12, 0.85)
        sound.play(.paintSplat, volume: vol)
    }

    private func botFired(origin: SIMD3<Float>, dir: SIMD3<Float>, weapon: WeaponKind) {
        ballistics.fire(from: origin, direction: dir, speed: weapon.muzzleSpeed, owner: .bot)
        ballistics.muzzleFlash(at: origin, color: Palette.botOrange)
        let d = simd_distance(origin, cameraPosition)
        sound.play(.botPop, volume: GameMath.clamp(1.0 - d / 18.0, 0.2, 0.7))
    }

    private func showCallout(_ text: String) {
        callout = text
        calloutTimer = 1.4
    }

    // MARK: - Frame tick

    private func tick(dt rawDt: Float) {
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }
        elapsed += dt

        fireCooldown = max(0, fireCooldown - dt)
        if isReloading {
            reloadTimer -= dt
            reloadProgress = 1 - GameMath.clamp(reloadTimer / max(0.01, playerWeapon.reloadTime), 0, 1)
            if reloadTimer <= 0 {
                isReloading = false
                ammo = playerWeapon.magazineSize
                reloadProgress = 0
            }
        }
        if bowDrawing && playerWeapon.isBow && phase == .playing && playMode != .mirage {
            bowDrawProgress = min(1, bowDrawProgress + dt / 0.75)
            if bowDrawProgress >= 0.5 && !bowHalfTick {
                bowHalfTick = true
                sound.tap()
            }
            if bowDrawProgress >= 1 && !bowFullTick {
                bowFullTick = true
                sound.tap()
            }
        }

        if phase == .playing {
            if selectedMode.usesBot && !botPlaced && elapsed > 0.4 {
                autoPlaceTimer += dt
                if autoPlaceTimer > 0.5 {
                    autoPlaceTimer = 0
                    autoPlaceBotIfNeeded(preferNear: (playMode == .mirage && mirage.isActive) ? mirage.position : nil)
                }
            }

            if selectedMode.usesBot && roundOver {
                roundResetTimer -= dt
                if roundResetTimer <= 0 {
                    roundOver = false
                    playerHits = 0
                    botHits = 0
                    if bot.isEliminated || !bot.isPlaced { respawnBot() }
                    statusText = "Fight!"
                }
            }

            let threat: SIMD3<Float>
            if playMode == .mirage && mirage.isActive {
                threat = mirage.position + SIMD3<Float>(0, 0.10, 0)
            } else {
                threat = cameraPosition
            }

            if !hudPaused && selectedMode.usesBot && botPlaced && !roundOver {
                bot.update(dt: dt, playerPosition: threat)
            }

            if !hudPaused && playMode == .mirage && mirage.isActive {
                mirage.update(dt: dt, move: moveStick, look: lookStick)
            }

            if !hudPaused && playMode == .duckHunt {
                ducks.update(dt: dt, playerPosition: cameraPosition)
                if wave != ducks.wave { wave = ducks.wave }
                if kills != ducks.score { kills = ducks.score }
                if duckStreak != ducks.streak { duckStreak = ducks.streak }
                playerScore = ducks.score
            }
        }

        let radius: Float = (playMode == .mirage && mirage.isActive) ? 0.08 : 0.26
        ballistics.update(dt: dt, cameraPosition: cameraPosition, playerHitRadius: radius)

        timeSincePlayerHit += dt
        if settings.healthRegen && playerHits > 0 && !roundOver && timeSincePlayerHit > 4.0 {
            regenTimer += dt
            if regenTimer > 2.0 {
                regenTimer = 0
                playerHits -= 1
            }
        }

        if hitmarkerTimer > 0 {
            hitmarkerTimer -= dt
            if hitmarkerTimer <= 0 { hitmarker = .none }
        }
        if calloutTimer > 0 {
            calloutTimer -= dt
            if calloutTimer <= 0 { callout = "" }
        }

        hudSyncTimer += dt
        if hudSyncTimer > 0.2 {
            hudSyncTimer = 0
            syncStatus()
            refreshMapReady()
        }
        _ = sessionStarted
        _ = pendingPlayAfterLoad
        _ = triggerDown
    }

    private func syncStatus() {
        guard phase == .playing, !roundOver else { return }
        let s: String
        switch playMode {
        case .duckHunt:
            s = "Wave \(wave) · streak \(duckStreak)"
        case .mirage:
            s = mirageActive ? "Mirage active" : "Throw Mirage onto the floor"
        case .sniper:
            s = botPlaced ? bot.state.rawValue : "Sniper finding cover"
        case .soldier:
            s = botPlaced ? bot.state.rawValue : "Soldier finding cover"
        }
        if statusText != s { statusText = s }
    }
}

// MARK: - LiDAR mesh geometry conversion

enum MeshGeometry {
    static func vertex(_ source: ARGeometrySource, at index: Int) -> SIMD3<Float> {
        guard index >= 0, index < source.count else { return .zero }
        let ptr = source.buffer.contents().advanced(by: source.offset + source.stride * index)
        let f = ptr.assumingMemoryBound(to: Float.self)
        return SIMD3<Float>(f[0], f[1], f[2])
    }

    static func makeMesh(from geo: ARMeshGeometry) -> MeshResource? {
        let vertices = geo.vertices
        let vCount = vertices.count
        guard vCount > 0 else { return nil }
        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(vCount)
        for i in 0..<vCount {
            positions.append(vertex(vertices, at: i))
        }
        let faces = geo.faces
        let faceCount = faces.count
        guard faceCount > 0, faces.indexCountPerPrimitive == 3 else { return nil }
        var indices: [UInt32] = []
        indices.reserveCapacity(faceCount * 3)
        for f in 0..<faceCount {
            for v in 0..<3 {
                let idx = faces.vertexIndex(ofFace: f, vertex: v)
                if Int(idx) < vCount { indices.append(idx) } else { indices.append(0) }
            }
        }
        var descriptor = MeshDescriptor(name: "lidar-subtle")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

extension ARGeometrySource {
    func vertex(at index: UInt32) -> SIMD3<Float> {
        return MeshGeometry.vertex(self, at: Int(index))
    }
}

extension ARGeometryElement {
    func vertexIndex(ofFace face: Int, vertex v: Int) -> UInt32 {
        guard face >= 0, face < count, v >= 0, v < indexCountPerPrimitive else { return 0 }
        let indexOffset = (face * indexCountPerPrimitive + v) * bytesPerIndex
        let ptr = buffer.contents().advanced(by: indexOffset)
        if bytesPerIndex == 2 {
            return UInt32(ptr.assumingMemoryBound(to: UInt16.self).pointee)
        }
        return ptr.assumingMemoryBound(to: UInt32.self).pointee
    }
}
