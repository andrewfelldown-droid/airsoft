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
    @Published private(set) var scanTriangleCount = 0
    @Published private(set) var scanRawTriangleCount = 0
    @Published private(set) var scanBakedTriangleCount = 0
    @Published private(set) var scanFloorPercent = 0
    @Published private(set) var scanWallPercent = 0
    @Published private(set) var scanOverallPercent = 0
    @Published private(set) var scanReadinessPercent = 0
    @Published private(set) var scanReadyToSave = false
    @Published private(set) var scanCoverageText = "Keep scanning"
    @Published private(set) var savedMeshAvailable = false
    @Published private(set) var mirageActive = false
    @Published private(set) var mirageThirdPerson = false
    @Published private(set) var mirageGrenadeInFlight = false
    @Published private(set) var mirageDurationRemaining: Float = 0
    @Published private(set) var mirageCooldownRemaining: Float = 0
    @Published private(set) var mirageReady = true
    @Published var moveStick = SIMD2<Float>(repeating: 0)
    @Published var lookStick = SIMD2<Float>(repeating: 0)

    let settings = GameSettings()
    let arView: ARView
    let sound = SoundSynth()
    private(set) var ballistics: BallisticsSystem!
    let bot = TacticalBotController()
    let mirage = MirageCharacterController()
    let ducks = DuckHuntController()
    let coop = LocalCoopController()
    let windows = ShootThroughWindowController()

    private var updateSub: Cancellable?
    private var settingsSubs: [AnyCancellable] = []
    private(set) var cameraTransform: simd_float4x4 = matrix_identity_float4x4

    // Floors / surfaces
    private var planePoints: [UUID: [SIMD3<Float>]] = [:]
    private var verticalPlanes: [UUID: ARPlaneAnchor] = [:]
    private var meshFloorPoints: [UUID: [SIMD3<Float>]] = [:]
    private var lastWindowAutoElapsed: Float = -1
    private var lastWindowAutoCount: Int = -1
    private var applyingRemoteWindows = false
    private var meshVisuals: [UUID: ModelEntity] = [:]
    private var meshAnchorRefs: [UUID: ARMeshAnchor] = [:]
    private var savedMeshVisuals: [UUID: ModelEntity] = [:]
    private let savedMeshCollider = SavedRoomMeshCollider()
    private var restoredSavedMesh = false
    private var coverageDirty = true
    private var lastCoverageElapsed: Float = -1
    private let meshVisualRoot = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let savedMeshVisualRoot = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let botAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let mirageAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let duckAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let markerAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let mirageCamAnchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private let mirageCamera = PerspectiveCamera()
    private let mirageSun = DirectionalLight()
    private let mirageFill = PointLight()
    private let mirageFillOpposite = DirectionalLight()
    private let mirageSky = DirectionalLight()
    private let mirageBounce = DirectionalLight()
    private var mirageMarker: ModelEntity?
    private var mirageGrenade: ModelEntity?
    private var grenadeStart = SIMD3<Float>(repeating: 0)
    private var grenadeEnd = SIMD3<Float>(repeating: 0)
    private var grenadeAge: Float = 0
    private var grenadeDuration: Float = 0.8
    private var grenadeArc: Float = 0.45
    private var mirageCamPosition = SIMD3<Float>(repeating: 0)
    private var mirageDurationClock: Float = 0
    private var mirageCooldownClock: Float = 0
    private var lastPublishedDuration: Int = -1
    private var lastPublishedCooldown: Int = -1
    private var mirageSettleTimer: Float = 0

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
    private var sessionPaused = true
    private var wantsSessionRunning = false
    private var pendingPlayAfterLoad = false
    private var sessionRetryCount = 0

    private let worldMapFileName = "saved_world_map.arworldmap"

    var cameraPosition: SIMD3<Float> { GameMath.position(of: cameraTransform) }

    override init() {
        arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        super.init()
        arView.session.delegate = self
        arView.session.delegateQueue = .main
        arView.renderOptions.insert(.disableMotionBlur)
        arView.scene.addAnchor(meshVisualRoot)
        arView.scene.addAnchor(savedMeshVisualRoot)
        arView.scene.addAnchor(botAnchor)
        botAnchor.addChild(bot.root)
        arView.scene.addAnchor(mirageAnchor)
        mirageAnchor.addChild(mirage.root)
        arView.scene.addAnchor(duckAnchor)
        duckAnchor.addChild(ducks.root)
        arView.scene.addAnchor(markerAnchor)
        windows.attach(to: arView.scene)
        arView.automaticallyConfigureSession = false
        arView.cameraMode = .ar
        arView.environment.background = .cameraFeed()
        setupMirageCameraRig()

        ballistics = BallisticsSystem(arView: arView)
        ballistics.isBotEntity = { [weak self] e in self?.bot.contains(e) ?? false }
        ballistics.isTargetEntity = { [weak self] e in self?.ducks.contains(e) ?? false }
        ballistics.targetSphereHit = { [weak self] a, b in
            guard let self = self, self.playMode.isHuntMode else { return nil }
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
            if self.mirage.isActive {
                return self.mirage.position + SIMD3<Float>(0, 0.10, 0)
            }
            return self.cameraPosition
        }
        ballistics.shouldPassThroughWorldHit = { [weak self] point in
            self?.shotPassesThroughWindow(at: point) ?? false
        }
        savedMeshCollider.shouldPassThroughHit = { [weak self] point in
            self?.shotPassesThroughWindow(at: point) ?? false
        }

        bot.lineOfSight = { [weak self] a, b in self?.ballistics.hasLineOfSight(from: a, to: b) ?? false }
        bot.muzzleLineOfSight = { [weak self] muzzle, player in
            self?.muzzleHasClearShot(from: muzzle, to: player) ?? false
        }
        bot.surfaceBelow = { [weak self] p in self?.surfaceBelowFallback(p) }
        bot.candidatePoints = { [weak self] in self?.floorCandidates() ?? [] }
        bot.fireBB = { [weak self] origin, dir, weapon in self?.botFired(origin: origin, dir: dir, weapon: weapon) }
        bot.onReloadSound = { [weak self] in self?.sound.play(.reload, volume: 0.5) }
        bot.onRespawn = { [weak self] in self?.respawnBot() }
        bot.setHeight(GameSettings.defaultToyHeight)

        mirage.surfaceBelow = { [weak self] p in self?.surfaceBelowFallback(p, up: 0.12, depth: 1.6) }
        mirage.lineOfSight = { [weak self] a, b in self?.lineOfSightFallback(from: a, to: b) ?? true }
        mirage.wallProbe = { [weak self] origin, direction, length in
            self?.wallHitFallback(origin: origin, direction: direction, length: length)
        }

        ducks.candidatePoints = { [weak self] in self?.floorCandidates() ?? [] }
        ducks.surfaceBelow = { [weak self] p in self?.surfaceBelowFallback(p, up: 0.4, depth: 3.0) }
        ducks.ceilingAbove = { [weak self] p in self?.ceilingAboveFallback(p) }
        ducks.lineOfSight = { [weak self] a, b in self?.lineOfSightFallback(from: a, to: b) ?? true }
        ducks.worldHit = { [weak self] origin, direction, length in
            self?.duckWorldHit(origin: origin, direction: direction, length: length)
        }
        ducks.wallSpotsProvider = { [weak self] in self?.duckWallSpots() ?? [] }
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
        settings.$invertRightStick.sink { [weak self] invert in self?.mirage.invertRightStick = invert }.store(in: &settingsSubs)
        settings.$duckScale.sink { [weak self] scale in
            guard let self = self else { return }
            self.ducks.applyTuning(scale: scale, fov: self.settings.fieldOfView)
        }.store(in: &settingsSubs)
        settings.$fieldOfView.sink { [weak self] fov in
            guard let self = self else { return }
            self.applyFieldOfView(fov)
            self.ducks.applyTuning(scale: self.settings.duckScale, fov: fov)
        }.store(in: &settingsSubs)
        settings.$rangeFeel.sink { [weak self] feel in
            self?.ballistics.rangeFeelMeters = GameSettings.snappedRangeFeel(feel)
        }.store(in: &settingsSubs)
        settings.$windowsEnabled.sink { [weak self] enabled in
            self?.applyWindowSettings(enabled: enabled)
        }.store(in: &settingsSubs)
        settings.$windowCount.sink { [weak self] count in
            self?.applyWindowCount(count)
        }.store(in: &settingsSubs)
        settings.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &settingsSubs)
        settings.$rules.sink { [weak self] _ in
            guard let self = self else { return }
            self.playerHits = 0
            self.botHits = 0
        }.store(in: &settingsSubs)

        refreshSavedMapFlag()
        mirage.invertRightStick = settings.invertRightStick
        ducks.applyTuning(scale: settings.duckScale, fov: settings.fieldOfView)
        ballistics.rangeFeelMeters = GameSettings.snappedRangeFeel(settings.rangeFeel)
        applyWindowSettings(enabled: settings.windowsEnabled)
        applyFieldOfView(settings.fieldOfView)
        playerWeapon = .bow
        ammo = WeaponKind.bow.magazineSize
        coop.attach(engine: self)
        coop.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &settingsSubs)
    }

    var roomIsSynced: Bool {
        !relocalizing && trackingText == "Tracking"
    }

    func flashCallout(_ text: String) {
        showCallout(text)
    }

    // MARK: - Session

    func start() {
        refreshSavedMapFlag()
        wantsSessionRunning = true
        if mirageThirdPerson {
            attachMirageCameraRig()
        } else {
            restoreLiveARCamera()
        }
        let shouldReset = !sessionStarted
        runSession(reset: shouldReset, worldMap: shouldReset ? nil : loadedWorldMap)
        sessionStarted = true
        sound.start()
        if phase == .mainMenu {
            statusText = lidarAvailable ? "Scan a room or hallway" : "No LiDAR — using detected planes"
        }
    }

    func pause() {
        wantsSessionRunning = false
        arView.session.pause()
        sessionPaused = true
        triggerDown = false
        bowDrawing = false
        bowDrawProgress = 0
        moveStick = .zero
        lookStick = .zero
    }

    func viewportDidAttach() {
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if wantsSessionRunning {
            start()
        } else {
            restoreLiveARCameraIfIdle()
        }
    }

    func viewportDidLayout() {
        if mirageThirdPerson {
            if arView.cameraMode != .nonAR || mirageCamera.parent == nil {
                enterMirageThirdPerson()
            }
            return
        }
        restoreLiveARCameraIfIdle()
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
        sessionPaused = false
        sessionRetryCount = 0

        var opts: ARView.Environment.SceneUnderstanding.Options = []
        opts.insert(.occlusion)
        opts.insert(.physics)
        opts.insert(.collision)
        opts.insert(.receivesLighting)
        arView.environment.sceneUnderstanding.options = opts
        if mirageThirdPerson {
            attachMirageCameraRig()
            arView.cameraMode = .nonAR
            arView.environment.background = .color(Self.mirageBackdrop)
        } else {
            restoreLiveARCamera()
        }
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
        clearMirageRuntime(startCooldown: false)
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
        coverageDirty = true
        refreshScanCoverage()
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
        refreshAutoWindowsIfNeeded(force: true)
        if coop.isHost {
            coop.broadcastWindows(windows.snapshot())
        }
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
                let meshFile = SavedRoomMeshStore.capture(from: Array(self.meshAnchorRefs.values))
                if meshFile.chunks.isEmpty && self.savedMeshCollider.isEmpty {
                    self.savedMapAvailable = true
                    self.mapStatusText = "Saved tracking map — keep scanning for a solid mesh"
                    self.showCallout("MAP SAVED — MESH STILL THIN")
                } else {
                    let toSave = meshFile.chunks.isEmpty
                        ? SavedRoomMeshFile(
                            version: SavedRoomMeshStore.currentVersion,
                            savedAt: Date().timeIntervalSince1970,
                            chunks: self.savedMeshCollider.chunks
                        )
                        : meshFile
                    try SavedRoomMeshStore.save(toSave)
                    self.savedMeshCollider.replace(with: toSave)
                    self.savedMapAvailable = true
                    self.savedMeshAvailable = true
                    self.mapStatusText = self.scanReadyToSave ? "Saved solid room scan" : "Saved map + mesh"
                    self.showCallout(self.scanReadyToSave ? "GOOD SCAN SAVED" : "MAP + MESH SAVED")
                }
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
            verticalPlanes.removeAll()
            meshFloorPoints.removeAll()
            meshAnchorRefs.removeAll()
            for (_, v) in meshVisuals { v.removeFromParent() }
            meshVisuals.removeAll()
            meshAnchorCount = 0
            floorCount = 0
            restoreSavedRoomMesh()
            runSession(reset: false, worldMap: map)
            pendingPlayAfterLoad = false
            mapReady = false
            showCallout(savedMeshAvailable ? "MAP + MESH LOADED" : "MAP LOADED")
            sound.tap()
        } catch {
            mapStatusText = "Load failed"
            showCallout("LOAD FAILED")
        }
    }

    /// Capture the live room for co-op joiners. Does not write Save Map files.
    func exportSharedRoom(completion: @escaping (Data?, Data?) -> Void) {
        let liveAnchors = Array(meshAnchorRefs.values)
        let savedMapURL = worldMapURL()
        arView.session.getCurrentWorldMap { worldMap, _ in
            DispatchQueue.global(qos: .userInitiated).async {
                var mapData: Data? = nil
                if let worldMap {
                    mapData = try? NSKeyedArchiver.archivedData(withRootObject: worldMap, requiringSecureCoding: true)
                } else if let saved = try? Data(contentsOf: savedMapURL) {
                    mapData = saved
                }
                var meshData: Data? = nil
                if SavedRoomMeshStore.exists(), let savedMesh = try? Data(contentsOf: SavedRoomMeshStore.fileURL()) {
                    meshData = savedMesh
                } else {
                    let live = SavedRoomMeshStore.capture(from: liveAnchors)
                    if !live.chunks.isEmpty {
                        meshData = try? JSONEncoder().encode(live)
                    }
                }
                DispatchQueue.main.async {
                    completion(mapData, meshData)
                }
            }
        }
    }

    /// Apply a host world map / mesh without touching the local Save / Load Map files.
    func applySharedRoom(mapData: Data, meshData: Data?) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: mapData) else {
                DispatchQueue.main.async { self?.showCallout("ROOM MAP FAILED") }
                return
            }
            let meshFile = meshData.flatMap { try? JSONDecoder().decode(SavedRoomMeshFile.self, from: $0) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loadedWorldMap = map
                self.planePoints.removeAll()
                self.verticalPlanes.removeAll()
                self.meshFloorPoints.removeAll()
                self.meshAnchorRefs.removeAll()
                for (_, v) in self.meshVisuals { v.removeFromParent() }
                self.meshVisuals.removeAll()
                self.meshAnchorCount = 0
                self.floorCount = 0
                if let meshFile {
                    self.applyIncomingRoomMesh(meshFile)
                }
                self.runSession(reset: false, worldMap: map)
                self.mapReady = false
                self.showCallout("LOOK AROUND TO SYNC")
            }
        }
    }

    private func applyIncomingRoomMesh(_ file: SavedRoomMeshFile) {
        clearSavedMeshVisuals()
        savedMeshCollider.replace(with: file)
        savedMeshAvailable = !file.chunks.isEmpty
        restoredSavedMesh = savedMeshAvailable
        scanRawTriangleCount = file.rawTriangleCount ?? file.triangleCount
        scanBakedTriangleCount = file.bakedTriangleCount ?? file.triangleCount
        rebuildSavedMeshVisuals()
        coverageDirty = true
        lastCoverageElapsed = -1
        refreshScanCoverage()
    }

    func beginCoopMatch(mode: PlayMode, replica: Bool) {
        selectedMode = mode
        settings.playMode = mode
        playMode = mode
        phase = .playing
        resetMatch()
        bot.remove()
        botPlaced = false
        if replica {
            ducks.startReplica(kind: mode == .geckos ? .geckos : .ducks)
        } else {
            ducks.start(kind: mode == .geckos ? .geckos : .ducks)
            ducks.setCoopRoundMode(true)
        }
        wave = ducks.wave
        statusText = replica ? "Look around to sync the room" : (mode == .geckos ? "Geckos incoming" : "Ducks incoming")
    }

    func endCoopMatch(returnToMenu: Bool) {
        ducks.setCoopRoundMode(false)
        if returnToMenu {
            openMainMenu()
        }
    }

    func huntSnapshot() -> HuntNetSnapshot {
        ducks.snapshot()
    }

    func applyHuntSnapshot(_ snap: HuntNetSnapshot, dt: Float) {
        ducks.applyReplicaSnapshot(snap)
        if dt > 0 {
            ducks.update(dt: dt, playerPosition: cameraPosition)
        }
        wave = ducks.wave
        kills = ducks.score
        playerScore = ducks.score
    }

    @discardableResult
    func confirmHuntHit(targetID: Int) -> Bool {
        let popped = ducks.applyHit(id: targetID)
        kills = ducks.score
        duckStreak = ducks.streak
        wave = ducks.wave
        playerScore = ducks.score
        return popped
    }

    func markCoopRoundOver() {
        roundOver = true
        statusText = "Round clear"
        showCallout("ROUND CLEAR")
    }

    private func worldMapURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return docs.appendingPathComponent(worldMapFileName)
    }

    private func refreshSavedMapFlag() {
        savedMapAvailable = FileManager.default.fileExists(atPath: worldMapURL().path)
        savedMeshAvailable = SavedRoomMeshStore.exists()
        if savedMapAvailable {
            if mapStatusText == "No saved map" {
                mapStatusText = savedMeshAvailable ? "Saved room scan available" : "Saved map available"
            }
        } else {
            mapStatusText = "No saved map"
        }
    }

    private func unlockPlayIfScanHasMesh() {
        let scanned = meshAnchorCount >= ScanRange.readyMeshAnchors || (floorCount >= 2 && meshAnchorCount >= 2)
        if scanned && !mapReady { mapReady = true }
    }

    private func refreshMapReady() {
        refreshScanCoverage()
        let scanned = meshAnchorCount >= ScanRange.readyMeshAnchors || (floorCount >= 2 && meshAnchorCount >= 2) || scanReadyToSave
        let loadedOK = loadedWorldMap != nil && !relocalizing && trackingText == "Tracking"
        let restoredOK = restoredSavedMesh && savedMeshCollider.triangleCount >= 1200
        let ready = scanned || loadedOK || restoredOK
        if mapReady != ready { mapReady = ready }
        if savedMapAvailable && mapStatusText != "Saved map ready" && mapStatusText != "Saved solid room scan" && mapStatusText != "Saved map + mesh" && mapStatusText != "Loaded map — look around to relocalize" && !relocalizing {
            mapStatusText = savedMeshAvailable ? "Saved room scan available" : "Saved map available"
        }
    }

    private func refreshScanCoverage() {
        // Build 7 coverage is lightweight, but still skip it during live gameplay.
        guard phase != .playing else { return }
        guard coverageDirty else { return }
        if lastCoverageElapsed >= 0 && elapsed - lastCoverageElapsed < 0.35 { return }
        coverageDirty = false
        lastCoverageElapsed = elapsed
        let mapped = mappingText == "Mapped"
        let coverage: RoomScanCoverage
        if !meshAnchorRefs.isEmpty {
            coverage = SavedRoomMeshStore.coverage(from: Array(meshAnchorRefs.values), mappingMapped: mapped)
        } else if !savedMeshCollider.isEmpty {
            coverage = SavedRoomMeshStore.coverage(from: savedMeshCollider.chunks, mappingMapped: mapped)
        } else {
            coverage = RoomScanCoverage()
        }
        if scanTriangleCount != coverage.triangleCount { scanTriangleCount = coverage.triangleCount }
        if scanRawTriangleCount != coverage.rawTriangleCount { scanRawTriangleCount = coverage.rawTriangleCount }
        if scanBakedTriangleCount != coverage.bakedTriangleCount { scanBakedTriangleCount = coverage.bakedTriangleCount }
        if scanFloorPercent != coverage.floorPercent { scanFloorPercent = coverage.floorPercent }
        if scanWallPercent != coverage.wallPercent { scanWallPercent = coverage.wallPercent }
        if scanOverallPercent != coverage.overallPercent { scanOverallPercent = coverage.overallPercent }
        if scanReadinessPercent != coverage.readinessPercent { scanReadinessPercent = coverage.readinessPercent }
        if scanReadyToSave != coverage.readyToSave { scanReadyToSave = coverage.readyToSave }
        if scanCoverageText != coverage.summary { scanCoverageText = coverage.summary }
    }

    private func restoreSavedRoomMesh() {
        clearSavedMeshVisuals()
        savedMeshCollider.clear()
        restoredSavedMesh = false
        guard SavedRoomMeshStore.exists() else {
            savedMeshAvailable = false
            return
        }
        do {
            let file = try SavedRoomMeshStore.load()
            savedMeshCollider.replace(with: file)
            savedMeshAvailable = !file.chunks.isEmpty
            restoredSavedMesh = savedMeshAvailable
            scanRawTriangleCount = file.rawTriangleCount ?? file.triangleCount
            scanBakedTriangleCount = file.bakedTriangleCount ?? file.triangleCount
            rebuildSavedMeshVisuals()
            coverageDirty = true
            lastCoverageElapsed = -1
            refreshScanCoverage()
        } catch {
            savedMeshAvailable = false
            restoredSavedMesh = false
        }
    }

    private func clearSavedMeshVisuals() {
        for (_, v) in savedMeshVisuals { v.removeFromParent() }
        savedMeshVisuals.removeAll()
    }

    private func rebuildSavedMeshVisuals() {
        let show = meshMode == .subtle || mirageThirdPerson || restoredSavedMesh
        for chunk in savedMeshCollider.chunks {
            guard let resource = SavedRoomMeshStore.makeMesh(from: chunk) else { continue }
            let materials = meshMaterials()
            let model: ModelEntity
            if let existing = savedMeshVisuals[chunk.identifier] {
                model = existing
                model.model = ModelComponent(mesh: resource, materials: materials)
            } else {
                model = ModelEntity(mesh: resource, materials: materials)
                model.name = "saved-mirage-room"
                savedMeshVisualRoot.addChild(model)
                savedMeshVisuals[chunk.identifier] = model
            }
            model.transform = Transform(matrix: chunk.matrix)
            model.isEnabled = show
        }
    }

    private func meshMaterials() -> [RealityKit.Material] {
        if mirageThirdPerson {
            var lit = PhysicallyBasedMaterial()
            lit.baseColor = .init(tint: UIColor(red: 0.55, green: 0.98, blue: 0.90, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.58)
            lit.metallic = .init(floatLiteral: 0.04)
            lit.emissiveColor = .init(color: UIColor(red: 0.18, green: 0.62, blue: 0.55, alpha: 1))
            lit.emissiveIntensity = 0.85
            lit.faceCulling = .none
            return [lit]
        } else {
            var material = UnlitMaterial(color: UIColor(red: 0.2, green: 0.95, blue: 0.85, alpha: 1))
            material.blending = .transparent(opacity: .init(floatLiteral: 0.16))
            return [material]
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
        let showSubtle = meshMode == .subtle || mirageThirdPerson || restoredSavedMesh
        for (_, e) in meshVisuals { e.isEnabled = showSubtle }
        for (_, e) in savedMeshVisuals { e.isEnabled = showSubtle }
        if showSubtle {
            for (id, anchor) in meshAnchorRefs where meshVisuals[id] == nil {
                rebuildMeshVisual(anchor)
            }
            if restoredSavedMesh {
                rebuildSavedMeshVisuals()
            }
        }
        if mirageThirdPerson {
            arView.debugOptions.insert(.showSceneUnderstanding)
        }
    }

    // MARK: - ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        cameraTransform = frame.camera.transform
        let previousMapping = mappingText
        switch frame.worldMappingStatus {
        case .notAvailable: mappingText = "Not mapped"
        case .limited: mappingText = "Limited map"
        case .extending: mappingText = "Extending map"
        case .mapped: mappingText = "Mapped"
        @unknown default: mappingText = "Mapping"
        }
        if mappingText != previousMapping { coverageDirty = true }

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
            verticalPlanes.removeValue(forKey: a.identifier)
            meshFloorPoints.removeValue(forKey: a.identifier)
            meshAnchorRefs.removeValue(forKey: a.identifier)
            if let v = meshVisuals.removeValue(forKey: a.identifier) { v.removeFromParent() }
        }
        floorCount = planePoints.count
        meshAnchorCount = meshAnchorRefs.count
        coverageDirty = true
        unlockPlayIfScanHasMesh()
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        trackingText = "AR error"
        sessionPaused = true
        guard wantsSessionRunning, sessionRetryCount < 3 else { return }
        sessionRetryCount += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, self.wantsSessionRunning else { return }
            self.runSession(reset: false, worldMap: self.loadedWorldMap)
        }
        _ = error
    }

    func sessionWasInterrupted(_ session: ARSession) {
        sessionPaused = true
        trackingText = "Camera interrupted"
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        guard wantsSessionRunning else { return }
        runSession(reset: false, worldMap: loadedWorldMap)
    }

    private func handleAnchors(_ anchors: [ARAnchor]) {
        for a in anchors {
            if let plane = a as? ARPlaneAnchor {
                if plane.alignment == .horizontal {
                    planePoints[plane.identifier] = samplePlane(plane)
                } else if plane.alignment == .vertical {
                    verticalPlanes[plane.identifier] = plane
                }
            } else if let mesh = a as? ARMeshAnchor {
                meshAnchorRefs[mesh.identifier] = mesh
                meshFloorPoints[mesh.identifier] = sampleMeshFloor(mesh)
                if meshMode == .subtle || mirageThirdPerson || restoredSavedMesh { rebuildMeshVisual(mesh) }
            }
        }
        floorCount = planePoints.count
        meshAnchorCount = meshAnchorRefs.count
        coverageDirty = true
        unlockPlayIfScanHasMesh()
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
        let materials = meshMaterials()
        let model: ModelEntity
        if let existing = meshVisuals[mesh.identifier] {
            model = existing
            model.model = ModelComponent(mesh: resource, materials: materials)
        } else {
            model = ModelEntity(mesh: resource, materials: materials)
            model.name = "mirage-room"
            meshVisualRoot.addChild(model)
            meshVisuals[mesh.identifier] = model
        }
        model.transform = Transform(matrix: mesh.transform)
        model.isEnabled = meshMode == .subtle || mirageThirdPerson || restoredSavedMesh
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
        if mirage.isActive || mirageGrenadeInFlight { return }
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
        if mirage.isActive || mirageGrenadeInFlight {
            triggerDown = false
            bowDrawing = false
            bowDrawProgress = 0
            return
        }
        triggerDown = false
        if bowDrawing {
            fireBow(fromMirage: false)
        }
        bowDrawing = false
        bowDrawProgress = 0
    }

    func cancelBowDraw() {
        triggerDown = false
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
        throwMirageGrenade()
    }

    func throwMirageGrenade() {
        guard phase == .playing, selectedMode.supportsMirageGrenade else { return }
        guard !hudPaused, !mirage.isActive, !mirageGrenadeInFlight else { return }
        if mirageCooldownClock > 0.05 {
            showCallout("MIRAGE COOLDOWN")
            return
        }
        guard let landing = resolveGrenadeLanding() else {
            showCallout("AIM AT THE FLOOR")
            return
        }
        cancelBowDraw()
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cameraTransform)
        grenadeStart = origin + forward * 0.18 - SIMD3<Float>(0, 0.06, 0)
        grenadeEnd = landing
        let dist = simd_distance(grenadeStart, grenadeEnd)
        grenadeDuration = GameMath.clamp(dist / 4.8, 0.48, 1.15)
        grenadeArc = max(0.32, dist * 0.20)
        grenadeAge = 0
        spawnGrenadeVisual(at: grenadeStart)
        mirageGrenadeInFlight = true
        showCallout("MIRAGE GRENADE")
        sound.play(.mirageToss)
        sound.tap()
    }

    func recallMirage() {
        recallMirage(reason: "MIRAGE RECALLED", startCooldown: true)
    }

    func mirageJump() {
        guard mirage.isActive else { return }
        mirage.queueJump()
        sound.tap()
    }

    func mirageShoot() {
        guard mirage.isActive, mirage.canStopFire else { return }
        fireBow(fromMirage: true, forcedDraw: 0.96)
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
        fireCooldown = fromMirage ? 0.20 : playerWeapon.fireInterval
        ammo -= 1
        let shot = fromMirage ? mirageAimShot() : aimShot()
        ballistics.fireArrow(from: shot.muzzle, direction: shot.dir, draw: draw, mirageSkillShot: fromMirage)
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
        let camMatrix = mirageCamera.transformMatrix(relativeTo: nil)
        let camPos = GameMath.position(of: camMatrix)
        let camForward = GameMath.cameraForward(camMatrix)
        var aimPoint = camPos + camForward * ScanRange.aimCast
        if let hit = mirageCrosshairHit(origin: camPos + camForward * 0.04, direction: camForward, length: ScanRange.aimCast) {
            aimPoint = hit
        } else if let saved = savedMeshCollider.nearestHit(origin: camPos + camForward * 0.04, direction: camForward, length: ScanRange.aimCast) {
            aimPoint = saved.point
        }
        let dir = GameMath.safeNormalize(aimPoint - muzzle, fallback: camForward)
        return (muzzle, dir)
    }

    private func mirageCrosshairHit(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float) -> SIMD3<Float>? {
        guard GameMath.isFinite(origin), length > 0 else { return nil }
        let dir = GameMath.safeNormalize(direction)
        var cursor = origin
        var remaining = length
        for _ in 0..<6 {
            let hits = arView.scene.raycast(origin: cursor, direction: dir, length: remaining,
                                            query: .all, mask: .all, relativeTo: nil)
            var bestDistance = remaining
            var bestPoint: SIMD3<Float>? = nil
            for hit in hits {
                if shouldSkipMirageAimEntity(hit.entity) { continue }
                guard hit.distance.isFinite, hit.distance >= 0.02, hit.distance < bestDistance else { continue }
                bestDistance = hit.distance
                bestPoint = hit.position
            }
            guard let point = bestPoint else { return nil }
            if shotPassesThroughWindow(at: point) {
                let advance = bestDistance + 0.035
                remaining -= advance
                cursor = point + dir * 0.035
                if remaining <= 0.02 { return nil }
                continue
            }
            return point
        }
        return nil
    }

    private func shouldSkipMirageAimEntity(_ entity: Entity) -> Bool {
        var current: Entity? = entity
        while let node = current {
            if node === mirage.root { return true }
            if node.name == "fx" || node.name == "mirage-marker" || node.name == "mirage-grenade" || node.name == "mirage-room-edge" || node.name == "arrow" || node.name == "splatter" || node.name == "shoot-window" { return true }
            current = node.parent
        }
        return false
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
            throwMirageGrenade()
        case .duckHunt:
            bot.remove()
            botPlaced = false
            ducks.start(kind: .ducks)
            wave = ducks.wave
            statusText = "Ducks incoming"
        case .geckos:
            bot.remove()
            botPlaced = false
            ducks.start(kind: .geckos)
            wave = ducks.wave
            statusText = "Geckos incoming"
        }
    }

    private func stopGameplay() {
        ballistics.clearAll()
        bot.remove()
        botPlaced = false
        clearMirageRuntime(startCooldown: false)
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
        let face = mirage.isActive ? mirage.position : origin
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
            let face = mirage.isActive ? mirage.position : cameraPosition
            bot.place(at: b + SIMD3<Float>(0, 0.005, 0), facing: face)
            botPlaced = true
            statusText = selectedMode == .sniper ? "Sniper hiding" : "Bot deployed"
        }
    }

    private func respawnBot() {
        let cam = mirage.isActive ? mirage.position : cameraPosition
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
        clearMirageRuntime(startCooldown: false)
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
            if mirage.isActive || mirageGrenadeInFlight {
                recallMirage(reason: "MATCH OVER", startCooldown: true)
            }
        }
    }

    private func handleDuckHit(entity: Entity, bounces: Int, damage: Int) {
        guard playMode.isHuntMode else { return }
        _ = damage
        if coop.isMatchLive, let tid = ducks.targetID(for: entity) {
            coop.claimHit(targetID: tid)
            sound.hitConfirm()
            hitmarker = bounces >= 1 ? .ricochet : .hit
            hitmarkerTimer = 0.35
            return
        }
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
            if popped {
                let gecko = entity.name == "gecko-hitbox" || entity.name == "gecko" || entity.parent?.name == "gecko"
                if duckStreak >= 3 {
                    showCallout("STREAK ×\(duckStreak)")
                } else {
                    showCallout(gecko ? "GECKO!" : "QUACK!")
                }
            }
        }
        hitmarkerTimer = 0.35
    }

    private func handlePlayerHit() {
        if playMode.isHuntMode { return }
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
            if mirage.isActive || mirageGrenadeInFlight {
                recallMirage(reason: "MIRAGE DOWN", startCooldown: true)
            }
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
        if playMode.isHuntMode {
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
        if bowDrawing && playerWeapon.isBow && phase == .playing && !mirage.isActive && !mirageGrenadeInFlight {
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
                    autoPlaceBotIfNeeded(preferNear: mirage.isActive ? mirage.position : nil)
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

            if !hudPaused {
                updateGrenadeFlight(dt: dt)
                updateMirageTimers(dt: dt)
            }

            let threat: SIMD3<Float>
            if mirage.isActive {
                threat = mirage.position + SIMD3<Float>(0, 0.10, 0)
            } else {
                threat = cameraPosition
            }

            if !hudPaused && selectedMode.usesBot && botPlaced && !roundOver {
                bot.update(dt: dt, playerPosition: threat)
            }

            if !hudPaused && mirage.isActive {
                mirage.update(dt: dt, move: moveStick, look: lookStick)
                updateMirageCamera(dt: dt)
                updateMirageStopFire(dt: dt)
            } else {
                mirageSettleTimer = 0
            }

            if !hudPaused && playMode.isHuntMode {
                let duckFocus = mirage.isActive ? mirage.position : cameraPosition
                if coop.replicaHunt {
                    ducks.update(dt: dt, playerPosition: duckFocus)
                } else {
                    ducks.update(dt: dt, playerPosition: duckFocus)
                }
                if wave != ducks.wave { wave = ducks.wave }
                if kills != ducks.score { kills = ducks.score }
                if duckStreak != ducks.streak { duckStreak = ducks.streak }
                playerScore = ducks.score
            }
        } else {
            updateMirageTimers(dt: dt)
        }

        let radius: Float = mirage.isActive ? 0.08 : 0.26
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
            mirage.invertRightStick = settings.invertRightStick
            applyFieldOfView(settings.fieldOfView)
            ducks.applyTuning(scale: settings.duckScale, fov: settings.fieldOfView)
            refreshAutoWindowsIfNeeded()
            if mirageThirdPerson {
                if mirageCamera.parent == nil || arView.cameraMode != .nonAR {
                    enterMirageThirdPerson()
                }
            } else {
                restoreLiveARCameraIfIdle()
            }
        }
        if coop.isActive {
            coop.tick(dt: dt, camera: cameraTransform, roomSynced: roomIsSynced)
        }
        _ = sessionStarted
        _ = pendingPlayAfterLoad
        _ = triggerDown
    }

    // MARK: - Mirage grenade, camera, timers

    private static let mirageBackdrop = UIColor(red: 0.12, green: 0.16, blue: 0.20, alpha: 1)

    private func applyFieldOfView(_ fov: Float) {
        let clamped = GameMath.clamp(fov, GameSettings.minFOV, GameSettings.maxFOV)
        mirageCamera.camera.fieldOfViewInDegrees = clamped
    }

    private func setupMirageCameraRig() {
        applyFieldOfView(settings.fieldOfView)
        mirageSun.light.intensity = 16500
        mirageSun.light.color = UIColor(red: 1.0, green: 0.96, blue: 0.90, alpha: 1)
        mirageSun.shadow = .init()
        mirageSun.shadow?.maximumDistance = 12
        mirageSun.shadow?.depthBias = 1.2
        mirageFill.light.intensity = 6200
        mirageFill.light.attenuationRadius = 16
        mirageFill.light.color = UIColor(red: 0.78, green: 0.90, blue: 1.0, alpha: 1)
        mirageFillOpposite.light.intensity = 4200
        mirageFillOpposite.light.color = UIColor(red: 0.72, green: 0.80, blue: 0.98, alpha: 1)
        mirageSky.light.intensity = 7800
        mirageSky.light.color = UIColor(red: 0.70, green: 0.82, blue: 1.0, alpha: 1)
        mirageBounce.light.intensity = 3600
        mirageBounce.light.color = UIColor(red: 1.0, green: 0.78, blue: 0.52, alpha: 1)
        // Keep the virtual camera out of the AR scene until 3rd-person Mirage.
        // A PerspectiveCamera left in an ARView scene can replace the live camera feed.
        mirageCamAnchor.addChild(mirageSun)
        mirageCamAnchor.addChild(mirageFill)
        mirageCamAnchor.addChild(mirageFillOpposite)
        mirageCamAnchor.addChild(mirageSky)
        mirageCamAnchor.addChild(mirageBounce)
        mirageCamAnchor.isEnabled = false
        arView.scene.addAnchor(mirageCamAnchor)
        mirageSun.look(at: SIMD3<Float>(0, 0, 0), from: SIMD3<Float>(0.6, 1.8, 0.4), relativeTo: nil)
        mirageFillOpposite.look(at: SIMD3<Float>(0, 0, 0), from: SIMD3<Float>(-0.7, 1.1, -0.5), relativeTo: nil)
        mirageSky.look(at: SIMD3<Float>(0, 0, 0), from: SIMD3<Float>(0.1, 2.4, 0.1), relativeTo: nil)
        mirageBounce.look(at: SIMD3<Float>(0, 1.2, 0), from: SIMD3<Float>(0.0, -0.4, 0.2), relativeTo: nil)
    }

    private func attachMirageCameraRig() {
        if mirageCamera.parent !== mirageCamAnchor {
            mirageCamera.removeFromParent()
            mirageCamAnchor.addChild(mirageCamera)
        }
        mirageCamera.isEnabled = true
        mirageCamAnchor.isEnabled = true
        mirageSun.isEnabled = true
        mirageFill.isEnabled = true
        mirageFillOpposite.isEnabled = true
        mirageSky.isEnabled = true
        mirageBounce.isEnabled = true
    }

    private func detachMirageCameraRig() {
        mirageCamera.removeFromParent()
        mirageCamera.isEnabled = false
        mirageCamAnchor.isEnabled = false
        mirageSun.isEnabled = false
        mirageFill.isEnabled = false
        mirageFillOpposite.isEnabled = false
        mirageSky.isEnabled = false
        mirageBounce.isEnabled = false
    }

    private func restoreLiveARCamera() {
        detachMirageCameraRig()
        mirageThirdPerson = false
        arView.cameraMode = .ar
        arView.environment.background = .cameraFeed()
    }

    private func restoreLiveARCameraIfIdle() {
        guard !mirageThirdPerson else { return }
        if mirageCamera.parent != nil || arView.cameraMode != .ar {
            restoreLiveARCamera()
            applyMeshMode()
        }
    }

    private func resolveGrenadeLanding() -> SIMD3<Float>? {
        let origin = cameraPosition
        let forward = GameMath.cameraForward(cameraTransform)
        var dir = SIMD3<Float>(forward.x, min(forward.y, Float(-0.18)), forward.z)
        dir = GameMath.safeNormalize(dir, fallback: SIMD3<Float>(0, -0.4, -1))
        var spot: SIMD3<Float>? = nil
        if let hit = nearestWorldHitFallback(origin: origin + forward * 0.05, direction: dir, length: ScanRange.hallway) {
            spot = hit
        } else if let hit = nearestWorldHitFallback(origin: origin + forward * 0.05, direction: forward, length: ScanRange.hallway) {
            spot = hit
        } else {
            let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
            if center != .zero {
                let results = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
                if let r = results.first { spot = GameMath.position(of: r.worldTransform) }
            }
        }
        if spot == nil {
            let guess = origin + SIMD3<Float>(forward.x, 0, forward.z) * 2.4
            spot = surfaceBelowFallback(guess + SIMD3<Float>(0, 0.4, 0), up: 0.6, depth: 4.0)
        }
        guard var p = spot, GameMath.isFinite(p) else { return nil }
        if let below = surfaceBelowFallback(p + SIMD3<Float>(0, 0.08, 0), up: 0.25, depth: 3.2) {
            p = below
        }
        return p
    }

    private func spawnGrenadeVisual(at p: SIMD3<Float>) {
        mirageGrenade?.removeFromParent()
        let root = ModelEntity(mesh: .generateSphere(radius: 0.028), materials: [UnlitMaterial(color: Palette.mirageGlow)])
        root.name = "mirage-grenade"
        var glowMat = UnlitMaterial(color: Palette.mirageGlow)
        glowMat.blending = .transparent(opacity: .init(floatLiteral: 0.28))
        let glow = ModelEntity(mesh: .generateSphere(radius: 0.055), materials: [glowMat])
        glow.name = "mirage-grenade"
        root.addChild(glow)
        root.position = p
        markerAnchor.addChild(root)
        mirageGrenade = root
    }

    private func updateGrenadeFlight(dt: Float) {
        guard mirageGrenadeInFlight else { return }
        grenadeAge += dt
        let u = GameMath.clamp(grenadeAge / max(0.05, grenadeDuration), 0, 1)
        var p = grenadeStart + (grenadeEnd - grenadeStart) * u
        p.y += 4 * grenadeArc * u * (1 - u)
        mirageGrenade?.position = p
        if u < 1 {
            if let hit = nearestWorldHitFallback(origin: p + SIMD3<Float>(0, 0.04, 0), direction: SIMD3<Float>(0, -1, 0), length: 0.08),
               grenadeAge > 0.18 {
                landMirageGrenade(at: hit)
            }
            return
        }
        landMirageGrenade(at: grenadeEnd)
    }

    private func landMirageGrenade(at raw: SIMD3<Float>) {
        var p = raw
        if let below = surfaceBelowFallback(p + SIMD3<Float>(0, 0.08, 0), up: 0.2, depth: 3.0) {
            p = below
        }
        mirageGrenadeInFlight = false
        mirageGrenade?.removeFromParent()
        mirageGrenade = nil
        placeMirageMarker(at: p)
        mirage.setHeight(GameSettings.mirageHeight)
        let face = cameraPosition
        mirage.spawn(at: p + SIMD3<Float>(0, 0.004, 0), facing: face)
        mirageActive = true
        enterMirageThirdPerson()
        startMirageDuration()
        showCallout("MIRAGE READY")
        sound.play(.mirageLand)
        sound.tap()
        if selectedMode.usesBot && !botPlaced {
            autoPlaceBotIfNeeded(preferNear: p)
        }
    }

    private func recallMirage(reason: String, startCooldown: Bool) {
        let wasLive = mirage.isActive || mirageGrenadeInFlight || mirageThirdPerson
        mirage.recall()
        mirageActive = false
        mirageGrenadeInFlight = false
        mirageGrenade?.removeFromParent()
        mirageGrenade = nil
        mirageMarker?.removeFromParent()
        mirageMarker = nil
        mirageDurationClock = 0
        mirageDurationRemaining = 0
        lastPublishedDuration = -1
        exitMirageThirdPerson()
        moveStick = .zero
        lookStick = .zero
        mirageSettleTimer = 0
        if startCooldown && wasLive {
            startMirageCooldown()
        }
        if wasLive {
            showCallout(reason)
            sound.play(.mirageRecall)
            sound.tap()
        }
    }

    private func clearMirageRuntime(startCooldown: Bool) {
        recallMirage(reason: "MIRAGE RECALLED", startCooldown: startCooldown)
        if !startCooldown {
            mirageCooldownClock = 0
            mirageCooldownRemaining = 0
            mirageReady = true
            lastPublishedCooldown = -1
        }
    }

    private func startMirageDuration() {
        if settings.mirageDurationIsUnlimited {
            mirageDurationClock = 0
            mirageDurationRemaining = 0
        } else {
            mirageDurationClock = GameMath.clamp(settings.mirageDuration, GameSettings.minMirageDuration, GameSettings.maxMirageDuration)
            mirageDurationRemaining = mirageDurationClock
        }
        lastPublishedDuration = -1
    }

    private func startMirageCooldown() {
        mirageCooldownClock = GameMath.clamp(settings.mirageCooldown, GameSettings.minMirageCooldown, GameSettings.maxMirageCooldown)
        mirageCooldownRemaining = mirageCooldownClock
        mirageReady = mirageCooldownClock <= 0.05
        lastPublishedCooldown = -1
    }

    private func updateMirageTimers(dt: Float) {
        if mirage.isActive && !settings.mirageDurationIsUnlimited {
            mirageDurationClock = max(0, mirageDurationClock - dt)
            let shown = Int(ceil(Double(mirageDurationClock)))
            if shown != lastPublishedDuration {
                lastPublishedDuration = shown
                mirageDurationRemaining = mirageDurationClock
            }
            if mirageDurationClock <= 0 {
                recallMirage(reason: "MIRAGE EXPIRED", startCooldown: true)
            }
        } else if mirage.isActive && settings.mirageDurationIsUnlimited {
            if mirageDurationRemaining != 0 { mirageDurationRemaining = 0 }
        }

        if mirageCooldownClock > 0 {
            mirageCooldownClock = max(0, mirageCooldownClock - dt)
            let shown = Int(ceil(Double(mirageCooldownClock)))
            if shown != lastPublishedCooldown {
                lastPublishedCooldown = shown
                mirageCooldownRemaining = mirageCooldownClock
            }
            if mirageCooldownClock <= 0 {
                mirageReady = true
                mirageCooldownRemaining = 0
            } else {
                mirageReady = false
            }
        } else if !mirageReady {
            mirageReady = true
        }
    }

    private func enterMirageThirdPerson() {
        mirageThirdPerson = true
        attachMirageCameraRig()
        mirageCamPosition = suggestedMirageCameraPosition()
        updateMirageCamera(dt: 1)
        arView.environment.background = .color(Self.mirageBackdrop)
        arView.cameraMode = .nonAR
        if !restoredSavedMesh && loadedWorldMap != nil && SavedRoomMeshStore.exists() {
            restoreSavedRoomMesh()
        }
        applyMeshMode()
        if restoredSavedMesh || savedMeshAvailable {
            rebuildSavedMeshVisuals()
        }
        for (id, anchor) in meshAnchorRefs {
            rebuildMeshVisual(anchor)
            _ = id
        }
        if sessionPaused && wantsSessionRunning {
            runSession(reset: false, worldMap: loadedWorldMap)
        }
    }

    private func exitMirageThirdPerson() {
        let needsRestore = mirageThirdPerson || arView.cameraMode == .nonAR || mirageCamera.parent != nil
        restoreLiveARCamera()
        applyMeshMode()
        if meshMode == .subtle {
            for (_, anchor) in meshAnchorRefs {
                rebuildMeshVisual(anchor)
            }
        }
        if needsRestore && wantsSessionRunning && sessionPaused {
            runSession(reset: false, worldMap: loadedWorldMap)
        }
    }

    private func suggestedMirageCameraPosition() -> SIMD3<Float> {
        let back = -mirage.cameraForwardFlat
        let right = mirage.cameraRightFlat
        let height = mirage.height
        var cam = mirage.position + SIMD3<Float>(0, height * 1.05, 0) + back * (height * 1.85) + right * (height * 0.32)
        let from = mirage.lookTarget
        let delta = cam - from
        let dist = simd_length(delta)
        if dist > 0.02 {
            let dir = delta / dist
            if let hit = nearestWorldHitFallback(origin: from, direction: dir, length: dist) {
                let hitDistance = simd_distance(from, hit)
                cam = from + dir * max(0.05, hitDistance * 0.82)
            }
        }
        return cam
    }

    private func updateMirageCamera(dt: Float) {
        guard mirageThirdPerson, mirage.isActive else { return }
        let desired = suggestedMirageCameraPosition()
        let t = min(1, max(0.08, dt * 10))
        mirageCamPosition += (desired - mirageCamPosition) * t
        let look = mirage.lookTarget + mirage.aimDirection * 0.22 + SIMD3<Float>(0, 0.03, 0)
        applyFieldOfView(settings.fieldOfView)
        mirageCamera.look(at: look, from: mirageCamPosition, relativeTo: nil)
        if abs(mirage.cameraRoll) > 0.002 {
            let roll = simd_quatf(angle: mirage.cameraRoll, axis: SIMD3<Float>(0, 0, 1))
            mirageCamera.orientation = simd_mul(mirageCamera.orientation, roll)
        }
        mirageFill.position = mirageCamPosition + SIMD3<Float>(0, 0.04, 0)
        mirageSun.look(at: mirage.position, from: mirage.position + SIMD3<Float>(0.55, 1.7, 0.35), relativeTo: nil)
        mirageFillOpposite.look(at: mirage.position, from: mirage.position + SIMD3<Float>(-0.55, 0.85, -0.40), relativeTo: nil)
        mirageSky.look(at: mirage.position, from: mirage.position + SIMD3<Float>(0.05, 2.6, 0.08), relativeTo: nil)
        mirageBounce.look(at: mirage.position + SIMD3<Float>(0, 0.8, 0), from: mirage.position + SIMD3<Float>(0.0, -0.35, 0.15), relativeTo: nil)
    }

    private func updateMirageStopFire(dt: Float) {
        let stickMoving = simd_length(moveStick) > RuinedControlsCartridge.stopFireMoveThreshold
        if stickMoving || !mirage.canStopFire {
            mirageSettleTimer = 0
            return
        }
        mirageSettleTimer += dt
        if mirageSettleTimer >= RuinedControlsCartridge.stopFireSettle {
            mirageShoot()
        }
    }

    private func wallHitFallback(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        if let hit = ballistics.nearestWorldHit(origin: origin, direction: direction, length: length) {
            return (hit.position, hit.normal)
        }
        if let saved = savedMeshCollider.nearestHit(origin: origin, direction: direction, length: length) {
            return (saved.point, saved.normal)
        }
        let dir = GameMath.safeNormalize(direction)
        let query = ARRaycastQuery(origin: origin, direction: dir, allowing: .estimatedPlane, alignment: .any)
        if let result = arView.session.raycast(query).first {
            let p = GameMath.position(of: result.worldTransform)
            if shotPassesThroughWindow(at: p) {
                return wallHitFallback(origin: p + dir * 0.04, direction: dir, length: max(0.05, length - simd_distance(origin, p) - 0.04))
            }
            let dist = simd_distance(origin, p)
            guard dist <= length + 0.04 else { return nil }
            var n = SIMD3<Float>(result.worldTransform.columns.1.x, result.worldTransform.columns.1.y, result.worldTransform.columns.1.z)
            n = GameMath.safeNormalize(n, fallback: -dir)
            return (p, n)
        }
        return nil
    }

    private func nearestWorldHitFallback(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float) -> SIMD3<Float>? {
        if let hit = ballistics.nearestWorldHit(origin: origin, direction: direction, length: length) {
            return hit.position
        }
        if let saved = savedMeshCollider.nearestHit(origin: origin, direction: direction, length: length) {
            return saved.point
        }
        let dir = GameMath.safeNormalize(direction)
        let query = ARRaycastQuery(origin: origin, direction: dir, allowing: .estimatedPlane, alignment: .any)
        if let result = arView.session.raycast(query).first {
            let p = GameMath.position(of: result.worldTransform)
            if shotPassesThroughWindow(at: p) {
                return nearestWorldHitFallback(origin: p + dir * 0.04, direction: dir, length: max(0.05, length - simd_distance(origin, p) - 0.04))
            }
            let dist = simd_distance(origin, p)
            if dist <= length + 0.05 { return p }
        }
        return nil
    }

    private var duckSavedMeshProbeBudget = 0
    private var lastDuckProbeReset: Float = -1

    /// Live scene raycast first; saved-mesh triangle walks stay on a small per-frame budget.
    private func duckWorldHit(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        if lastDuckProbeReset != elapsed {
            lastDuckProbeReset = elapsed
            duckSavedMeshProbeBudget = 6
        }
        if let hit = ballistics.nearestWorldHit(origin: origin, direction: direction, length: length) {
            return (hit.position, hit.normal)
        }
        if duckSavedMeshProbeBudget > 0, let saved = savedMeshCollider.nearestHit(origin: origin, direction: direction, length: length) {
            duckSavedMeshProbeBudget -= 1
            return (saved.point, saved.normal)
        }
        return nil
    }

    private func ceilingAboveFallback(_ p: SIMD3<Float>) -> SIMD3<Float>? {
        if let hit = duckWorldHit(origin: p, direction: SIMD3<Float>(0, 1, 0), length: 3.2) {
            return hit.point
        }
        return nil
    }

    private func duckWallSpots() -> [DuckHuntController.WallSpot] {
        var spots: [DuckHuntController.WallSpot] = []
        spots.reserveCapacity(36)
        for sample in savedMeshCollider.sampleWallSpots(limit: 28) {
            var n = sample.normal
            n.y = 0
            n = GameMath.safeNormalize(n, fallback: sample.normal)
            spots.append(DuckHuntController.WallSpot(point: sample.point, normal: n))
        }
        if spots.count < 10 {
            var sampledAnchors = 0
            for (_, anchor) in meshAnchorRefs {
                appendLiveWallSpots(from: anchor, into: &spots, limit: 36)
                sampledAnchors += 1
                if spots.count >= 36 || sampledAnchors >= 10 { break }
            }
        }
        return spots
    }

    private func appendLiveWallSpots(from mesh: ARMeshAnchor, into spots: inout [DuckHuntController.WallSpot], limit: Int) {
        let geo = mesh.geometry
        let faceCount = geo.faces.count
        guard faceCount > 0 else { return }
        let strideN = max(1, faceCount / 24)
        var f = 0
        while f < faceCount && spots.count < limit {
            let i0 = geo.faces.vertexIndex(ofFace: f, vertex: 0)
            let i1 = geo.faces.vertexIndex(ofFace: f, vertex: 1)
            let i2 = geo.faces.vertexIndex(ofFace: f, vertex: 2)
            if let a = meshVertex(geo, at: i0), let b = meshVertex(geo, at: i1), let c = meshVertex(geo, at: i2) {
                let wa = mesh.transform * SIMD4<Float>(a.x, a.y, a.z, 1)
                let wb = mesh.transform * SIMD4<Float>(b.x, b.y, b.z, 1)
                let wc = mesh.transform * SIMD4<Float>(c.x, c.y, c.z, 1)
                let pa = SIMD3<Float>(wa.x, wa.y, wa.z)
                let pb = SIMD3<Float>(wb.x, wb.y, wb.z)
                let pc = SIMD3<Float>(wc.x, wc.y, wc.z)
                let nRaw = simd_cross(pb - pa, pc - pa)
                let len = simd_length(nRaw)
                var isWall = abs(len) > 1e-5 && abs(nRaw.y / max(len, 1e-4)) < 0.42
                if let classification = geo.classification, f < classification.count {
                    let cls = classificationValue(classification, at: f)
                    // Class 0 is "none". Keep vertical faces so thin scans still yield cling spots.
                    isWall = cls == 1 || (cls == 0 && isWall)
                }
                if isWall, len > 1e-5 {
                    var n = nRaw / len
                    n.y = 0
                    n = GameMath.safeNormalize(n, fallback: SIMD3<Float>(nRaw.x, 0, nRaw.z))
                    let p = (pa + pb + pc) / 3
                    if GameMath.isFinite(p) {
                        spots.append(DuckHuntController.WallSpot(point: p, normal: n))
                    }
                }
            }
            f += strideN
        }
    }

    private func surfaceBelowFallback(_ p: SIMD3<Float>, up: Float = 0.6, depth: Float = 3.0) -> SIMD3<Float>? {
        if let hit = ballistics.surfaceBelow(p, up: up, depth: depth) {
            return hit
        }
        if let saved = savedMeshCollider.surfaceBelow(p, up: up, depth: depth) {
            return saved
        }
        let origin = p + SIMD3<Float>(0, up, 0)
        if let hit = nearestWorldHitFallback(origin: origin, direction: SIMD3<Float>(0, -1, 0), length: up + depth) {
            return hit
        }
        let pts = floorCandidates()
        var best: SIMD3<Float>? = nil
        var bestD = Float.greatestFiniteMagnitude
        for c in pts {
            let d = GameMath.horizontalDistance(c, p)
            if d < bestD && d < 0.85 {
                bestD = d
                best = c
            }
        }
        return best
    }

    private func lineOfSightFallback(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Bool {
        if ballistics.hasLineOfSight(from: a, to: b) {
            let delta = b - a
            let dist = simd_length(delta)
            if dist < 0.05 { return true }
            if nearestWorldHitFallback(origin: a, direction: delta / max(dist, 1e-4), length: dist) == nil {
                return true
            }
        }
        let delta = b - a
        let dist = simd_length(delta)
        guard dist.isFinite else { return false }
        if dist < 0.05 { return true }
        let dir = delta / dist
        if let hit = nearestWorldHitFallback(origin: a + dir * 0.03, direction: dir, length: max(0.01, dist - 0.06)) {
            return simd_distance(a, hit) >= dist - 0.08
        }
        return true
    }

    func shotPassesThroughWindow(at point: SIMD3<Float>) -> Bool {
        settings.windowsEnabled && windows.rayPassesThrough(point)
    }

    func windowSnapshot() -> [WindowNetPose] {
        windows.snapshot()
    }

    func applyRemoteWindows(_ poses: [WindowNetPose]) {
        applyingRemoteWindows = true
        windows.applySnapshot(poses)
        windows.setVisible(settings.windowsEnabled)
        applyingRemoteWindows = false
    }

    @discardableResult
    func placeWindowFromScreen(_ point: CGPoint) -> Bool {
        guard settings.windowsEnabled else { return false }
        if coop.isClient {
            if let hit = wallHitForWindow(fromScreen: point) {
                coop.requestWindowPlace(point: hit.point, normal: hit.normal)
                showCallout("WINDOW REQUESTED")
                return true
            }
            return false
        }
        return placeWindowFromScreenAuthoritative(point)
    }

    @discardableResult
    func placeWindowFromScreenAuthoritative(_ point: CGPoint) -> Bool {
        guard settings.windowsEnabled else { return false }
        guard let hit = wallHitForWindow(fromScreen: point) else { return false }
        return placeWindow(at: hit.point, normal: hit.normal, autoSpawned: false)
    }

    @discardableResult
    func placeWindow(at point: SIMD3<Float>, normal: SIMD3<Float>, autoSpawned: Bool) -> Bool {
        guard settings.windowsEnabled else { return false }
        guard windows.place(at: point, normal: normal, autoSpawned: autoSpawned) != nil else {
            showCallout("WINDOW TOO CLOSE")
            return false
        }
        showCallout("WINDOW PLACED")
        sound.tap()
        if coop.isHost && !applyingRemoteWindows {
            coop.broadcastWindows(windows.snapshot())
        }
        return true
    }

    private func applyWindowSettings(enabled: Bool) {
        windows.setVisible(enabled)
        if enabled {
            refreshAutoWindowsIfNeeded(force: true)
        }
        if coop.isHost && !applyingRemoteWindows {
            coop.broadcastWindows(enabled ? windows.snapshot() : [])
        }
    }

    private func applyWindowCount(_ count: Int) {
        _ = count
        lastWindowAutoCount = -1
        refreshAutoWindowsIfNeeded(force: true)
    }

    private func refreshAutoWindowsIfNeeded(force: Bool = false) {
        guard settings.windowsEnabled else {
            windows.setVisible(false)
            return
        }
        windows.setVisible(true)
        if coop.isClient { return }
        if applyingRemoteWindows { return }
        let count = max(GameSettings.minWindowCount, min(GameSettings.maxWindowCount, settings.windowCount))
        if !force && lastWindowAutoElapsed >= 0 && elapsed - lastWindowAutoElapsed < 1.1 && lastWindowAutoCount == count {
            return
        }
        let spots = windowWallSpots()
        guard spots.count >= 2 || force else { return }
        let autoCount = windows.windows.filter(\.autoSpawned).count
        if !force && autoCount == count && lastWindowAutoCount == count { return }
        windows.replaceAutoWindows(from: spots, count: count)
        lastWindowAutoElapsed = elapsed
        lastWindowAutoCount = count
        if coop.isHost {
            coop.broadcastWindows(windows.snapshot())
        }
    }

    private func windowWallSpots() -> [(point: SIMD3<Float>, normal: SIMD3<Float>)] {
        var spots: [(point: SIMD3<Float>, normal: SIMD3<Float>)] = []
        spots.reserveCapacity(48)
        for (_, plane) in verticalPlanes {
            let c = plane.center
            let w = plane.transform * SIMD4<Float>(c.x, c.y, c.z, 1)
            let p = SIMD3<Float>(w.x, w.y, w.z)
            var n = SIMD3<Float>(plane.transform.columns.1.x, plane.transform.columns.1.y, plane.transform.columns.1.z)
            n.y = 0
            n = GameMath.safeNormalize(n, fallback: SIMD3<Float>(0, 0, 1))
            if GameMath.isFinite(p) {
                spots.append((p, n))
            }
        }
        for sample in savedMeshCollider.sampleWallSpots(limit: 36) {
            var n = sample.normal
            n.y = 0
            n = GameMath.safeNormalize(n, fallback: sample.normal)
            spots.append((sample.point, n))
        }
        if spots.count < 8 {
            var sampled = 0
            for (_, anchor) in meshAnchorRefs {
                appendWindowWallSpots(from: anchor, into: &spots, limit: 48)
                sampled += 1
                if spots.count >= 48 || sampled >= 12 { break }
            }
        }
        return spots
    }

    private func appendWindowWallSpots(from mesh: ARMeshAnchor, into spots: inout [(point: SIMD3<Float>, normal: SIMD3<Float>)], limit: Int) {
        let geo = mesh.geometry
        let faceCount = geo.faces.count
        guard faceCount > 0 else { return }
        let strideN = max(1, faceCount / 28)
        var f = 0
        while f < faceCount && spots.count < limit {
            let i0 = geo.faces.vertexIndex(ofFace: f, vertex: 0)
            let i1 = geo.faces.vertexIndex(ofFace: f, vertex: 1)
            let i2 = geo.faces.vertexIndex(ofFace: f, vertex: 2)
            if let a = meshVertex(geo, at: i0), let b = meshVertex(geo, at: i1), let c = meshVertex(geo, at: i2) {
                let wa = mesh.transform * SIMD4<Float>(a.x, a.y, a.z, 1)
                let wb = mesh.transform * SIMD4<Float>(b.x, b.y, b.z, 1)
                let wc = mesh.transform * SIMD4<Float>(c.x, c.y, c.z, 1)
                let pa = SIMD3<Float>(wa.x, wa.y, wa.z)
                let pb = SIMD3<Float>(wb.x, wb.y, wb.z)
                let pc = SIMD3<Float>(wc.x, wc.y, wc.z)
                let nRaw = simd_cross(pb - pa, pc - pa)
                let len = simd_length(nRaw)
                var isWall = abs(len) > 1e-5 && abs(nRaw.y / max(len, 1e-4)) < 0.42
                if let classification = geo.classification, f < classification.count {
                    let cls = classificationValue(classification, at: f)
                    isWall = cls == 1 || (cls == 0 && isWall)
                }
                if isWall, len > 1e-5 {
                    var n = nRaw / len
                    n.y = 0
                    n = GameMath.safeNormalize(n, fallback: SIMD3<Float>(nRaw.x, 0, nRaw.z))
                    let p = (pa + pb + pc) / 3
                    if GameMath.isFinite(p) {
                        spots.append((p, n))
                    }
                }
            }
            f += strideN
        }
    }

    private func wallHitForWindow(fromScreen point: CGPoint) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        if let ray = arView.ray(through: point) {
            if let hit = ballistics.castRay(origin: ray.origin, direction: ray.direction, length: ScanRange.hallway, ignoreBot: true) {
                if abs(hit.normal.y) < 0.45 {
                    return (hit.position, hit.normal)
                }
            }
            let query = ARRaycastQuery(origin: ray.origin, direction: ray.direction, allowing: .estimatedPlane, alignment: .vertical)
            if let result = arView.session.raycast(query).first {
                let p = GameMath.position(of: result.worldTransform)
                var n = SIMD3<Float>(result.worldTransform.columns.1.x, 0, result.worldTransform.columns.1.z)
                n = GameMath.safeNormalize(n, fallback: -ray.direction)
                return (p, n)
            }
        }
        return nil
    }

    private func syncStatus() {
        guard phase == .playing, !roundOver else { return }
        let s: String
        switch playMode {
        case .duckHunt, .geckos:
            s = mirageActive ? "Mirage active" : "Wave \(wave) · streak \(duckStreak)"
        case .mirage:
            s = mirageActive ? "Mirage active" : (mirageReady ? "Double-tap left to throw Mirage" : "Mirage cooling down")
        case .sniper:
            s = mirageActive ? "Mirage active" : (botPlaced ? bot.state.rawValue : "Sniper finding cover")
        case .soldier:
            s = mirageActive ? "Mirage active" : (botPlaced ? bot.state.rawValue : "Soldier finding cover")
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
        if geo.normals.count == vCount {
            var normals: [SIMD3<Float>] = []
            normals.reserveCapacity(vCount)
            for i in 0..<vCount {
                normals.append(vertex(geo.normals, at: i))
            }
            descriptor.normals = MeshBuffers.Normals(normals)
        }
        return try? MeshResource.generate(from: [descriptor])
    }

    static func classification(_ source: ARGeometrySource, at index: Int) -> UInt8 {
        guard index >= 0, index < source.count else { return 0 }
        let ptr = source.buffer.contents().advanced(by: source.offset + source.stride * index)
        return ptr.assumingMemoryBound(to: UInt8.self).pointee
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
