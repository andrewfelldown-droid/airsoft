import Foundation
import UIKit
import simd

// MARK: - App flow

enum AppPhase: String {
    case mainMenu
    case scanRoom
    case playing
}

enum PlayMode: String, CaseIterable, Identifiable, Codable {
    case soldier
    case sniper
    case mirage
    case duckHunt
    case geckos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soldier: return "1v1 Soldier"
        case .sniper: return "1v1 Sniper"
        case .mirage: return "Mirage Test"
        case .duckHunt: return "Duck Hunt"
        case .geckos: return "Geckos"
        }
    }

    var hudTitle: String {
        switch self {
        case .soldier: return "SOLDIER"
        case .sniper: return "SNIPER"
        case .mirage: return "MIRAGE"
        case .duckHunt: return "DUCKS"
        case .geckos: return "GECKOS"
        }
    }

    var blurb: String {
        switch self {
        case .soldier: return "Fight the toy soldier, or double-tap left to drop into a tiny 3rd-person Mirage."
        case .sniper: return "Hunt the 6-inch sniper, or throw a Mirage Grenade and fight small."
        case .mirage: return "Throw a 6-inch fighter, then flip, wall-run, and stop-to-fire in 3rd-person."
        case .duckHunt: return "Circle-shoot wandering ducks around the scanned room, or go tiny with a Mirage Grenade."
        case .geckos: return "Shoot wall-clinging geckos that jump in arcs from wall to wall until every gecko is down."
        }
    }

    var symbol: String {
        switch self {
        case .soldier: return "figure.stand"
        case .sniper: return "scope"
        case .mirage: return "sparkles"
        case .duckHunt: return "bird.fill"
        case .geckos: return "lizard.fill"
        }
    }

    var usesBot: Bool { self == .soldier || self == .sniper || self == .mirage }

    var isHuntMode: Bool { self == .duckHunt || self == .geckos }

    var supportsMirageGrenade: Bool {
        self == .soldier || self == .sniper || self == .duckHunt || self == .geckos || self == .mirage
    }
}

/// Isolated release switch for the floating MOD overlay. Flip to true to hide
/// the overlay without moving any main HUD button.
enum AppReleaseFlags {
    static let RELEASE_HIDE_MOD = false
}

enum BotCombatRole: String {
    case soldier
    case sniper
    case target
}

enum ScanRange {
    static let hallway: Float = 25
    static let aimCast: Float = 25
    static let spawnMin: Float = 1.4
    static let spawnMax: Float = 22
    static let coverSearch: Float = 18
    static let readyMeshAnchors: Int = 6
}

// MARK: - Weapons

