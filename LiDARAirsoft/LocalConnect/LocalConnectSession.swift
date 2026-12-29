import Foundation
import MultipeerConnectivity
import UIKit

protocol LocalConnectSessionDelegate: AnyObject {
    func localConnectDidUpdateLobby(_ session: LocalConnectSession)
    func localConnect(_ session: LocalConnectSession, didReceive packet: LocalConnectPacket, from peerID: String)
    func localConnect(_ session: LocalConnectSession, didReceiveResource name: String, data: Data, from peerID: String)
    func localConnect(_ session: LocalConnectSession, peerJoined peerID: String)
    func localConnect(_ session: LocalConnectSession, peerLeft peerID: String)
    func localConnect(_ session: LocalConnectSession, didFail message: String)
}

/// MultipeerConnectivity room-code session. All radio / encode work stays on `netQueue`.
final class LocalConnectSession: NSObject {
    weak var delegate: LocalConnectSessionDelegate?

    private(set) var role: LocalConnectRole = .idle
    private(set) var roomCode: String = ""
    private(set) var localPlayerID: String = ""
    private(set) var localName: String = "PLAYER"
    private(set) var players: [LocalConnectPlayer] = []
    private(set) var statusText: String = "Idle"
    private(set) var matchStarted = false

    private let netQueue = DispatchQueue(label: "localconnect.mpc", qos: .userInitiated)
    private let myPeerID: MCPeerID
    private var mcSession: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var peerIDs: [String: MCPeerID] = [:]
    private var invited: Set<String> = []
    private var hostPeerID: MCPeerID?
    private var pendingJoinCode: String = ""

    override init() {
        let name = LocalConnectSession.makePeerName()
        myPeerID = MCPeerID(displayName: name)
        localPlayerID = name
        localName = UIDevice.current.name
        super.init()
    }

    var isHost: Bool { role == .host }
    var isActive: Bool { role != .idle }
    var connectedCount: Int { players.count }

    func host() {
        netQueue.async { [weak self] in
            self?.startHostLocked()
        }
    }

    func join(code raw: String) {
        let code = LocalConnect.normalizeCode(raw)
        netQueue.async { [weak self] in
            self?.startJoinLocked(code: code)
        }
    }

    func leave() {
        netQueue.async { [weak self] in
            self?.tearDownLocked(reason: "Left lobby")
        }
    }

    func markMatchStarted() {
        netQueue.async { [weak self] in
            self?.matchStarted = true
        }
    }

    func updateLocalSync(_ synced: Bool) {
        netQueue.async { [weak self] in
            guard let self = self else { return }
            if let idx = self.players.firstIndex(where: { $0.id == self.localPlayerID }) {
                self.players[idx].synced = synced
            }
            if self.role == .guest {
                self.sendLocked(LocalConnectPacket(t: "sync", playerID: self.localPlayerID, synced: synced), reliable: true)
            } else if self.role == .host {
                self.broadcastLobbyLocked()
            }
            self.publishLobby()
        }
    }

    func send(_ packet: LocalConnectPacket, reliable: Bool) {
        netQueue.async { [weak self] in
            self?.sendLocked(packet, reliable: reliable)
        }
    }

    func sendToHost(_ packet: LocalConnectPacket, reliable: Bool) {
        netQueue.async { [weak self] in
            guard let self = self, let host = self.hostPeerID, let session = self.mcSession else { return }
            self.sendLocked(packet, to: [host], session: session, reliable: reliable)
        }
    }

    func sendResource(fileURL: URL, name: String, to peerID: String? = nil) {
        netQueue.async { [weak self] in
            guard let self = self, let session = self.mcSession else { return }
            let targets: [MCPeerID]
            if let peerID, let peer = self.peerIDs[peerID] {
                targets = [peer]
            } else {
                targets = session.connectedPeers
            }
            for peer in targets {
                session.sendResource(at: fileURL, withName: name, toPeer: peer) { _ in }
            }
        }
    }

    // MARK: - Host / join

    private func startHostLocked() {
        tearDownLocked(reason: nil)
        role = .host
        roomCode = LocalConnect.makeRoomCode()
        matchStarted = false
        players = [LocalConnectPlayer(id: localPlayerID, name: localName, isHost: true, isLocal: true, synced: false)]
        statusText = "Hosting \(roomCode)"
        openSessionLocked()

        let advert = MCNearbyServiceAdvertiser(
            peer: myPeerID,
            discoveryInfo: ["c": roomCode],
            serviceType: LocalConnect.serviceType
        )
        advert.delegate = self
        advertiser = advert
        advert.startAdvertisingPeer()
        publishLobby()
    }

