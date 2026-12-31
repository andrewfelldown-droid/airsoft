import Foundation
import ARKit
import Combine
import simd

/// Game-facing owner of the LocalConnect cartridge. Solo play never touches this
/// unless the player opens Local Co-op from the main menu.
final class LocalCoopController: ObservableObject {
    @Published private(set) var phase: LocalConnectPhase = .idle
    @Published private(set) var role: LocalConnectRole = .idle
    @Published private(set) var roomCode = ""
    @Published private(set) var players: [LocalConnectPlayer] = []
    @Published private(set) var statusText = "Host a room or join with a code."
    @Published private(set) var showLobby = false
    @Published private(set) var showSyncOverlay = false
    @Published private(set) var syncText = "Look around to sync the room"
    @Published private(set) var showScores = false
    @Published private(set) var scoreRows: [(name: String, hits: Int)] = []
    @Published var selectedHunt: PlayMode = .duckHunt

    let session = LocalConnectSession()
    let uwb = LocalConnectUWB()
    let markers = LocalConnectFriendMarkers()

    private weak var engine: ARAirsoftEngine?
    private var snapshotAccum: Float = 0
    private var poseAccum: Float = 0
    private var hitCounts: [String: Int] = [:]
    private var fallbackPoses: [String: SIMD3<Float>] = [:]
    private var pendingMapData: Data?
    private var pendingMeshData: Data?
    private var appliedSharedMap = false
    private var localSynced = false
    private var lastSnapshot: HuntNetSnapshot?

    var isActive: Bool { role != .idle }
    var isHost: Bool { role == .host }
    var isClient: Bool { role == .guest }
    var isMatchLive: Bool { phase == .playing || phase == .syncing || phase == .roundOver }
    var replicaHunt: Bool { isClient && isMatchLive }

    init() {
        session.delegate = self
        uwb.onLocksChanged = { [weak self] _ in
            self?.refreshMarkers()
        }
    }

    func attach(engine: ARAirsoftEngine) {
        self.engine = engine
        uwb.attach(arSession: engine.arView.session) { [weak self] _, data in
            guard let self = self else { return }
            self.session.send(LocalConnectPacket(t: "uwb", playerID: self.session.localPlayerID, token: data), reliable: true)
        }
        if markers.root.parent == nil {
            engine.arView.scene.addAnchor(markers.root)
        }
    }

    func openLobbyUI() {
        showLobby = true
        if phase == .idle {
            statusText = "Host a room or join with a code."
        }
    }

    func closeLobbyUI() {
        showLobby = false
    }

    func hostLobby() {
        session.host()
        role = .host
        phase = .hosting
        showLobby = true
        statusText = "Starting lobby…"
    }

    func joinLobby(code: String) {
        session.join(code: code)
        role = .guest
        phase = .joining
        showLobby = true
        statusText = "Looking for \(LocalConnect.normalizeCode(code))"
    }

    func leaveLobby() {
        session.leave()
        uwb.stop()
        markers.clear()
        resetMatchState()
        role = .idle
        phase = .idle
        roomCode = ""
        players = []
        showLobby = false
        showSyncOverlay = false
        showScores = false
        statusText = "Host a room or join with a code."
        engine?.endCoopMatch(returnToMenu: true)
    }

    func hostStartMatch() {
        guard isHost else { return }
        guard let engine else { return }
        if !engine.mapReady {
            if engine.savedMapAvailable {
                engine.loadWorldMap()
                statusText = "Look around to lock the saved map, then tap Start"
                engine.flashCallout("RELOCALIZE, THEN START")
            } else {
                statusText = "Scan or Load Map before Start"
                engine.flashCallout("SCAN OR LOAD A MAP FIRST")
            }
            return
        }
        session.markMatchStarted()
        let mode = selectedHunt.isHuntMode ? selectedHunt : .duckHunt
        session.send(LocalConnectPacket(t: "start", mode: mode.rawValue), reliable: true)
        beginMatch(mode: mode)
        engine.exportSharedRoom { [weak self] mapData, meshData in
            guard let self = self else { return }
            if let mapData {
                self.writeAndSend(data: mapData, name: "worldmap")
            }
            if let meshData {
                self.writeAndSend(data: meshData, name: "roommesh")
            }
        }
        broadcastWindows(engine.windowSnapshot())
    }

    func broadcastWindows(_ poses: [WindowNetPose]) {
        guard isHost, isActive else { return }
        session.send(LocalConnectPacket(t: "windows", windows: poses), reliable: true)
    }

