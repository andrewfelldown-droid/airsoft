import Foundation
import simd

/// Drop-in local-connect cartridge types. Other AR apps can reuse this folder
/// without pulling in LiDAR Airsoft game code.
enum LocalConnect {
    /// Multipeer service type: 1–15 chars, lowercase letters, digits, hyphens.
    static let serviceType = "lidar-coop"
    static let maxPlayers = 5
    static let codeLength = 5
    /// Same unambiguous alphabet as Ruined: Fight / SESH Night City.
    static let codeAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static let snapshotHz: Double = 12
    static let poseHz: Double = 10

    static func makeRoomCode() -> String {
        String((0..<codeLength).map { _ in codeAlphabet.randomElement() ?? "A" })
    }

    static func normalizeCode(_ raw: String) -> String {
        let allowed = Set(codeAlphabet)
        return String(raw.uppercased().filter { allowed.contains($0) }.prefix(codeLength))
    }

    static func isValidCode(_ raw: String) -> Bool {
        normalizeCode(raw).count == codeLength
    }
}

struct LocalConnectPlayer: Identifiable, Equatable, Codable {
    var id: String
    var name: String
    var isHost: Bool
    var isLocal: Bool
    var synced: Bool
}

struct LocalConnectFriendPose: Equatable {
    var id: String
    var name: String
    var worldPosition: SIMD3<Float>?
    var distance: Float?
    var lastUpdate: Date
}

enum LocalConnectRole: String {
    case idle
    case host
    case guest
}

enum LocalConnectPhase: String {
    case idle
    case hosting
    case joining
    case lobby
    case syncing
    case playing
    case roundOver
}

/// Compact envelope so the cartridge can carry lobby, map, UWB, and game payloads.
struct LocalConnectPacket: Codable {
    var t: String
    var code: String? = nil
    var players: [LocalConnectPlayer]? = nil
    var mode: String? = nil
    var playerID: String? = nil
    var name: String? = nil
    var synced: Bool? = nil
    var targetID: Int? = nil
    var hitBy: String? = nil
    var hits: [String: Int]? = nil
    var snapshot: HuntNetSnapshot? = nil
    var pose: LocalConnectPoseWire? = nil
    var token: Data? = nil
    var reason: String? = nil
    var windows: [WindowNetPose]? = nil
    var windowX: Float? = nil
    var windowY: Float? = nil
    var windowZ: Float? = nil
    var windowNX: Float? = nil
    var windowNY: Float? = nil
    var windowNZ: Float? = nil
}

struct LocalConnectPoseWire: Codable {
    var x: Float
    var y: Float
    var z: Float
}

struct HuntNetTarget: Codable, Equatable {
    var id: Int
    var kind: String
    var x: Float
    var y: Float
    var z: Float
    var qx: Float
    var qy: Float
    var qz: Float
    var qw: Float
    var alive: Bool
    var scored: Bool
    var look: Int
}

struct HuntNetSnapshot: Codable, Equatable {
    var wave: Int
    var kind: String
    var targets: [HuntNetTarget]
    var alive: Int
}

enum LocalConnectWire {
    static func encode(_ packet: LocalConnectPacket) -> Data? {
        try? JSONEncoder().encode(packet)
    }

    static func decode(_ data: Data) -> LocalConnectPacket? {
        try? JSONDecoder().decode(LocalConnectPacket.self, from: data)
    }
}