enum WeaponKind: String, CaseIterable, Identifiable, Codable {
    case pistol
    case smg
    case carbine
    case shotgun
    case bow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pistol: return "Pistol"
        case .smg: return "SMG"
        case .carbine: return "Rifle"
        case .shotgun: return "Sniper"
        case .bow: return "Bow"
        }
    }

    var botTitle: String {
        switch self {
        case .pistol: return "Pistol"
        case .smg: return "SMG"
        case .carbine: return "Rifle"
        case .shotgun: return "Shotgun"
        case .bow: return "Bow"
        }
    }

    static var botCases: [WeaponKind] { [.pistol, .smg, .carbine, .shotgun] }

    var shortTitle: String {
        switch self {
        case .pistol: return "PST"
        case .smg: return "SMG"
        case .carbine: return "RFL"
        case .shotgun: return "SNP"
        case .bow: return "BOW"
        }
    }

    var magazineSize: Int {
        switch self {
        case .pistol: return 15
        case .smg: return 35
        case .carbine: return 30
        case .shotgun: return 6
        case .bow: return 12
        }
    }

    /// Seconds between shots.
    var fireInterval: Float {
        switch self {
        case .pistol: return 0.24
        case .smg: return 0.075
        case .carbine: return 0.105
        case .shotgun: return 0.85
        case .bow: return 0.35
        }
    }

    var automatic: Bool {
        switch self {
        case .pistol, .shotgun, .bow: return false
        case .smg, .carbine: return true
        }
    }

    var pellets: Int { self == .shotgun ? 3 : 1 }

    /// Pellet spread half-angle in radians.
    var spread: Float {
        switch self {
        case .pistol: return 0.006
        case .smg: return 0.022
        case .carbine: return 0.012
        case .shotgun: return 0.055
        case .bow: return 0.004
        }
    }

    /// Muzzle velocity in m/s (game-tuned so tracers are visible and readable).
    var muzzleSpeed: Float {
        switch self {
        case .pistol: return 24
        case .smg: return 26
        case .carbine: return 32
        case .shotgun: return 22
        case .bow: return 21
        }
    }

    var reloadTime: Float {
        switch self {
        case .pistol: return 1.3
        case .smg: return 1.7
        case .carbine: return 1.9
        case .shotgun: return 2.4
        case .bow: return 0.9
        }
    }

    /// Bot burst length.
    var botBurst: Int {
        switch self {
        case .pistol: return 2
        case .smg: return 5
        case .carbine: return 3
        case .shotgun: return 1
        case .bow: return 1
        }
    }

    var isBow: Bool { self == .bow }

    static func bowLaunchSpeed(draw: Float) -> Float {
        let d = GameMath.clamp(draw, 0, 1)
        if d <= 0.25 {
            return 4.5 + (d / 0.25) * 3.0
        }
        return 7.5 + ((d - 0.25) / 0.75) * 13.5
    }

    static func bowGravity(draw: Float) -> Float {
        let d = GameMath.clamp(draw, 0, 1)
        return -9.8 + d * 4.3
    }
}

// MARK: - Bot editor options

enum Difficulty: String, CaseIterable, Identifiable, Codable {
    case rookie, tactical, veteran, milsimPro
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rookie: return "Rookie"
        case .tactical: return "Tactical"
        case .veteran: return "Veteran"
        case .milsimPro: return "Milsim Pro"
        }
    }
    /// Seconds before the bot reacts to seeing the player.
    var reactionTime: Float {
        switch self {
        case .rookie: return 1.15
        case .tactical: return 0.75
        case .veteran: return 0.48
        case .milsimPro: return 0.30
        }
    }
    /// Aim error half-angle (radians) at the moment of firing.
    var aimError: Float {
        switch self {
        case .rookie: return 0.075
        case .tactical: return 0.045
        case .veteran: return 0.026
        case .milsimPro: return 0.014
        }
    }
    var burstScale: Float {
        switch self {
        case .rookie: return 0.6
        case .tactical: return 1.0
        case .veteran: return 1.2
        case .milsimPro: return 1.5
        }
    }
    /// Pause between bursts.
    var burstPause: Float {
        switch self {
        case .rookie: return 1.3
        case .tactical: return 0.9
        case .veteran: return 0.65
        case .milsimPro: return 0.45
        }
    }
}

enum Playstyle: String, CaseIterable, Identifiable, Codable {
    case coverCamper, balanced, flanker, rusher
    var id: String { rawValue }
    var title: String {
        switch self {
        case .coverCamper: return "Cover Camper"
        case .balanced: return "Balanced"
        case .flanker: return "Flanker"
        case .rusher: return "Rusher"
        }
    }
    /// How long the bot holds cover between peeks.
    var coverHold: Float {
        switch self {
        case .coverCamper: return 2.6
        case .balanced: return 1.6
        case .flanker: return 1.1
        case .rusher: return 0.6
        }
    }
    /// Chance to relocate / flank after a peek.
    var relocateChance: Float {
        switch self {
        case .coverCamper: return 0.15
        case .balanced: return 0.4
        case .flanker: return 0.8
        case .rusher: return 0.6
        }
    }
}

enum MatchRules: String, CaseIterable, Identifiable, Codable {
    case threeHit, oneHit
    var id: String { rawValue }
    var title: String {
        switch self {
        case .threeHit: return "3-Hit Tactical"
        case .oneHit: return "1-Hit Milsim"
        }
    }
    var hitsToEliminate: Int { self == .oneHit ? 1 : 3 }
}