    private func startJoinLocked(code: String) {
        tearDownLocked(reason: nil)
        guard LocalConnect.isValidCode(code) else {
            role = .idle
            statusText = "Enter the 5-character code"
            publishFail("Enter the 5-character code")
            return
        }
        role = .guest
        roomCode = code
        pendingJoinCode = code
        matchStarted = false
        players = [LocalConnectPlayer(id: localPlayerID, name: localName, isHost: false, isLocal: true, synced: false)]
        statusText = "Looking for \(code)"
        openSessionLocked()

        let browse = MCNearbyServiceBrowser(peer: myPeerID, serviceType: LocalConnect.serviceType)
        browse.delegate = self
        browser = browse
        browse.startBrowsingForPeers()
        publishLobby()
    }

    private func openSessionLocked() {
        let session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        mcSession = session
        peerIDs[localPlayerID] = myPeerID
    }

    private func tearDownLocked(reason: String?) {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        mcSession?.disconnect()
        advertiser = nil
        browser = nil
        mcSession = nil
        peerIDs.removeAll()
        invited.removeAll()
        hostPeerID = nil
        matchStarted = false
        pendingJoinCode = ""
        if role != .idle {
            role = .idle
            roomCode = ""
            players = []
            statusText = reason ?? "Idle"
            publishLobby()
        }
    }

    // MARK: - Send

    private func sendLocked(_ packet: LocalConnectPacket, reliable: Bool) {
        guard let session = mcSession else { return }
        let peers: [MCPeerID]
        if role == .host {
            peers = session.connectedPeers
        } else if let host = hostPeerID {
            peers = [host]
        } else {
            peers = session.connectedPeers
        }
        sendLocked(packet, to: peers, session: session, reliable: reliable)
    }

    private func sendLocked(_ packet: LocalConnectPacket, to peers: [MCPeerID], session: MCSession, reliable: Bool) {
        guard !peers.isEmpty, let data = LocalConnectWire.encode(packet) else { return }
        do {
            try session.send(data, toPeers: peers, with: reliable ? .reliable : .unreliable)
        } catch {
            // Drop a single failed packet; the next snapshot / lobby pulse recovers.
        }
    }

    private func broadcastLobbyLocked() {
        let packet = LocalConnectPacket(t: "lobby", code: roomCode, players: players)
        sendLocked(packet, reliable: true)
        publishLobby()
    }

    private func publishLobby() {
        let snapshot = self
        DispatchQueue.main.async {
            snapshot.delegate?.localConnectDidUpdateLobby(snapshot)
        }
    }

    private func publishFail(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.localConnect(self, didFail: message)
        }
    }

    private func peerKey(_ peer: MCPeerID) -> String { peer.displayName }

    private static func makePeerName() -> String {
        let base = String(UIDevice.current.name.prefix(28))
        let suffix = String(UUID().uuidString.prefix(4))
        return "\(base)-\(suffix)"
    }
}

// MARK: - MCSessionDelegate

extension LocalConnectSession: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        netQueue.async { [weak self] in
            guard let self = self else { return }
            let key = self.peerKey(peerID)
            self.peerIDs[key] = peerID
            switch state {
            case .connected:
                if self.role == .guest {
                    self.hostPeerID = peerID
                    self.statusText = "Joined \(self.roomCode)"
                    self.sendLocked(LocalConnectPacket(t: "hello", code: self.roomCode, playerID: self.localPlayerID, name: self.localName), reliable: true)
                }
                DispatchQueue.main.async { self.delegate?.localConnect(self, peerJoined: key) }
                if self.role == .host { self.broadcastLobbyLocked() }
                self.publishLobby()
            case .connecting:
                self.statusText = "Connecting…"
                self.publishLobby()
            case .notConnected:
                self.invited.remove(key)
                if self.role == .host {
                    self.players.removeAll { $0.id == key }
                    self.broadcastLobbyLocked()
                } else if self.hostPeerID == peerID {
                    self.tearDownLocked(reason: "Host left")
                    DispatchQueue.main.async { self.delegate?.localConnect(self, didFail: "Host left") }
                    return
                }
                DispatchQueue.main.async { self.delegate?.localConnect(self, peerLeft: key) }
                self.publishLobby()
            @unknown default:
                break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        netQueue.async { [weak self] in
            guard let self = self, let packet = LocalConnectWire.decode(data) else { return }
            self.handlePacketLocked(packet, from: peerID)
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}

    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        netQueue.async { [weak self] in
            guard let self = self else { return }
            guard error == nil, let localURL else { return }
            let data: Data
            do {
                data = try Data(contentsOf: localURL, options: [.mappedIfSafe])
            } catch {
                return
            }
            let key = self.peerKey(peerID)
            DispatchQueue.main.async {
                self.delegate?.localConnect(self, didReceiveResource: resourceName, data: data, from: key)
            }
        }
    }