    func requestWindowPlace(point: SIMD3<Float>, normal: SIMD3<Float>) {
        guard isClient else { return }
        session.sendToHost(
            LocalConnectPacket(
                t: "windowPlace",
                playerID: session.localPlayerID,
                windowX: point.x,
                windowY: point.y,
                windowZ: point.z,
                windowNX: normal.x,
                windowNY: normal.y,
                windowNZ: normal.z
            ),
            reliable: true
        )
    }

    func tick(dt: Float, camera: simd_float4x4, roomSynced: Bool) {
        guard isActive else { return }
        uwb.cameraTransform = camera
        poseAccum += dt
        snapshotAccum += dt

        if isMatchLive {
            let syncedNow = roomSynced
            if syncedNow != localSynced {
                localSynced = syncedNow
                session.updateLocalSync(syncedNow)
                showSyncOverlay = !syncedNow && isClient
                syncText = "Look around to sync the room"
            }
        }

        if poseAccum >= Float(1.0 / LocalConnect.poseHz) {
            poseAccum = 0
            let p = SIMD3<Float>(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
            session.send(LocalConnectPacket(t: "pose", playerID: session.localPlayerID, pose: LocalConnectPoseWire(x: p.x, y: p.y, z: p.z)), reliable: false)
        }

        if isHost && phase == .playing, snapshotAccum >= Float(1.0 / LocalConnect.snapshotHz) {
            snapshotAccum = 0
            if let snap = engine?.huntSnapshot() {
                lastSnapshot = snap
                session.send(LocalConnectPacket(t: "snap", snapshot: snap), reliable: false)
                if snap.alive == 0 {
                    finishRoundIfNeeded()
                }
            }
        }

        if isClient && phase == .playing, let snap = lastSnapshot {
            engine?.applyHuntSnapshot(snap, dt: dt)
        }

        refreshMarkers()
    }

    func claimHit(targetID: Int) {
        guard isMatchLive, localSynced || isHost else { return }
        if isHost {
            confirmHit(targetID: targetID, by: session.localPlayerID)
        } else {
            session.sendToHost(LocalConnectPacket(t: "hit", playerID: session.localPlayerID, targetID: targetID), reliable: true)
        }
    }

    func hostDidApplyHit(targetID: Int) {
        guard isHost, phase == .playing else { return }
        confirmHit(targetID: targetID, by: session.localPlayerID)
    }

    // MARK: - Match

    private func beginMatch(mode: PlayMode) {
        phase = .syncing
        showLobby = false
        showScores = false
        hitCounts = [:]
        for p in players { hitCounts[p.id] = 0 }
        appliedSharedMap = isHost
        localSynced = isHost && (engine?.roomIsSynced ?? false)
        showSyncOverlay = isClient
        syncText = "Look around to sync the room"
        engine?.beginCoopMatch(mode: mode, replica: isClient)
        if isHost {
            phase = .playing
            session.updateLocalSync(true)
        }
    }

    private func finishRoundIfNeeded() {
        guard isHost, phase == .playing else { return }
        phase = .roundOver
        let hits = hitCounts
        session.send(LocalConnectPacket(t: "over", hits: hits), reliable: true)
        presentScores(hits)
        engine?.markCoopRoundOver()
    }

    private func presentScores(_ hits: [String: Int]) {
        scoreRows = players.map { player in
            (name: player.name + (player.isLocal ? " (YOU)" : ""), hits: hits[player.id] ?? 0)
        }.sorted { $0.hits > $1.hits }
        showScores = true
    }

    private func confirmHit(targetID: Int, by playerID: String) {
        guard let engine else { return }
        guard engine.confirmHuntHit(targetID: targetID) else { return }
        hitCounts[playerID, default: 0] += 1
        session.send(LocalConnectPacket(t: "kill", playerID: playerID, targetID: targetID, hits: hitCounts), reliable: true)
        if let snap = engine.huntSnapshot() {
            lastSnapshot = snap
            session.send(LocalConnectPacket(t: "snap", snapshot: snap), reliable: true)
            if snap.alive == 0 {
                finishRoundIfNeeded()
            }
        }
    }

    private func writeAndSend(data: Data, name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lc-\(name)-\(UUID().uuidString)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try data.write(to: url, options: [.atomic])
                self?.session.sendResource(fileURL: url, name: name)
            } catch {
                DispatchQueue.main.async {
                    self?.statusText = "Could not send \(name)"
                }
            }
        }
    }

    private func applyPendingRoomIfNeeded() {
        guard isClient, let mapData = pendingMapData else { return }
        engine?.applySharedRoom(mapData: mapData, meshData: pendingMeshData)
        appliedSharedMap = true
        pendingMapData = nil
        pendingMeshData = nil
        showSyncOverlay = true
        syncText = "Look around to sync the room"
        phase = .playing
    }

    private func refreshMarkers() {
        markers.update(poses: uwb.currentLocks(), fallback: fallbackPoses)
    }

    private func resetMatchState() {
        snapshotAccum = 0
        poseAccum = 0
        hitCounts = [:]
        fallbackPoses = [:]
        pendingMapData = nil
        pendingMeshData = nil
        appliedSharedMap = false
        localSynced = false
        lastSnapshot = nil
        scoreRows = []
    }
}