enum MeshDisplayMode: String, CaseIterable, Identifiable, Codable {
    case wireframe, subtle, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wireframe: return "Wireframe"
        case .subtle: return "Subtle"
        case .off: return "Mesh Off"
        }
    }
    var next: MeshDisplayMode {
        switch self {
        case .wireframe: return .subtle
        case .subtle: return .off
        case .off: return .wireframe
        }
    }
}

enum BotState: String {
    case idle = "Standing by"
    case openingCoverSprint = "Sprinting to cover"
    case patrol = "Patrolling"
    case moveToCover = "Moving to cover"
    case inCover = "In cover"
    case peekAndFire = "Engaging"
    case flank = "Flanking"
    case rush = "Rushing"
    case reload = "Reloading"
    case hitReact = "Hit"
    case eliminated = "Eliminated"
    case sniperHide = "Hidden"
    case sniperGlint = "Glinting"
    case sniperRelocate = "Relocating"
}

/// Live-tunable match settings from the Bot Editor.
final class GameSettings: ObservableObject {
    @Published var botHeight: Float = 0.18
    @Published var difficulty: Difficulty = .tactical
    @Published var botWeapon: WeaponKind = .carbine
    @Published var playstyle: Playstyle = .balanced
    @Published var rules: MatchRules = .threeHit
    @Published var maxBounces: Int = 1
    @Published var healthRegen: Bool = true
    @Published var soundOn: Bool = true
    @Published var hapticsOn: Bool = true
    @Published var playMode: PlayMode = .soldier
    @Published var mirageCooldown: Float = 8
    @Published var mirageDuration: Float = 20
    @Published var invertRightStick: Bool = false
    @Published var duckScale: Float = GameSettings.defaultDuckScale
    @Published var fieldOfView: Float = GameSettings.defaultFOV
    @Published var rangeFeel: Float = GameSettings.defaultRangeFeel
    @Published var windowsEnabled: Bool = true
    @Published var windowCount: Int = GameSettings.defaultWindowCount

    static let minBotHeight: Float = 0.15
    static let maxBotHeight: Float = 1.85
    static let defaultToyHeight: Float = 0.18
    static let mirageHeight: Float = 0.16
    static let minMirageCooldown: Float = 0
    static let maxMirageCooldown: Float = 30
    static let minMirageDuration: Float = 5
    static let maxMirageDuration: Float = 60
    static let mirageDurationUnlimited: Float = 61
    static let minDuckScale: Float = 0.30
    static let maxDuckScale: Float = 1.50
    static let defaultDuckScale: Float = 0.60
    static let minFOV: Float = 45
    static let maxFOV: Float = 105
    static let defaultFOV: Float = 75
    /// 0 = Real (today's room-scale arrow). Then 100 m ... 1000 m.
    static let minRangeFeel: Float = 0
    static let maxRangeFeel: Float = 1000
    static let defaultRangeFeel: Float = 100
    static let rangeFeelStep: Float = 100
    static let minWindowCount: Int = 0
    static let maxWindowCount: Int = 8
    static let defaultWindowCount: Int = 4

    var mirageDurationIsUnlimited: Bool { mirageDuration >= Self.maxMirageDuration + 0.5 }

    var rangeFeelIsReal: Bool { rangeFeel < 50 }

    var rangeFeelLabel: String {
        if rangeFeelIsReal { return "Real" }
        return String(format: "%.0f m", Double(GameSettings.snappedRangeFeel(rangeFeel)))
    }

    static func snappedRangeFeel(_ value: Float) -> Float {
        let clamped = GameMath.clamp(value, minRangeFeel, maxRangeFeel)
        if clamped < 50 { return minRangeFeel }
        let stepped = (clamped / rangeFeelStep).rounded() * rangeFeelStep
        return GameMath.clamp(stepped, 100, maxRangeFeel)
    }

    func copyModMenuSettings() -> String {
        copyAllSettings()
    }