    private func handlePacketLocked(_ packet: LocalConnectPacket, from peerID: MCPeerID) {
        let key = peerKey(peerID)
        switch packet.t {
        case "hello":
            guard role == .host else { return }
            guard packet.code == roomCode else { return }
            if matchStarted {
                sendLocked(LocalConnectPacket(t: "full", reason: "started"), to: [peerID], session: mcSession!, reliable: true)
                return
            }
            if players.count >= LocalConnect.maxPlayers && !players.contains(where: { $0.id == key }) {
                sendLocked(LocalConnectPacket(t: "full", reason: "full"), to: [peerID], session: mcSession!, reliable: true)
                return
            }
            if !players.contains(where: { $0.id == key }) {
                let name = packet.name?.isEmpty == false ? packet.name! : "PLAYER \(players.count + 1)"
                players.append(LocalConnectPlayer(id: key, name: name, isHost: false, isLocal: false, synced: false))
            }
            sendLocked(LocalConnectPacket(t: "welcome", code: roomCode, players: players), to: [peerID], session: mcSession!, reliable: true)
            broadcastLobbyLocked()
        case "welcome", "lobby":
            if let list = packet.players {
                players = list.map { player in
                    var copy = player
                    copy.isLocal = player.id == localPlayerID
                    return copy
                }
            }
            if let code = packet.code { roomCode = code }
            statusText = role == .host ? "Hosting \(roomCode)" : "Lobby \(roomCode)"
            publishLobby()
        case "full":
            let why = packet.reason == "started" ? "That match already started" : "Lobby is full"
            statusText = why
            publishFail(why)
            tearDownLocked(reason: why)
        case "sync":
            guard role == .host, let pid = packet.playerID else { return }
            if let idx = players.firstIndex(where: { $0.id == pid }) {
                players[idx].synced = packet.synced ?? false
                broadcastLobbyLocked()
            }
        default:
            DispatchQueue.main.async {
                self.delegate?.localConnect(self, didReceive: packet, from: key)
            }
        }
    }
}

// MARK: - Advertiser / Browser

extension LocalConnectSession: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                    didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?,
                    invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        netQueue.async { [weak self] in
            guard let self = self, self.role == .host, let session = self.mcSession else {
                invitationHandler(false, nil)
                return
            }
            let offered = context.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let codeOK = offered.isEmpty || offered == self.roomCode
            let roomOK = !self.matchStarted && (session.connectedPeers.count + 1) < LocalConnect.maxPlayers
            invitationHandler(codeOK && roomOK, (codeOK && roomOK) ? session : nil)
        }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        netQueue.async { [weak self] in
            self?.statusText = "Could not host: \(error.localizedDescription)"
            self?.publishFail(self?.statusText ?? "Host failed")
        }
    }
}

extension LocalConnectSession: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        netQueue.async { [weak self] in
            guard let self = self, self.role == .guest, let session = self.mcSession else { return }
            let advertised = info?["c"] ?? ""
            guard advertised == self.pendingJoinCode else { return }
            let key = self.peerKey(peerID)
            guard !session.connectedPeers.contains(peerID), !self.invited.contains(key) else { return }
            self.invited.insert(key)
            let context = self.pendingJoinCode.data(using: .utf8)
            browser.invitePeer(peerID, to: session, withContext: context, timeout: 20)
            self.statusText = "Found lobby \(self.pendingJoinCode)"
            self.publishLobby()
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        netQueue.async { [weak self] in
            self?.invited.remove(self?.peerKey(peerID) ?? "")
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        netQueue.async { [weak self] in
            self?.statusText = "Could not search: \(error.localizedDescription)"
            self?.publishFail(self?.statusText ?? "Join failed")
        }
    }
}
