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

/// Owns the AR session, LiDAR mesh visualization, floor tracking, weapons, ballistics and the bot.
final class ARAirsoftEngine: NSObject, ObservableObject, ARSessionDelegate {

    // HUD state
    @Published private(set) var playerScore = 0
    @Published private(set) var botScore = 0
    @Published private(set) var statusText = "Scan your room"
    @Published private(set) var trackingText = "Initializing"
    @Published private(set) var meshMode: MeshDisplayMode = .wireframe
    @Published private(set) var playerWeapon: WeaponKind = .pistol
    @Published private(set) var ammo: Int = WeaponKind.pistol.magazineSize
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
    @Published private(set) var playMode: PlayMode = .botDuel
    @Published private(set) var wave = 1
    @Published private(set) var kills = 0
    @Published private(set) var zombiesAlive = 0
    @Published private(set) var bowDrawProgress: Float = 0
    @Published private(set) var swarmTheme: SwarmTheme = .mixed
    @Published private(set) var hudPaused = false
    @Published private(set) var awaitingPortalPlacement = false
    private var portalTapConsumed = false

    let settings = GameSettings()
    let arView: ARView
    let sound = SoundSynth()
    private(set) var ballistics: BallisticsSystem!
    let bot = TacticalBotController()
    let zombies = ZombieSwarmController()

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
    private let zombieAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let portalAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))

    // Player weapon state
    private var triggerDown = false
    private var fireCooldown: Float = 0
    private var reloadTimer: Float = 0
    private var shotThisPress = false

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
    private var zombieWaveStarted = false
    private var bowDrawing = false
    private var bowHalfTick = false
    private var bowFullTick = false
    private var meshBreachPoints: [UUID: [BreachPoint]] = [:]
    private var customBreachPoints: [BreachPoint] = []
    private var portalMarkers: [Entity] = []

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
        arView.scene.addAnchor(zombieAnchor)
        zombieAnchor.addChild(zombies.root)
        arView.scene.addAnchor(portalAnchor)

        ballistics = BallisticsSystem(arView: arView)
        ballistics.isBotEntity = { [weak self] e in self?.bot.contains(e) ?? false }
        ballistics.isZombieEntity = { [weak self] e in self?.zombies.contains(e) ?? false }
        ballistics.zombieSphereHit = { [weak self] a, b in
            guard let self = self, self.playMode == .zombies else { return nil }
            return self.zombies.sphereHit(from: a, to: b)
        }
        ballistics.onBotHit = { [weak self] bounces, headshot in self?.handleBotHit(bounces: bounces, headshot: headshot) }
        ballistics.onZombieHit = { [weak self] entity, bounces, damage in self?.handleZombieHit(entity: entity, bounces: bounces, damage: damage) }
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

        zombies.candidatePoints = { [weak self] in self?.floorCandidates() ?? [] }
        zombies.breachPoints = { [weak self] in self?.allBreachPoints() ?? [] }
        zombies.surfaceBelow = { [weak self] p in self?.ballistics.surfaceBelow(p) }
        zombies.lineOfSight = { [weak self] a, b in self?.ballistics.hasLineOfSight(from: a, to: b) ?? false }
        zombies.fireSlingshot = { [weak self] origin, dir in
            self?.ballistics.fireSlingshot(from: origin, direction: dir)
            self?.sound.play(.slingshotSnap, volume: 0.7)
        }
        zombies.onPlayerHit = { [weak self] in self?.handlePlayerHit() }
        ballistics.gnomeHeadHit = { [weak self] a, b in
            guard let self = self, self.playMode == .zombies else { return nil }
            return self.zombies.gnomeHeadHit(from: a, to: b)
        }
        zombies.onPop = { [weak self] p, color, brute in
            self?.ballistics.paintBurst(at: p, color: color)
            if brute { self?.ballistics.paintBurst(at: p + SIMD3<Float>(0, 0.08, 0), color: color) }
            self?.sound.play(.zombiePop)
            self?.kills = self?.zombies.kills ?? 0
            self?.zombiesAlive = self?.zombies.aliveCount ?? 0
        }
        zombies.onWaveStart = { [weak self] w, count in
            self?.wave = w
            self?.zombiesAlive = count
            self?.statusText = "Wave \(w)"
            self?.showCallout("WAVE \(w)")
        }

        bot.lineOfSight = { [weak self] a, b in self?.ballistics.hasLineOfSight(from: a, to: b) ?? true }
        bot.muzzleLineOfSight = { [weak self] muzzle, player in
            self?.muzzleHasClearShot(from: muzzle, to: player) ?? false
        }
        bot.surfaceBelow = { [weak self] p in self?.ballistics.surfaceBelow(p) }
        bot.candidatePoints = { [weak self] in self?.floorCandidates() ?? [] }
        bot.fireBB = { [weak self] origin, dir, weapon in self?.botFired(origin: origin, dir: dir, weapon: weapon) }
        bot.onReloadSound = { [weak self] in self?.sound.play(.reload, volume: 0.5) }
        bot.onRespawn = { [weak self] in self?.respawnBot() }

        updateSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(dt: Float(event.deltaTime))
        }

        settings.$botHeight.sink { [weak self] h in self?.bot.setHeight(h) }.store(in: &settingsSubs)
        settings.$botWeapon.sink { [weak self] w in self?.bot.setWeapon(w) }.store(in: &settingsSubs)
        settings.$difficulty.sink { [weak self] d in self?.bot.difficulty = d }.store(in: &settingsSubs)
        settings.$playstyle.sink { [weak self] p in self?.bot.playstyle = p }.store(in: &settingsSubs)
        settings.$maxBounces.sink { [weak self] b in self?.ballistics.maxBounces = max(0, min(4, b)) }.store(in: &settingsSubs)
        settings.$playMode.sink { [weak self] m in self?.applyPlayMode(m) }.store(in: &settingsSubs)
        settings.$swarmTheme.sink { [weak self] t in
            self?.swarmTheme = t
            self?.zombies.theme = t
        }.store(in: &settingsSubs)
        settings.$mobSpeedMultiplier.sink { [weak self] m in
            self?.zombies.mobSpeedMultiplier = GameMath.clamp(m, GameSettings.minMobSpeed, GameSettings.maxMobSpeed)
        }.store(in: &settingsSubs)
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
    }

    // MARK: - Session

    func start() {
        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravity
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic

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
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])

        var opts: ARView.Environment.SceneUnderstanding.Options = []
        opts.insert(.occlusion)
        opts.insert(.physics)
        opts.insert(.collision)
        opts.insert(.receivesLighting)
        arView.environment.sceneUnderstanding.options = opts
        applyMeshMode()
        sound.start()
        statusText = lidarAvailable ? "Scan your room — walk around" : "No LiDAR — using detected planes"
    }

    func pause() {
        arView.session.pause()
        triggerDown = false
        bowDrawing = false
        bowDrawProgress = 0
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
        }
    }

    func beginPortalPlacement() {
        awaitingPortalPlacement = true
        setHUDPaused(false)
        showCallout("TAP A WALL OR WINDOW")
    }

    func cancelPortalPlacement() {
        awaitingPortalPlacement = false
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
        let text: String
        switch frame.camera.trackingState {
        case .normal: text = "Tracking"
        case .notAvailable: text = "Not tracking"
        case .limited(let reason):
            switch reason {
            case .initializing: text = "Initializing"
            case .excessiveMotion: text = "Move slower"
            case .insufficientFeatures: text = "Low features"
            case .relocalizing: text = "Relocalizing"
            @unknown default: text = "Limited"
            }
        }
        if trackingText != text { trackingText = text }
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { handleAnchors(anchors) }
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) { handleAnchors(anchors) }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        for a in anchors {
            planePoints.removeValue(forKey: a.identifier)
            meshFloorPoints.removeValue(forKey: a.identifier)
            meshBreachPoints.removeValue(forKey: a.identifier)
            meshAnchorRefs.removeValue(forKey: a.identifier)
            if let v = meshVisuals.removeValue(forKey: a.identifier) { v.removeFromParent() }
        }
        floorCount = planePoints.count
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
                meshBreachPoints[mesh.identifier] = sampleMeshBreach(mesh)
                if meshMode == .subtle { rebuildMeshVisual(mesh) }
            }
        }
        floorCount = planePoints.count
        meshAnchorCount = meshAnchorRefs.count
    }

    private func samplePlane(_ plane: ARPlaneAnchor) -> [SIMD3<Float>] {
        var pts: [SIMD3<Float>] = []
        let c = plane.center
        let ext = plane.planeExtent
        let hw = max(0, ext.width * 0.5 - 0.1)
        let hh = max(0, ext.height * 0.5 - 0.1)
        let offsets: [SIMD2<Float>] = [
            SIMD2<Float>(0, 0),
            SIMD2<Float>(hw, 0), SIMD2<Float>(-hw, 0), SIMD2<Float>(0, hh), SIMD2<Float>(0, -hh),
            SIMD2<Float>(hw * 0.5, hh * 0.5), SIMD2<Float>(-hw * 0.5, hh * 0.5),
            SIMD2<Float>(hw * 0.5, -hh * 0.5), SIMD2<Float>(-hw * 0.5, -hh * 0.5)
        ]
        for o in offsets {
            let local = SIMD4<Float>(c.x + o.x, c.y, c.z + o.y, 1)
            let w = plane.transform * local
            let p = SIMD3<Float>(w.x, w.y, w.z)
            if GameMath.isFinite(p) { pts.append(p) }
        }
        return pts
    }

    /// Pulls a few upward-facing (floor/table) vertices out of a classified LiDAR mesh chunk.
    private func sampleMeshFloor(_ mesh: ARMeshAnchor) -> [SIMD3<Float>] {
        let geo = mesh.geometry
        guard let classification = geo.classification else { return [] }
        let faces = geo.faces
        let faceCount = faces.count
        guard faceCount > 0, classification.count > 0 else { return [] }
        var pts: [SIMD3<Float>] = []
        let strideN = max(1, faceCount / 24)
        var f = 0
        while f < faceCount && pts.count < 12 {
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

    /// Collects window/door faces, with wall-edge fallback, as breach spawn points.
    private func sampleMeshBreach(_ mesh: ARMeshAnchor) -> [BreachPoint] {
        let geo = mesh.geometry
        guard let classification = geo.classification else { return [] }
        let faces = geo.faces
        let faceCount = faces.count
        guard faceCount > 0, classification.count > 0 else { return [] }
        var pts: [BreachPoint] = []
        let strideN = max(1, faceCount / 28)
        var f = 0
        while f < faceCount && pts.count < 10 {
            let cls = classificationValue(classification, at: f)
            // ARMeshClassification: 1 = wall, 6 = window, 7 = door
            if cls == 6 || cls == 7 || cls == 1 {
                let i0 = faces.vertexIndex(ofFace: f, vertex: 0)
                let i1 = faces.vertexIndex(ofFace: f, vertex: 1)
                let i2 = faces.vertexIndex(ofFace: f, vertex: 2)
                if let a = meshVertex(geo, at: i0), let b = meshVertex(geo, at: i1), let c = meshVertex(geo, at: i2) {
                    let wa = mesh.transform * SIMD4<Float>(a.x, a.y, a.z, 1)
                    let wb = mesh.transform * SIMD4<Float>(b.x, b.y, b.z, 1)
                    let wc = mesh.transform * SIMD4<Float>(c.x, c.y, c.z, 1)
                    let p = SIMD3<Float>((wa.x + wb.x + wc.x) / 3, (wa.y + wb.y + wc.y) / 3, (wa.z + wb.z + wc.z) / 3)
                    let n = GameMath.safeNormalize(simd_cross(SIMD3<Float>(wb.x - wa.x, wb.y - wa.y, wb.z - wa.z),
                                                              SIMD3<Float>(wc.x - wa.x, wc.y - wa.y, wc.z - wa.z)),
                                                   fallback: SIMD3<Float>(0, 0, 1))
                    if GameMath.isFinite(p) {
                        if cls == 6 || cls == 7 || (cls == 1 && p.y > 0.4) {
                            pts.append(BreachPoint(position: p, normal: n))
                        }
                    }
                }
            }
            f += strideN
        }
        return pts
    }

    private func allBreachPoints() -> [BreachPoint] {
        var pts = customBreachPoints
        for (_, arr) in meshBreachPoints { pts.append(contentsOf: arr) }
        if pts.isEmpty {
            for p in floorCandidates() {
                pts.append(BreachPoint(position: p + SIMD3<Float>(0, 0.7, 0), normal: SIMD3<Float>(0, 0, 1)))
            }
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
        if hudPaused { return }
        if awaitingPortalPlacement {
            _ = placePortalAtReticle()
            awaitingPortalPlacement = false
            portalTapConsumed = true
            return
        }
        triggerDown = true
        shotThisPress = false
        if playerWeapon.isBow {
            bowDrawing = true
            bowDrawProgress = 0
            bowHalfTick = false
            bowFullTick = false
            return
        }
        if !playerWeapon.automatic {
            tryFire()
            shotThisPress = true
        }
    }

    func triggerReleased() {
        if portalTapConsumed {
            portalTapConsumed = false
            triggerDown = false
            return
        }
        if hudPaused || awaitingPortalPlacement {
            triggerDown = false
            return
        }
        triggerDown = false
        if playerWeapon.isBow && bowDrawing {
            fireBow()
        }
        bowDrawing = false
        bowDrawProgress = 0
    }

    func selectWeapon(_ w: WeaponKind) {
        guard w != playerWeapon else { return }
        playerWeapon = w
        ammo = w.magazineSize
        isReloading = false
        reloadTimer = 0
        reloadProgress = 0
        bowDrawing = false
        bowDrawProgress = 0
        sound.play(.reload, volume: 0.6)
        sound.tap()
    }

    func cycleWeapon() {
        let all = WeaponKind.allCases
        guard let idx = all.firstIndex(of: playerWeapon), !all.isEmpty else { return }
        selectWeapon(all[(idx + 1) % all.count])
    }

    func reload() {
        guard !isReloading, ammo < playerWeapon.magazineSize else { return }
        isReloading = true
        reloadTimer = playerWeapon.reloadTime
        sound.play(.reload)
        sound.tap()
    }

    private func tryFire() {
        guard !roundOver else { return }
        if playerWeapon.isBow { return }
        if isReloading { return }
        if fireCooldown > 0 { return }
        if ammo <= 0 {
            reload()
            return
        }
        fireCooldown = playerWeapon.fireInterval
        ammo -= 1

        let shot = aimShot()
        for _ in 0..<max(1, playerWeapon.pellets) {
            let d = GameMath.randomSpread(shot.dir, halfAngle: playerWeapon.spread)
            ballistics.fire(from: shot.muzzle, direction: d, speed: playerWeapon.muzzleSpeed, owner: .player)
        }
        ballistics.muzzleFlash(at: shot.muzzle + shot.dir * 0.05, color: Palette.playerLime)
        if playMode == .zombies { zombies.notePlayerShot(near: cameraPosition) }
        switch playerWeapon {
        case .pistol: sound.play(.pistolPop)
        case .smg: sound.play(.smgPop)
        case .carbine: sound.play(.riflePop)
        case .shotgun: sound.play(.shotgunPop)
        case .bow: break
        }
        sound.recoil(playerWeapon)
        if ammo <= 0 { reload() }
    }

    private func fireBow() {
        guard !roundOver else { return }
        if isReloading { return }
        if fireCooldown > 0 { return }
        if ammo <= 0 {
            reload()
            return
        }
        let draw = GameMath.clamp(bowDrawProgress, 0.05, 1)
        fireCooldown = playerWeapon.fireInterval
        ammo -= 1
        let shot = aimShot()
        ballistics.fireArrow(from: shot.muzzle, direction: shot.dir, draw: draw)
        if playMode == .zombies { zombies.notePlayerShot(near: cameraPosition) }
        sound.play(.bowTwang)
        sound.recoil(.bow)
        if ammo <= 0 { reload() }
    }

    private func aimShot() -> (muzzle: SIMD3<Float>, dir: SIMD3<Float>) {
        let cam = cameraTransform
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cam)
        let right = GameMath.safeNormalize(SIMD3<Float>(cam.columns.0.x, cam.columns.0.y, cam.columns.0.z), fallback: SIMD3<Float>(1, 0, 0))
        let muzzle = origin + forward * 0.25 + right * 0.06 - SIMD3<Float>(0, 0.08, 0)
        var aimPoint = origin + forward * 12
        if let hit = ballistics.castRay(origin: origin + forward * 0.05, direction: forward, length: 20) {
            if hit.distance > 0.3 { aimPoint = hit.position }
        }
        let baseDir = GameMath.safeNormalize(aimPoint - muzzle, fallback: forward)
        return (muzzle, baseDir)
    }

    func cycleSwarmTheme() {
        settings.swarmTheme = settings.swarmTheme.next
        swarmTheme = settings.swarmTheme
        zombies.theme = swarmTheme
        sound.tap()
    }

    @discardableResult
    func placePortalAtReticle() -> Bool {
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cameraTransform)
        guard let hit = ballistics.nearestWorldHit(origin: origin + forward * 0.05, direction: forward, length: 15) else {
            showCallout("AIM AT A WALL OR WINDOW")
            return false
        }
        let inward = GameMath.safeNormalize(origin - hit.position, fallback: hit.normal)
        let breach = BreachPoint(position: hit.position + inward * 0.04, normal: inward)
        customBreachPoints.append(breach)
        let marker = ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [UnlitMaterial(color: Palette.portalGlow)])
        marker.name = "portal"
        marker.position = breach.position
        portalAnchor.addChild(marker)
        portalMarkers.append(marker)
        showCallout("PORTAL SET")
        sound.tap()
        return true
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

    // MARK: - Bot placement

    func setPlayMode(_ mode: PlayMode) {
        guard settings.playMode != mode else { return }
        settings.playMode = mode
    }

    private func applyPlayMode(_ mode: PlayMode) {
        guard playMode != mode else { return }
        playMode = mode
        resetMatch()
        if mode == .zombies {
            bot.remove()
            botPlaced = false
            zombies.start()
            statusText = "Scan your room — zombies incoming"
        } else {
            zombies.stop()
            statusText = "Scan your room"
        }
    }

    /// Raycasts the center reticle onto a real surface and drops the bot or a zombie cluster there.
    @discardableResult
    func placeBotAtReticle() -> Bool {
        if playMode == .zombies {
            return spawnWaveAtReticle()
        }
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cameraTransform)
        var spot: SIMD3<Float>? = nil
        if let hit = ballistics.castRay(origin: origin + forward * 0.05, direction: forward, length: 15, ignoreBot: true) {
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
        // If we hit a wall, drop to the surface below it.
        if let below = ballistics.surfaceBelow(p + SIMD3<Float>(0, 0.02, 0), up: 0.05, depth: 2.5), p.y - below.y > 0.4 {
            p = below
        }
        bot.place(at: p + SIMD3<Float>(0, 0.005, 0), facing: origin)
        botPlaced = true
        botHits = 0
        roundOver = false
        statusText = "Bot deployed"
        sound.tap()
        return true
    }

    @discardableResult
    func spawnWaveAtReticle() -> Bool {
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cameraTransform)
        var spot: SIMD3<Float>? = nil
        if let hit = ballistics.castRay(origin: origin + forward * 0.05, direction: forward, length: 15, ignoreBot: true) {
            spot = hit.position
        }
        guard var p = spot, GameMath.isFinite(p) else {
            showCallout("AIM AT A FLOOR OR TABLE")
            return false
        }
        if let below = ballistics.surfaceBelow(p + SIMD3<Float>(0, 0.02, 0), up: 0.05, depth: 2.5), p.y - below.y > 0.4 {
            p = below
        }
        zombies.spawnWave(around: origin, sliderHeight: settings.botHeight, at: p)
        zombieWaveStarted = true
        wave = zombies.wave
        kills = zombies.kills
        zombiesAlive = zombies.aliveCount
        statusText = "Wave \(wave)"
        sound.tap()
        return true
    }

    private func autoPlaceBotIfNeeded() {
        guard playMode == .botDuel, !botPlaced else { return }
        let cam = cameraPosition
        let pts = floorCandidates()
        var best: SIMD3<Float>? = nil
        var bestScore = Float.greatestFiniteMagnitude
        for p in pts {
            let d = GameMath.horizontalDistance(p, cam)
            if d < 1.5 || d > 6 { continue }
            if p.y > cam.y - 0.3 { continue } // prefer floor-level, not tables, for auto spawn
            let score = abs(d - 3.0)
            if score < bestScore {
                bestScore = score
                best = p
            }
        }
        if let b = best {
            bot.place(at: b + SIMD3<Float>(0, 0.005, 0), facing: cam)
            botPlaced = true
            statusText = "Bot deployed"
        }
    }

    private func respawnBot() {
        let cam = cameraPosition
        let pts = floorCandidates()
        var options: [SIMD3<Float>] = []
        for p in pts {
            let d = GameMath.horizontalDistance(p, cam)
            if d > 1.5 && d < 7 { options.append(p) }
        }
        if let p = options.randomElement() {
            bot.place(at: p + SIMD3<Float>(0, 0.005, 0), facing: cam)
        } else {
            bot.place(at: bot.position, facing: cam)
        }
        botHits = 0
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
        zombies.clearAll()
        zombies.resetScores()
        zombieWaveStarted = false
        bowDrawing = false
        bowDrawProgress = 0
        for m in portalMarkers { m.removeFromParent() }
        portalMarkers.removeAll()
        wave = 1
        kills = 0
        zombiesAlive = 0
        ammo = playerWeapon.magazineSize
        isReloading = false
        statusText = playMode == .zombies ? "Scan your room — zombies incoming" : "Scan your room"
        sound.tap()
        if playMode == .zombies { zombies.start() }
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

    private func handleZombieHit(entity: Entity, bounces: Int, damage: Int) {
        guard playMode == .zombies else { return }
        let paint = Palette.playerPaint(at: kills)
        let popped = zombies.applyHit(to: entity, paint: paint, damage: damage)
        kills = zombies.kills
        zombiesAlive = zombies.aliveCount
        wave = zombies.wave
        sound.hitConfirm()
        let headshot = entity.name == "gnome-head" || entity.parent?.name == "gnome-head"
        if headshot {
            hitmarker = .hit
            showCallout("HEADSHOT!")
            sound.play(.headshot)
        } else if bounces >= 1 {
            hitmarker = .ricochet
            showCallout(bounces >= 2 ? "BANK SHOT! ×\(bounces)" : "RICOCHET HIT!")
            sound.play(.bankShot)
        } else {
            hitmarker = .hit
            if !popped { sound.play(.hit) }
        }
        hitmarkerTimer = 0.35
        playerScore = kills
    }

    private func handlePlayerHit() {
        if playMode == .zombies {
            playerHits += 1
            timeSincePlayerHit = 0
            playerDamagePulse += 1
            sound.play(.playerHit)
            sound.tookHit()
            if playerHits >= hitsToEliminate {
                botScore += 1
                showCallout("YOU'RE HIT")
                playerHits = 0
            }
            return
        }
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
        let vol = GameMath.clamp(1.0 - d / 10.0, 0.15, 1.0)
        sound.play(.ricochet, volume: vol)
    }

    private func handleArrowThud(at p: SIMD3<Float>) {
        let d = simd_distance(p, cameraPosition)
        let vol = GameMath.clamp(1.0 - d / 10.0, 0.12, 0.8)
        sound.play(.arrowThud, volume: vol)
    }

    private func handlePaintSplatSound(at p: SIMD3<Float>) {
        let d = simd_distance(p, cameraPosition)
        let vol = GameMath.clamp(1.0 - d / 10.0, 0.12, 0.85)
        sound.play(.paintSplat, volume: vol)
    }

    private func botFired(origin: SIMD3<Float>, dir: SIMD3<Float>, weapon: WeaponKind) {
        ballistics.fire(from: origin, direction: dir, speed: weapon.muzzleSpeed, owner: .bot)
        ballistics.muzzleFlash(at: origin, color: Palette.botOrange)
        let d = simd_distance(origin, cameraPosition)
        sound.play(.botPop, volume: GameMath.clamp(1.0 - d / 12.0, 0.2, 0.7))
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

        // Player weapon timers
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
        if triggerDown && playerWeapon.automatic {
            tryFire()
        }
        if bowDrawing && playerWeapon.isBow {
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

        // Auto-deploy the bot once the floor has been scanned for a few seconds.
        if playMode == .botDuel && !botPlaced && elapsed > 4 {
            autoPlaceTimer += dt
            if autoPlaceTimer > 0.5 {
                autoPlaceTimer = 0
                autoPlaceBotIfNeeded()
            }
        }

        if playMode == .zombies && !zombieWaveStarted && elapsed > 4 && (floorCount > 0 || meshAnchorCount > 0) {
            autoPlaceTimer += dt
            if autoPlaceTimer > 0.6 {
                autoPlaceTimer = 0
                zombies.theme = settings.swarmTheme
                zombies.spawnWave(around: cameraPosition, sliderHeight: settings.botHeight)
                zombieWaveStarted = true
                wave = zombies.wave
                zombiesAlive = zombies.aliveCount
            }
        }

        // Round flow
        if playMode == .botDuel && roundOver {
            roundResetTimer -= dt
            if roundResetTimer <= 0 {
                roundOver = false
                playerHits = 0
                botHits = 0
                if bot.isEliminated || !bot.isPlaced { respawnBot() }
                statusText = "Fight!"
            }
        }

        if !hudPaused && playMode == .botDuel && botPlaced && !roundOver {
            bot.update(dt: dt, playerPosition: cameraPosition)
        }

        if !hudPaused && playMode == .zombies {
            zombies.update(dt: dt, playerPosition: cameraPosition, sliderHeight: settings.botHeight)
            if wave != zombies.wave { wave = zombies.wave }
            if kills != zombies.kills { kills = zombies.kills }
            if zombiesAlive != zombies.aliveCount { zombiesAlive = zombies.aliveCount }
        }

        let radius: Float = 0.26
        ballistics.update(dt: dt, cameraPosition: cameraPosition, playerHitRadius: radius)

        // Health regen
        timeSincePlayerHit += dt
        if settings.healthRegen && playerHits > 0 && !roundOver && timeSincePlayerHit > 4.0 {
            regenTimer += dt
            if regenTimer > 2.0 {
                regenTimer = 0
                playerHits -= 1
            }
        }

        // HUD timers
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
        }
    }

    private func syncStatus() {
        guard !roundOver else { return }
        let s: String
        if playMode == .zombies {
            if zombiesAlive > 0 {
                s = "Wave \(wave) · \(zombiesAlive) left"
            } else {
                s = meshAnchorCount > 0 || floorCount > 0 ? "Scanned — tap Spawn Wave" : "Scan your room — walk around"
            }
        } else if !botPlaced {
            s = meshAnchorCount > 0 || floorCount > 0 ? "Scanned — tap Place Bot" : "Scan your room — walk around"
        } else {
            s = bot.state.rawValue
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