    func copyAllSettings() -> String {
        let duck = String(format: "%.2fx", Double(duckScale))
        let fov = String(format: "%.0f°", Double(fieldOfView))
        let bot = String(format: "%.2f m", Double(botHeight))
        let duration = mirageDurationIsUnlimited ? "Unlimited" : String(format: "%.0fs", Double(mirageDuration))
        return """
        Duck Size: \(duck)
        FOV: \(fov)
        Range Feel: \(rangeFeelLabel)
        Windows: \(windowsEnabled ? "On" : "Off")
        Window Count: \(windowCount)
        Bot Size: \(bot)
        Difficulty: \(difficulty.title)
        Bot Weapon: \(botWeapon.botTitle)
        Playstyle: \(playstyle.title)
        Rules: \(rules.title)
        Ricochet Bounces: \(maxBounces)
        Health Regen: \(healthRegen ? "On" : "Off")
        Mirage Cooldown: \(String(format: "%.0fs", Double(mirageCooldown)))
        Mirage Duration: \(duration)
        Invert Right Stick: \(invertRightStick ? "On" : "Off")
        Sound: \(soundOn ? "On" : "Off")
        Haptics: \(hapticsOn ? "On" : "Off")
        """
    }

    func resetModMenuDefaults() {
        duckScale = Self.defaultDuckScale
        fieldOfView = Self.defaultFOV
        rangeFeel = Self.defaultRangeFeel
        windowsEnabled = true
        windowCount = Self.defaultWindowCount
        botHeight = Self.defaultToyHeight
        difficulty = .tactical
        botWeapon = .carbine
        playstyle = .balanced
        rules = .threeHit
        maxBounces = 1
        healthRegen = true
        mirageCooldown = 8
        mirageDuration = 20
        invertRightStick = false
        soundOn = true
        hapticsOn = true
    }
}

// MARK: - Math helpers

enum GameMath {
    static func isFinite(_ v: SIMD3<Float>) -> Bool {
        return v.x.isFinite && v.y.isFinite && v.z.isFinite
    }

    static func safeNormalize(_ v: SIMD3<Float>, fallback: SIMD3<Float> = SIMD3<Float>(0, 0, -1)) -> SIMD3<Float> {
        guard isFinite(v) else { return fallback }
        let l = simd_length(v)
        guard l.isFinite, l > 1e-5 else { return fallback }
        return v / l
    }

    static func position(of m: simd_float4x4) -> SIMD3<Float> {
        return SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    static func cameraForward(_ m: simd_float4x4) -> SIMD3<Float> {
        return safeNormalize(SIMD3<Float>(-m.columns.2.x, -m.columns.2.y, -m.columns.2.z))
    }

    static func cameraRight(_ m: simd_float4x4) -> SIMD3<Float> {
        return safeNormalize(SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z), fallback: SIMD3<Float>(1, 0, 0))
    }

    static func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
        if !x.isFinite { return lo }
        return min(max(x, lo), hi)
    }

    /// Rotate a direction by small yaw/pitch offsets (radians).
    static func jitter(_ dir: SIMD3<Float>, yaw: Float, pitch: Float) -> SIMD3<Float> {
        let qy = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        let right = safeNormalize(simd_cross(dir, SIMD3<Float>(0, 1, 0)), fallback: SIMD3<Float>(1, 0, 0))
        let qp = simd_quatf(angle: pitch, axis: right)
        return safeNormalize(qp.act(qy.act(dir)), fallback: dir)
    }

    static func randomSpread(_ dir: SIMD3<Float>, halfAngle: Float) -> SIMD3<Float> {
        let a = Float.random(in: -halfAngle...halfAngle)
        let b = Float.random(in: -halfAngle...halfAngle)
        return jitter(dir, yaw: a, pitch: b)
    }

    static func horizontalDistance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let dx = a.x - b.x
        let dz = a.z - b.z
        return sqrt(dx * dx + dz * dz)
    }

    /// Orientation that points the +Y axis of an entity along a direction.
    static func orientationAlongY(_ dir: SIMD3<Float>) -> simd_quatf {
        let d = safeNormalize(dir, fallback: SIMD3<Float>(0, 1, 0))
        let up = SIMD3<Float>(0, 1, 0)
        let dot = simd_dot(up, d)
        if dot > 0.9999 { return simd_quatf(angle: 0, axis: up) }
        if dot < -0.9999 { return simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0)) }
        return simd_quatf(from: up, to: d)
    }

    /// Yaw rotation that makes an entity's -Z axis face a horizontal direction.
    static func yawFacing(_ dir: SIMD3<Float>) -> simd_quatf {
        let d = safeNormalize(SIMD3<Float>(dir.x, 0, dir.z), fallback: SIMD3<Float>(0, 0, -1))
        let angle = atan2(-d.x, -d.z)
        return simd_quatf(angle: angle, axis: SIMD3<Float>(0, 1, 0))
    }

    static func yawPitchDirection(yaw: Float, pitch: Float) -> SIMD3<Float> {
        let cp = cos(pitch)
        return safeNormalize(SIMD3<Float>(-sin(yaw) * cp, sin(pitch), -cos(yaw) * cp))
    }
}

