import Foundation
import NearbyInteraction
import ARKit
import simd

/// NearbyInteraction friend tracking. Discovery tokens travel over the existing
/// Multipeer session, matching RoomPulse: one NISession per peer, camera assistance
/// when the shared AR session is attached.
final class LocalConnectUWB: NSObject {
    var onLocksChanged: (([LocalConnectFriendPose]) -> Void)?

    private let niQueue = DispatchQueue(label: "localconnect.uwb", qos: .userInitiated)
    private var niSessions: [String: NISession] = [:]
    private var peerForNI: [ObjectIdentifier: String] = [:]
    private var locks: [String: LocalConnectFriendPose] = [:]
    private var names: [String: String] = [:]
    private weak var arSession: ARSession?
    private var sendToken: ((String, Data) -> Void)?

    let supportsUWB: Bool = NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
    let supportsDirection: Bool = NISession.deviceCapabilities.supportsDirectionMeasurement
    let supportsCameraAssistance: Bool = NISession.deviceCapabilities.supportsCameraAssistance

    var cameraTransform: simd_float4x4 = matrix_identity_float4x4

    func attach(arSession: ARSession, sendToken: @escaping (String, Data) -> Void) {
        self.arSession = arSession
        self.sendToken = sendToken
        if supportsCameraAssistance {
            niQueue.async {
                for (_, ni) in self.niSessions { ni.setARSession(arSession) }
            }
        }
    }

    func notePeer(id: String, name: String) {
        niQueue.async {
            self.names[id] = name
        }
    }

    func peerConnected(_ peerID: String) {
        niQueue.async {
            self.shareTokenLocked(with: peerID)
        }
    }

    func reshareAll() {
        niQueue.async {
            for peerID in self.niSessions.keys {
                self.shareTokenLocked(with: peerID)
            }
        }
    }

    func peerLeft(_ peerID: String) {
        niQueue.async {
            if let ni = self.niSessions.removeValue(forKey: peerID) {
                ni.invalidate()
                self.peerForNI.removeValue(forKey: ObjectIdentifier(ni))
            }
            self.locks.removeValue(forKey: peerID)
            self.names.removeValue(forKey: peerID)
            self.publishLocked()
        }
    }

    func handleTokenData(_ data: Data, from peerID: String) {
        niQueue.async {
            guard let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self, from: data) else { return }
            self.startNILocked(with: peerID, token: token)
        }
    }

    func stop() {
        niQueue.async {
            for (_, ni) in self.niSessions { ni.invalidate() }
            self.niSessions.removeAll()
            self.peerForNI.removeAll()
            self.locks.removeAll()
            self.names.removeAll()
            self.publishLocked()
        }
    }

    func currentLocks() -> [LocalConnectFriendPose] {
        Array(locks.values)
    }

    // MARK: - Token exchange (RoomPulse)

    private func niSessionLocked(for peerID: String) -> NISession {
        if let existing = niSessions[peerID] { return existing }
        let ni = NISession()
        ni.delegate = self
        ni.delegateQueue = niQueue
        if supportsCameraAssistance, let arSession {
            ni.setARSession(arSession)
        }
        niSessions[peerID] = ni
        peerForNI[ObjectIdentifier(ni)] = peerID
        return ni
    }

    private func shareTokenLocked(with peerID: String) {
        guard supportsUWB, let token = niSessionLocked(for: peerID).discoveryToken else { return }
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else { return }
        sendToken?(peerID, data)
    }

    private func startNILocked(with peerID: String, token: NIDiscoveryToken) {
        guard supportsUWB else { return }
        let ni = niSessionLocked(for: peerID)
        let config = NINearbyPeerConfiguration(peerToken: token)
        if supportsCameraAssistance, arSession != nil {
            config.isCameraAssistanceEnabled = true
        }
        ni.run(config)
        if locks[peerID] == nil {
            locks[peerID] = LocalConnectFriendPose(
                id: peerID,
                name: names[peerID] ?? peerID,
                worldPosition: nil,
                distance: nil,
                lastUpdate: Date()
            )
        }
        publishLocked()
    }

    private func worldPositionLocked(for object: NINearbyObject, session ni: NISession) -> SIMD3<Float>? {
        if supportsCameraAssistance, let t = ni.worldTransform(for: object) {
            let p = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            if p.x.isFinite && p.y.isFinite && p.z.isFinite && simd_length(p) < 10000 {
                return p
            }
        }
        guard let d = object.distance else { return nil }
        let cam = cameraTransform
        let origin = SIMD3<Float>(cam.columns.3.x, cam.columns.3.y, cam.columns.3.z)
        if let dir = object.direction {
            let local = simd_normalize(dir) * d
            let w = cam * SIMD4<Float>(local.x, local.y, local.z, 1)
            return SIMD3<Float>(w.x, w.y, w.z)
        }
        let forward = SIMD3<Float>(-cam.columns.2.x, -cam.columns.2.y, -cam.columns.2.z)
        let len = simd_length(forward)
        let heading = len > 1e-4 ? forward / len : SIMD3<Float>(0, 0, -1)
        return origin + heading * d
    }

    private func publishLocked() {
        let snapshot = Array(locks.values)
        DispatchQueue.main.async { [weak self] in
            self?.onLocksChanged?(snapshot)
        }
    }
}

extension LocalConnectUWB: NISessionDelegate {
    func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard let peer = peerForNI[ObjectIdentifier(session)], let object = nearbyObjects.first else { return }
        var lock = locks[peer] ?? LocalConnectFriendPose(id: peer, name: names[peer] ?? peer, worldPosition: nil, distance: nil, lastUpdate: Date())
        if let d = object.distance { lock.distance = d }
        if let p = worldPositionLocked(for: object, session: session) {
            if let old = lock.worldPosition {
                lock.worldPosition = old * 0.6 + p * 0.4
            } else {
                lock.worldPosition = p
            }
        }
        lock.lastUpdate = Date()
        locks[peer] = lock
        publishLocked()
    }

    func session(_ session: NISession, didRemove nearbyObjects: [NINearbyObject], reason: NINearbyObject.RemovalReason) {
        guard let peer = peerForNI[ObjectIdentifier(session)] else { return }
        if reason == .timeout, let config = session.configuration {
            session.run(config)
        } else {
            locks.removeValue(forKey: peer)
        }
        publishLocked()
    }

    func sessionWasSuspended(_ session: NISession) {}

    func sessionSuspensionEnded(_ session: NISession) {
        if let config = session.configuration { session.run(config) }
    }

    func session(_ session: NISession, didInvalidateWith error: Error) {
        guard let peer = peerForNI[ObjectIdentifier(session)] else { return }
        peerForNI.removeValue(forKey: ObjectIdentifier(session))
        niSessions.removeValue(forKey: peer)
        locks.removeValue(forKey: peer)
        publishLocked()
        shareTokenLocked(with: peer)
        _ = error
    }
}