extension LocalCoopController: LocalConnectSessionDelegate {
    func localConnectDidUpdateLobby(_ session: LocalConnectSession) {
        role = session.role
        roomCode = session.roomCode
        players = session.players
        statusText = session.statusText
        if session.role == .idle {
            phase = .idle
        } else if phase == .idle || phase == .hosting || phase == .joining {
            phase = .lobby
        }
        for p in players {
            uwb.notePeer(id: p.id, name: p.name)
        }
    }

    func localConnect(_ session: LocalConnectSession, didReceive packet: LocalConnectPacket, from peerID: String) {
        switch packet.t {
        case "start":
            let mode = PlayMode(rawValue: packet.mode ?? "") ?? .duckHunt
            selectedHunt = mode.isHuntMode ? mode : .duckHunt
            beginMatch(mode: selectedHunt)
        case "windows":
            if isClient, let poses = packet.windows {
                engine?.applyRemoteWindows(poses)
            }
        case "windowPlace":
            if isHost,
               let x = packet.windowX, let y = packet.windowY, let z = packet.windowZ,
               let nx = packet.windowNX, let ny = packet.windowNY, let nz = packet.windowNZ {
                _ = engine?.placeWindow(at: SIMD3<Float>(x, y, z), normal: SIMD3<Float>(nx, ny, nz), autoSpawned: false)
            }
        case "uwb":
            let source = packet.playerID ?? peerID
            if source != session.localPlayerID, let token = packet.token {
                uwb.handleTokenData(token, from: source)
            }
            if isHost {
                var relay = packet
                relay.playerID = source
                session.send(relay, reliable: true)
            }
        case "pose":
            let source = packet.playerID ?? peerID
            if source != session.localPlayerID, let pose = packet.pose {
                fallbackPoses[source] = SIMD3<Float>(pose.x, pose.y, pose.z)
            }
            if isHost {
                var relay = packet
                relay.playerID = source
                session.send(relay, reliable: false)
            }
        case "snap":
            if let snap = packet.snapshot {
                lastSnapshot = snap
                engine?.applyHuntSnapshot(snap, dt: 0.08)
            }
        case "hit":
            if isHost, let tid = packet.targetID {
                confirmHit(targetID: tid, by: packet.playerID ?? peerID)
            }
        case "kill":
            if let tid = packet.targetID {
                _ = engine?.confirmHuntHit(targetID: tid)
            }
            if let hits = packet.hits { hitCounts = hits }
        case "over":
            phase = .roundOver
            presentScores(packet.hits ?? hitCounts)
            engine?.markCoopRoundOver()
        default:
            break
        }
    }

    func localConnect(_ session: LocalConnectSession, didReceiveResource name: String, data: Data, from peerID: String) {
        if name == "worldmap" {
            pendingMapData = data
        } else if name == "roommesh" {
            pendingMeshData = data
        }
        applyPendingRoomIfNeeded()
    }

    func localConnect(_ session: LocalConnectSession, peerJoined peerID: String) {
        uwb.peerConnected(peerID)
        uwb.reshareAll()
        if isHost && isMatchLive {
            engine?.exportSharedRoom { [weak self] mapData, meshData in
                if let mapData { self?.writeAndSend(data: mapData, name: "worldmap") }
                if let meshData { self?.writeAndSend(data: meshData, name: "roommesh") }
            }
            if let snap = engine?.windowSnapshot() {
                broadcastWindows(snap)
            }
        }
    }

    func localConnect(_ session: LocalConnectSession, peerLeft peerID: String) {
        uwb.peerLeft(peerID)
        fallbackPoses.removeValue(forKey: peerID)
        refreshMarkers()
    }

    func localConnect(_ session: LocalConnectSession, didFail message: String) {
        statusText = message
        if session.role == .idle {
            role = .idle
            phase = .idle
            showSyncOverlay = false
        }
    }
}