enum Palette {
    static let playerLime = UIColor(red: 0.55, green: 1.0, blue: 0.12, alpha: 1)
    static let playerCyan = UIColor(red: 0.12, green: 0.95, blue: 1.0, alpha: 1)
    static let playerYellow = UIColor(red: 1.0, green: 0.92, blue: 0.12, alpha: 1)
    static let playerPaints: [UIColor] = [playerLime, playerCyan, playerYellow]
    static let botMagenta = UIColor(red: 1.0, green: 0.12, blue: 0.72, alpha: 1)
    static let botOrange = UIColor(red: 1.0, green: 0.42, blue: 0.08, alpha: 1)
    static let botPaints: [UIColor] = [botMagenta, botOrange]
    static let playerTracer = playerLime
    static let botTracer = botMagenta
    static let spark = UIColor(red: 1.0, green: 0.78, blue: 0.25, alpha: 1)
    static let gold = UIColor(red: 1.0, green: 0.82, blue: 0.2, alpha: 1)
    static let visorPatrol = UIColor(red: 0.2, green: 1.0, blue: 0.45, alpha: 1)
    static let visorAlert = UIColor(red: 1.0, green: 0.7, blue: 0.1, alpha: 1)
    static let visorFiring = UIColor(red: 1.0, green: 0.15, blue: 0.1, alpha: 1)
    static let visorHit = UIColor.white
    static let visorGlint = UIColor(red: 1.0, green: 0.95, blue: 0.55, alpha: 1)
    static let portalGlow = UIColor(red: 0.35, green: 0.95, blue: 1.0, alpha: 1)
    static let arrowShaft = UIColor(red: 0.72, green: 0.52, blue: 0.28, alpha: 1)
    static let mirageGlow = UIColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 1)
    static let duckBodies: [UIColor] = [
        UIColor(red: 0.18, green: 0.62, blue: 0.28, alpha: 1),
        UIColor(red: 0.92, green: 0.78, blue: 0.18, alpha: 1),
        UIColor(red: 0.22, green: 0.48, blue: 0.92, alpha: 1),
        UIColor(red: 0.92, green: 0.32, blue: 0.22, alpha: 1),
        UIColor(red: 0.72, green: 0.42, blue: 0.88, alpha: 1)
    ]

    static func playerPaint(at index: Int) -> UIColor {
        let paints = playerPaints
        guard !paints.isEmpty else { return playerLime }
        let i = ((index % paints.count) + paints.count) % paints.count
        return paints[i]
    }

    static func botPaint(at index: Int) -> UIColor {
        let paints = botPaints
        guard !paints.isEmpty else { return botMagenta }
        let i = ((index % paints.count) + paints.count) % paints.count
        return paints[i]
    }

    static func duckBody(at index: Int) -> UIColor {
        let colors = duckBodies
        guard !colors.isEmpty else { return playerLime }
        let i = ((index % colors.count) + colors.count) % colors.count
        return colors[i]
    }
}
