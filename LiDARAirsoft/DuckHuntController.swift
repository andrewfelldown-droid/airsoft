import Foundation
import UIKit
import RealityKit
import simd

enum HuntKind {
    case ducks
    case geckos
}

/// Procedural ducks or geckos that hunt inside the scanned room / hallway volume.
final class DuckHuntController {
    let root = Entity()

    private enum DuckLook: Hashable {
        case mallardDrake
        case mallardHen
        case golden
    }

    fileprivate struct DuckPalette {
        var body: UIColor
        var breast: UIColor
        var head: UIColor
        var neckRing: UIColor
        var wing: UIColor
        var speculum: UIColor
        var speculumBar: UIColor
        var bill: UIColor
        var feet: UIColor
        var eye: UIColor
        var catchlight: UIColor
        var pop: UIColor
    }

    private struct Duck {
        var netID: Int
        var lookIndex: Int
        var entity: Entity
        var leftWing: Entity
        var rightWing: Entity
        var hitbox: ModelEntity
        var position: SIMD3<Float>
        var velocity: SIMD3<Float>
        var wanderTheta: Float
        var wanderPhi: Float
        var orbitSign: Float
        var preferredHeight: Float
        var flap: Float
        var bank: Float
        var alive: Bool
        var radius: Float
        var color: UIColor
        var probeAge: Float
        var avoid: SIMD3<Float>
        var replicaTarget: SIMD3<Float>
    }

    private enum GeckoPhase {
        case cling
        case jump
        case falling
    }

    private struct Gecko {
        var netID: Int
        var lookIndex: Int
        var entity: Entity
        var hitbox: ModelEntity
        var position: SIMD3<Float>
        var velocity: SIMD3<Float>
        var wallPoint: SIMD3<Float>
        var wallNormal: SIMD3<Float>
        var jumpStart: SIMD3<Float>
        var jumpEnd: SIMD3<Float>
        var jumpEndNormal: SIMD3<Float>
        var jumpAge: Float
        var jumpDuration: Float
        var jumpArc: Float
        var pause: Float
        var phase: GeckoPhase
        var scored: Bool
        var radius: Float
        var color: UIColor
        var crawl: Float
        var replicaTarget: SIMD3<Float>
    }

    struct WallSpot {
        var point: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    private struct FlightVolume {
        var minB: SIMD3<Float>
        var maxB: SIMD3<Float>
        var floorY: Float
        var ceilingY: Float
        var center: SIMD3<Float>
        var valid: Bool
    }

    private var ducks: [Duck] = []
    private var geckos: [Gecko] = []
    private var wallSpots: [WallSpot] = []
    private(set) var wave: Int = 1
    private(set) var score: Int = 0
    private(set) var streak: Int = 0
    private(set) var aliveCount: Int = 0
    private var running = false
    private var waveClearTimer: Float = 0
    private var colorIndex = 0
    private var awaitingFirstWave = false
    private var duckScale: Float = GameSettings.defaultDuckScale
    private var fieldOfView: Float = GameSettings.defaultFOV
    private var volume = FlightVolume(
        minB: SIMD3<Float>(-3, 0, -3),
        maxB: SIMD3<Float>(3, 2.4, 3),
        floorY: 0,
        ceilingY: 2.4,
        center: SIMD3<Float>(0, 1.2, 0),
        valid: false
    )
    private var volumeAge: Float = 99
    private var wallRefreshAge: Float = 99
    private var probeBudget: Int = 0
    private var huntKind: HuntKind = .ducks
    private var nextNetID = 1
    private var replicaMode = false
    private var coopRoundMode = false
    private let meshes = DuckMeshCache()
    private let geckoMeshes = GeckoMeshCache()
    private var materialsByLook: [DuckLook: DuckMaterialSet] = [:]
    private var geckoMaterials: [GeckoMaterialSet] = []
    private var clearHitboxMaterial: UnlitMaterial

    var candidatePoints: (() -> [SIMD3<Float>])?
    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var ceilingAbove: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?
    var worldHit: ((SIMD3<Float>, SIMD3<Float>, Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)?)?
    var wallSpotsProvider: (() -> [WallSpot])?
    var onPop: ((SIMD3<Float>, UIColor) -> Void)?
    var onWaveStart: ((Int, Int) -> Void)?
    var onMissed: (() -> Void)?

    init() {
        root.name = "duck-hunt"
        root.isEnabled = false
        var clear = UnlitMaterial(color: UIColor.clear)
        clear.blending = .transparent(opacity: .init(floatLiteral: 0.0))
        clearHitboxMaterial = clear
        materialsByLook[.mallardDrake] = DuckMaterialSet(palette: Self.palette(for: .mallardDrake))
        materialsByLook[.mallardHen] = DuckMaterialSet(palette: Self.palette(for: .mallardHen))
        materialsByLook[.golden] = DuckMaterialSet(palette: Self.palette(for: .golden))
        geckoMaterials = [
            GeckoMaterialSet(body: UIColor(red: 0.28, green: 0.72, blue: 0.32, alpha: 1),
                             belly: UIColor(red: 0.78, green: 0.90, blue: 0.42, alpha: 1),
                             accent: UIColor(red: 0.16, green: 0.42, blue: 0.22, alpha: 1)),
            GeckoMaterialSet(body: UIColor(red: 0.22, green: 0.58, blue: 0.62, alpha: 1),
                             belly: UIColor(red: 0.72, green: 0.88, blue: 0.78, alpha: 1),
                             accent: UIColor(red: 0.12, green: 0.32, blue: 0.38, alpha: 1)),
            GeckoMaterialSet(body: UIColor(red: 0.78, green: 0.52, blue: 0.18, alpha: 1),
                             belly: UIColor(red: 0.94, green: 0.82, blue: 0.42, alpha: 1),
                             accent: UIColor(red: 0.48, green: 0.28, blue: 0.10, alpha: 1))
        ]
    }

    var isRunning: Bool { running }

    func start() {
        start(kind: .ducks)
    }

    func start(kind: HuntKind) {
        huntKind = kind
        running = true
        root.isEnabled = true
        wave = 1
        score = 0
        streak = 0
        awaitingFirstWave = true
        volumeAge = 99
        wallRefreshAge = 99
        nextNetID = 1
        replicaMode = false
        coopRoundMode = false
    }

    func startReplica(kind: HuntKind) {
        huntKind = kind
        running = true
        root.isEnabled = true
        wave = 1
        score = 0
        streak = 0
        awaitingFirstWave = false
        volumeAge = 99
        wallRefreshAge = 99
        replicaMode = true
        coopRoundMode = true
        clearAll()
    }

    func setCoopRoundMode(_ on: Bool) {
        coopRoundMode = on
        if on { replicaMode = false }
    }

    func stop() {
        running = false
        clearAll()
        root.isEnabled = false
        wave = 1
        score = 0
        streak = 0
        waveClearTimer = 0
        awaitingFirstWave = false
        wallSpots.removeAll()
        replicaMode = false
        coopRoundMode = false
        nextNetID = 1
    }

    func clearAll() {
        for d in ducks { d.entity.removeFromParent() }
        ducks.removeAll()
        for g in geckos { g.entity.removeFromParent() }
        geckos.removeAll()
        aliveCount = 0
    }

    func applyTuning(scale: Float, fov: Float) {
        let nextScale = GameMath.clamp(scale, GameSettings.minDuckScale, GameSettings.maxDuckScale)
        let nextFOV = GameMath.clamp(fov, GameSettings.minFOV, GameSettings.maxFOV)
        if abs(nextScale - duckScale) < 0.0001 && abs(nextFOV - fieldOfView) < 0.0001 {
            return
        }
        duckScale = nextScale
        fieldOfView = nextFOV
        refreshLiveTargetScales()
    }

    func contains(_ entity: Entity) -> Bool {
        var e: Entity? = entity
        while let cur = e {
            if cur === root { return true }
            if cur.name == "duck" || cur.name == "duck-hitbox" { return true }
            if cur.name == "gecko" || cur.name == "gecko-hitbox" { return true }
            e = cur.parent
        }
        return false
    }

    func sphereHit(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Entity? {
        var best: Entity? = nil
        var bestD = Float.greatestFiniteMagnitude
        for d in ducks where d.alive {
            let c = d.entity.position(relativeTo: nil)
            let dist = segmentDistance(point: c, a: a, b: b)
            if dist <= d.radius && dist < bestD {
                bestD = dist
                best = d.hitbox
            }
        }
        for g in geckos where !g.scored {
            let c = g.entity.position(relativeTo: nil)
            let dist = segmentDistance(point: c, a: a, b: b)
            if dist <= g.radius && dist < bestD {
                bestD = dist
                best = g.hitbox
            }
        }
        return best
    }

    @discardableResult
    func applyHit(to entity: Entity) -> Bool {
        if let idx = ducks.firstIndex(where: { $0.alive && ($0.hitbox === entity || $0.entity === entity || entity.parent === $0.entity) }) {
            ducks[idx].alive = false
            let p = ducks[idx].entity.position(relativeTo: nil)
            let color = ducks[idx].color
            ducks[idx].entity.removeFromParent()
            score += 100 + streak * 25
            streak += 1
            refreshAliveCount()
            onPop?(p, color)
            return true
        }
        if let idx = geckos.firstIndex(where: { !$0.scored && ($0.hitbox === entity || $0.entity === entity || entity.parent === $0.entity) }) {
            geckos[idx].scored = true
            geckos[idx].phase = .falling
            geckos[idx].velocity = SIMD3<Float>(
                Float.random(in: -0.35...0.35),
                Float.random(in: -0.15...0.25),
                Float.random(in: -0.35...0.35)
            )
            let p = geckos[idx].entity.position(relativeTo: nil)
            let color = geckos[idx].color
            score += 120 + streak * 25
            streak += 1
            refreshAliveCount()
            onPop?(p, color)
            return true
        }
        return false
    }

    func noteMiss() {
        streak = 0
        onMissed?()
    }

    func update(dt rawDt: Float, playerPosition: SIMD3<Float>) {
        guard running else { return }
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }
        if replicaMode {
            updateReplica(dt: dt)
            return
        }
        probeBudget = 42
        refreshVolumeIfNeeded(dt: dt, player: playerPosition)
        if huntKind == .geckos {
            refreshWallsIfNeeded(dt: dt, player: playerPosition)
        }

        if awaitingFirstWave {
            awaitingFirstWave = false
            spawnWave(around: playerPosition)
        }

        if huntKind == .ducks {
            updateDucks(dt: dt, player: playerPosition)
        } else {
            updateGeckos(dt: dt, player: playerPosition)
        }
        ducks.removeAll { !$0.alive }
        geckos.removeAll { gecko in
            if gecko.phase == .falling && gecko.scored {
                if let floor = surfaceBelow?(gecko.position), gecko.position.y <= floor.y + 0.04 {
                    gecko.entity.removeFromParent()
                    return true
                }
                if gecko.position.y < volume.floorY - 0.8 {
                    gecko.entity.removeFromParent()
                    return true
                }
            }
            return false
        }
        refreshAliveCount()

        if aliveCount == 0 {
            if coopRoundMode { return }
            waveClearTimer += dt
            if waveClearTimer > 1.4 {
                waveClearTimer = 0
                wave += 1
                spawnWave(around: playerPosition)
            }
        } else {
            waveClearTimer = 0
        }
    }

    func targetID(for entity: Entity) -> Int? {
        if let duck = ducks.first(where: { $0.alive && ($0.hitbox === entity || $0.entity === entity || entity.parent === $0.entity) }) {
            return duck.netID
        }
        if let gecko = geckos.first(where: { !$0.scored && ($0.hitbox === entity || $0.entity === entity || entity.parent === $0.entity) }) {
            return gecko.netID
        }
        return nil
    }

    @discardableResult
    func applyHit(id: Int) -> Bool {
        if let idx = ducks.firstIndex(where: { $0.alive && $0.netID == id }) {
            return applyHit(to: ducks[idx].hitbox)
        }
        if let idx = geckos.firstIndex(where: { !$0.scored && $0.netID == id }) {
            return applyHit(to: geckos[idx].hitbox)
        }
        return false
    }

    func snapshot() -> HuntNetSnapshot {
        var targets: [HuntNetTarget] = []
        targets.reserveCapacity(ducks.count + geckos.count)
        for d in ducks {
            let q = d.entity.orientation(relativeTo: nil)
            let p = d.entity.position(relativeTo: nil)
            targets.append(HuntNetTarget(id: d.netID, kind: "duck", x: p.x, y: p.y, z: p.z,
                                         qx: q.imag.x, qy: q.imag.y, qz: q.imag.z, qw: q.real,
                                         alive: d.alive, scored: !d.alive, look: d.lookIndex))
        }
        for g in geckos {
            let q = g.entity.orientation(relativeTo: nil)
            let p = g.entity.position(relativeTo: nil)
            targets.append(HuntNetTarget(id: g.netID, kind: "gecko", x: p.x, y: p.y, z: p.z,
                                         qx: q.imag.x, qy: q.imag.y, qz: q.imag.z, qw: q.real,
                                         alive: !g.scored, scored: g.scored, look: g.lookIndex))
        }
        return HuntNetSnapshot(wave: wave, kind: huntKind == .geckos ? "geckos" : "ducks", targets: targets, alive: aliveCount)
    }

    func applyReplicaSnapshot(_ snap: HuntNetSnapshot) {
        guard replicaMode else { return }
        wave = snap.wave
        huntKind = snap.kind == "geckos" ? .geckos : .ducks
        var seen = Set<Int>()
        for t in snap.targets {
            seen.insert(t.id)
            let pos = SIMD3<Float>(t.x, t.y, t.z)
            if t.kind == "duck" {
                if let idx = ducks.firstIndex(where: { $0.netID == t.id }) {
                    ducks[idx].replicaTarget = pos
                    ducks[idx].alive = t.alive
                    if !t.alive {
                        ducks[idx].entity.removeFromParent()
                    }
                } else if t.alive {
                    spawnReplicaDuck(id: t.id, look: t.look, at: pos)
                }
            } else {
                if let idx = geckos.firstIndex(where: { $0.netID == t.id }) {
                    geckos[idx].replicaTarget = pos
                    geckos[idx].scored = t.scored
                    if t.scored { geckos[idx].phase = .falling }
                } else if t.alive {
                    spawnReplicaGecko(id: t.id, look: t.look, at: pos)
                }
            }
        }
        ducks.removeAll { duck in
            if !seen.contains(duck.netID) || !duck.alive {
                duck.entity.removeFromParent()
                return true
            }
            return false
        }
        geckos.removeAll { gecko in
            if !seen.contains(gecko.netID) {
                gecko.entity.removeFromParent()
                return true
            }
            return false
        }
        refreshAliveCount()
    }

    private func updateReplica(dt: Float) {
        let k = min(1, dt * 10)
        for i in ducks.indices where ducks[i].alive {
            let next = ducks[i].position + (ducks[i].replicaTarget - ducks[i].position) * k
            ducks[i].position = next
            ducks[i].entity.setPosition(next, relativeTo: nil)
        }
        for i in geckos.indices {
            let next = geckos[i].position + (geckos[i].replicaTarget - geckos[i].position) * k
            geckos[i].position = next
            geckos[i].entity.setPosition(next, relativeTo: nil)
        }
        refreshAliveCount()
    }

    private func spawnReplicaDuck(id: Int, look: Int, at origin: SIMD3<Float>) {
        let lookKind = duckLook(at: look)
        let palette = Self.palette(for: lookKind)
        let built = makeDuck(look: lookKind)
        let scale = visualScale()
        built.entity.scale = SIMD3<Float>(repeating: scale)
        built.entity.setPosition(origin, relativeTo: nil)
        root.addChild(built.entity)
        ducks.append(Duck(netID: id, lookIndex: look, entity: built.entity, leftWing: built.left, rightWing: built.right,
                          hitbox: built.hitbox, position: origin, velocity: .zero, wanderTheta: 0, wanderPhi: 0,
                          orbitSign: 1, preferredHeight: origin.y, flap: 0, bank: 0, alive: true,
                          radius: 0.11 * scale, color: palette.pop, probeAge: 0, avoid: .zero, replicaTarget: origin))
    }

    private func spawnReplicaGecko(id: Int, look: Int, at origin: SIMD3<Float>) {
        let mats = geckoMaterials[abs(look) % geckoMaterials.count]
        let built = makeGecko(materials: mats)
        let scale = visualScale()
        built.entity.scale = SIMD3<Float>(repeating: scale)
        built.entity.setPosition(origin, relativeTo: nil)
        root.addChild(built.entity)
        geckos.append(Gecko(netID: id, lookIndex: look, entity: built.entity, hitbox: built.hitbox, position: origin,
                            velocity: .zero, wallPoint: origin, wallNormal: SIMD3<Float>(0, 0, 1), jumpStart: origin,
                            jumpEnd: origin, jumpEndNormal: SIMD3<Float>(0, 0, 1), jumpAge: 0, jumpDuration: 0.6,
                            jumpArc: 0.28, pause: 1, phase: .cling, scored: false, radius: 0.10 * scale,
                            color: mats.pop, crawl: 0, replicaTarget: origin))
    }

    // MARK: - Ducks

    private func updateDucks(dt: Float, player: SIMD3<Float>) {
        let cruise = 1.15 + Float(wave) * 0.04
        for i in ducks.indices {
            guard ducks[i].alive else { continue }
            ducks[i].flap += dt * 13
            ducks[i].wanderTheta += dt * Float.random(in: 0.55...1.15) * ducks[i].orbitSign
            ducks[i].wanderPhi += dt * Float.random(in: -0.35...0.35)
            ducks[i].probeAge += dt

            var desired = wanderDirection(for: ducks[i])
            desired += orbitSteer(for: ducks[i], player: player)
            desired += separationSteer(index: i)
            desired += containmentSteer(position: ducks[i].position)
            desired += avoidPlayerDive(position: ducks[i].position, velocity: ducks[i].velocity, player: player)

            if ducks[i].probeAge > 0.08 {
                ducks[i].probeAge = 0
                ducks[i].avoid = obstacleAvoidance(from: ducks[i].position, velocity: ducks[i].velocity)
            }
            desired += ducks[i].avoid * 1.85

            let floorY = localFloor(at: ducks[i].position)
            let ceilY = localCeiling(at: ducks[i].position)
            let minY = floorY + 0.48
            let maxY = max(minY + 0.25, ceilY - 0.32)
            let targetY = GameMath.clamp(floorY + ducks[i].preferredHeight, minY, maxY)
            desired.y += (targetY - ducks[i].position.y) * 1.35
            if ducks[i].position.y < minY { desired.y += 1.6 }
            if ducks[i].position.y > maxY { desired.y -= 1.6 }

            desired = GameMath.safeNormalize(desired, fallback: ducks[i].velocity)
            var vel = ducks[i].velocity
            let steer = desired * cruise - vel
            vel += steer * min(1, dt * 2.4)
            let speed = simd_length(vel)
            if speed > cruise * 1.35 {
                vel *= (cruise * 1.35) / max(speed, 1e-4)
            } else if speed < cruise * 0.55 {
                vel = GameMath.safeNormalize(vel, fallback: desired) * (cruise * 0.55)
            }

            var next = ducks[i].position + vel * dt
            next = resolveFlightCollision(from: ducks[i].position, to: next, velocity: &vel)
            next.y = GameMath.clamp(next.y, minY, maxY)
            next = clampToVolume(next, inset: 0.28)

            let prevVel = ducks[i].velocity
            ducks[i].velocity = vel
            ducks[i].position = next
            ducks[i].entity.setPosition(next, relativeTo: nil)

            let flatPrev = SIMD3<Float>(prevVel.x, 0, prevVel.z)
            let flatNow = SIMD3<Float>(vel.x, 0, vel.z)
            let yawRate = signedYawRate(from: flatPrev, to: flatNow)
            let targetBank = GameMath.clamp(-yawRate * 0.55, -0.62, 0.62)
            ducks[i].bank += (targetBank - ducks[i].bank) * min(1, dt * 6)
            ducks[i].entity.setOrientation(flightOrientation(forward: vel, bank: ducks[i].bank), relativeTo: nil)

            let flap = sin(ducks[i].flap) * 0.7
            ducks[i].leftWing.orientation = simd_quatf(angle: flap, axis: SIMD3<Float>(0, 0, 1))
            ducks[i].rightWing.orientation = simd_quatf(angle: -flap, axis: SIMD3<Float>(0, 0, 1))
        }
    }

    private func wanderDirection(for duck: Duck) -> SIMD3<Float> {
        let heading = GameMath.safeNormalize(SIMD3<Float>(duck.velocity.x, 0, duck.velocity.z), fallback: SIMD3<Float>(0, 0, -1))
        let side = SIMD3<Float>(-heading.z, 0, heading.x)
        let wander = heading * 1.15
            + side * sin(duck.wanderTheta) * 0.95
            + SIMD3<Float>(0, sin(duck.wanderPhi) * 0.22, 0)
        return wander
    }

    private func orbitSteer(for duck: Duck, player: SIMD3<Float>) -> SIMD3<Float> {
        let center = volume.valid ? volume.center : player
        var radial = duck.position - center
        radial.y = 0
        let dist = simd_length(radial)
        let radialDir = GameMath.safeNormalize(radial, fallback: SIMD3<Float>(1, 0, 0))
        let tangent = SIMD3<Float>(-radialDir.z, 0, radialDir.x) * duck.orbitSign
        let preferred = preferredOrbitRadius()
        let radialError = dist - preferred
        return tangent * 1.15 - radialDir * GameMath.clamp(radialError * 0.55, -0.9, 0.9)
    }

    private func separationSteer(index: Int) -> SIMD3<Float> {
        var push = SIMD3<Float>(repeating: 0)
        let p = ducks[index].position
        for j in ducks.indices where j != index && ducks[j].alive {
            let delta = p - ducks[j].position
            let d = simd_length(delta)
            if d > 0.02 && d < 0.72 {
                push += (delta / d) * ((0.72 - d) / 0.72)
            }
        }
        return push * 0.85
    }

    private func containmentSteer(position: SIMD3<Float>) -> SIMD3<Float> {
        guard volume.valid else { return .zero }
        var steer = SIMD3<Float>(repeating: 0)
        let inset: Float = 0.42
        if position.x < volume.minB.x + inset { steer.x += 1.4 }
        if position.x > volume.maxB.x - inset { steer.x -= 1.4 }
        if position.z < volume.minB.z + inset { steer.z += 1.4 }
        if position.z > volume.maxB.z - inset { steer.z -= 1.4 }
        return steer
    }

    private func avoidPlayerDive(position: SIMD3<Float>, velocity: SIMD3<Float>, player: SIMD3<Float>) -> SIMD3<Float> {
        let delta = player - position
        let dist = simd_length(delta)
        guard dist.isFinite, dist > 0.05 else { return SIMD3<Float>(0, 0.4, 0) }
        let toPlayer = delta / dist
        let heading = GameMath.safeNormalize(velocity, fallback: SIMD3<Float>(0, 0, -1))
        let closing = simd_dot(heading, toPlayer)
        var steer = SIMD3<Float>(repeating: 0)
        if dist < 2.4 && closing > 0.18 {
            let away = -toPlayer
            var tangent = simd_cross(SIMD3<Float>(0, 1, 0), away)
            tangent = GameMath.safeNormalize(tangent, fallback: SIMD3<Float>(1, 0, 0))
            steer += tangent * 1.6 + away * 1.1
            steer.y += 0.25
        } else if dist < 1.35 {
            steer += GameMath.safeNormalize(position - player, fallback: SIMD3<Float>(0, 0, 1)) * 1.4
        }
        return steer
    }

    private func obstacleAvoidance(from position: SIMD3<Float>, velocity: SIMD3<Float>) -> SIMD3<Float> {
        let heading = GameMath.safeNormalize(velocity, fallback: SIMD3<Float>(0, 0, -1))
        var avoid = SIMD3<Float>(repeating: 0)
        if let hit = probe(origin: position, direction: heading, length: 0.85) {
            let n = GameMath.safeNormalize(hit.normal, fallback: -heading)
            var slide = simd_cross(n, SIMD3<Float>(0, 1, 0))
            if simd_length(slide) < 0.08 {
                slide = simd_cross(n, SIMD3<Float>(1, 0, 0))
            }
            slide = GameMath.safeNormalize(slide, fallback: SIMD3<Float>(1, 0, 0))
            if simd_dot(slide, heading) < 0 { slide = -slide }
            avoid += n * 1.5 + slide * 1.1
        }
        let right = GameMath.safeNormalize(simd_cross(heading, SIMD3<Float>(0, 1, 0)), fallback: SIMD3<Float>(1, 0, 0))
        if let hit = probe(origin: position, direction: GameMath.safeNormalize(heading + right * 0.55), length: 0.55) {
            avoid += GameMath.safeNormalize(hit.normal, fallback: -right) * 0.7
        }
        if let hit = probe(origin: position, direction: GameMath.safeNormalize(heading - right * 0.55), length: 0.55) {
            avoid += GameMath.safeNormalize(hit.normal, fallback: right) * 0.7
        }
        if let hit = probe(origin: position, direction: SIMD3<Float>(0, 1, 0), length: 0.42) {
            avoid.y -= 0.9
            _ = hit
        }
        if let hit = probe(origin: position, direction: SIMD3<Float>(0, -1, 0), length: 0.42) {
            avoid.y += 0.9
            _ = hit
        }
        return avoid
    }

    private func resolveFlightCollision(from start: SIMD3<Float>, to end: SIMD3<Float>, velocity: inout SIMD3<Float>) -> SIMD3<Float> {
        let delta = end - start
        let dist = simd_length(delta)
        guard dist > 1e-4 else { return end }
        let dir = delta / dist
        if let hit = probe(origin: start, direction: dir, length: dist + 0.16) {
            let n = GameMath.safeNormalize(hit.normal, fallback: -dir)
            var slide = velocity - n * simd_dot(velocity, n)
            if simd_length(slide) < 0.12 {
                slide = simd_cross(n, SIMD3<Float>(0, 1, 0))
            }
            velocity = GameMath.safeNormalize(slide, fallback: n) * max(0.7, simd_length(velocity) * 0.82) + n * 0.35
            return hit.point + n * 0.18
        }
        return end
    }

    // MARK: - Geckos

    private func updateGeckos(dt: Float, player: SIMD3<Float>) {
        for i in geckos.indices {
            geckos[i].crawl += dt
            switch geckos[i].phase {
            case .cling:
                geckos[i].pause -= dt
                let n = GameMath.safeNormalize(geckos[i].wallNormal, fallback: SIMD3<Float>(0, 0, 1))
                let tangent = wallTangent(normal: n, seed: geckos[i].crawl)
                let cling = geckos[i].wallPoint + n * 0.035
                geckos[i].position = cling
                geckos[i].entity.setPosition(cling, relativeTo: nil)
                geckos[i].entity.setOrientation(orientationOnWall(normal: n, tangent: tangent), relativeTo: nil)
                if geckos[i].pause <= 0 && !geckos[i].scored {
                    beginGeckoJump(index: i, player: player)
                }
            case .jump:
                geckos[i].jumpAge += dt
                let u = GameMath.clamp(geckos[i].jumpAge / max(0.18, geckos[i].jumpDuration), 0, 1)
                var p = geckos[i].jumpStart + (geckos[i].jumpEnd - geckos[i].jumpStart) * u
                p.y += 4 * geckos[i].jumpArc * u * (1 - u)
                let aheadU = min(1, u + 0.04)
                var ahead = geckos[i].jumpStart + (geckos[i].jumpEnd - geckos[i].jumpStart) * aheadU
                ahead.y += 4 * geckos[i].jumpArc * aheadU * (1 - aheadU)
                geckos[i].velocity = (ahead - p) / max(dt, 0.016)
                geckos[i].position = p
                geckos[i].entity.setPosition(p, relativeTo: nil)
                geckos[i].entity.setOrientation(flightOrientation(forward: geckos[i].velocity, bank: 0), relativeTo: nil)
                if u >= 1 {
                    landGecko(index: i)
                }
            case .falling:
                geckos[i].velocity.y -= 9.8 * dt
                var next = geckos[i].position + geckos[i].velocity * dt
                if let hit = probe(origin: geckos[i].position, direction: SIMD3<Float>(0, -1, 0), length: max(0.08, geckos[i].position.y - next.y + 0.05)) {
                    next = hit.point + SIMD3<Float>(0, 0.02, 0)
                    geckos[i].velocity = .zero
                } else if let floor = surfaceBelow?(next), next.y <= floor.y + 0.03 {
                    next.y = floor.y + 0.03
                    geckos[i].velocity = .zero
                }
                geckos[i].position = next
                geckos[i].entity.setPosition(next, relativeTo: nil)
                geckos[i].entity.setOrientation(flightOrientation(forward: SIMD3<Float>(0.1, -1, 0.05), bank: 0.4), relativeTo: nil)
            }
        }
    }

    private func beginGeckoJump(index: Int, player: SIMD3<Float>) {
        guard let dest = pickWallSpot(from: geckos[index].wallPoint, avoiding: player) else {
            geckos[index].pause = Float.random(in: 0.7...1.4)
            return
        }
        let startN = GameMath.safeNormalize(geckos[index].wallNormal, fallback: SIMD3<Float>(0, 0, 1))
        let endN = GameMath.safeNormalize(dest.normal, fallback: SIMD3<Float>(0, 0, 1))
        let start = geckos[index].wallPoint + startN * 0.05
        let end = dest.point + endN * 0.05
        let dist = simd_distance(start, end)
        geckos[index].phase = .jump
        geckos[index].jumpStart = start
        geckos[index].jumpEnd = end
        geckos[index].jumpEndNormal = endN
        geckos[index].jumpAge = 0
        geckos[index].jumpDuration = GameMath.clamp(dist / 2.4, 0.42, 1.15)
        geckos[index].jumpArc = GameMath.clamp(0.18 + dist * 0.12, 0.18, 0.55)
    }

    private func landGecko(index: Int) {
        let n = GameMath.safeNormalize(geckos[index].jumpEndNormal, fallback: SIMD3<Float>(0, 0, 1))
        let point = geckos[index].jumpEnd - n * 0.05
        geckos[index].phase = .cling
        geckos[index].wallPoint = point
        geckos[index].wallNormal = n
        geckos[index].position = point + n * 0.035
        geckos[index].pause = Float.random(in: 0.85...2.1)
        geckos[index].entity.setPosition(geckos[index].position, relativeTo: nil)
        geckos[index].entity.setOrientation(orientationOnWall(normal: n, tangent: wallTangent(normal: n, seed: geckos[index].crawl)), relativeTo: nil)
    }

    private func pickWallSpot(from current: SIMD3<Float>, avoiding player: SIMD3<Float>) -> WallSpot? {
        if wallSpots.isEmpty { refreshWallCache(player: player) }
        var best: WallSpot? = nil
        var bestScore = -Float.greatestFiniteMagnitude
        for spot in wallSpots {
            let d = simd_distance(spot.point, current)
            if d < 0.55 || d > 4.8 { continue }
            if simd_distance(spot.point, player) < 0.7 { continue }
            let score = d + Float.random(in: 0...0.8)
            if score > bestScore {
                bestScore = score
                best = spot
            }
        }
        return best ?? wallSpots.randomElement()
    }

    // MARK: - Spawning

    private func spawnWave(around player: SIMD3<Float>? = nil) {
        for d in ducks { d.entity.removeFromParent() }
        ducks.removeAll()
        for g in geckos { g.entity.removeFromParent() }
        geckos.removeAll()
        let playerPos = player ?? SIMD3<Float>(0, 1.4, 0)
        probeBudget = 64
        refreshVolumeIfNeeded(dt: 1, player: playerPos)
        if huntKind == .geckos {
            refreshWallCache(player: playerPos)
            let geckoCount = min(8, 4 + wave)
            onWaveStart?(wave, geckoCount)
            for i in 0..<geckoCount {
                spawnGecko(index: i, player: playerPos)
            }
        } else {
            let duckCount = min(7, 3 + wave)
            onWaveStart?(wave, duckCount)
            for i in 0..<duckCount {
                spawnDuck(index: i, player: playerPos)
            }
        }
        refreshAliveCount()
    }

    private func spawnDuck(index: Int, player: SIMD3<Float>) {
        var origin = randomFlightPoint(player: player, index: index)
        origin = clampToVolume(origin, inset: 0.38)
        let floorY = localFloor(at: origin)
        origin.y = GameMath.clamp(floorY + Float.random(in: 0.85...1.55), floorY + 0.55, localCeiling(at: origin) - 0.35)

        let look = duckLook(at: colorIndex)
        colorIndex += 1
        let palette = Self.palette(for: look)
        let built = makeDuck(look: look)
        let scale = visualScale()
        built.entity.scale = SIMD3<Float>(repeating: scale)
        built.entity.setPosition(origin, relativeTo: nil)
        root.addChild(built.entity)

        let orbit: Float = (index % 2 == 0) ? 1 : -1
        var vel = SIMD3<Float>(orbit, Float.random(in: -0.08...0.08), Float.random(in: -0.4...0.4))
        vel = GameMath.safeNormalize(vel, fallback: SIMD3<Float>(1, 0, 0)) * 1.15
        let netID = nextNetID
        nextNetID += 1
        ducks.append(Duck(netID: netID,
                          lookIndex: max(0, colorIndex - 1),
                          entity: built.entity,
                          leftWing: built.left,
                          rightWing: built.right,
                          hitbox: built.hitbox,
                          position: origin,
                          velocity: vel,
                          wanderTheta: Float.random(in: 0...6.28),
                          wanderPhi: Float.random(in: 0...6.28),
                          orbitSign: orbit,
                          preferredHeight: Float.random(in: 0.85...1.55),
                          flap: Float.random(in: 0...6),
                          bank: 0,
                          alive: true,
                          radius: 0.11 * scale,
                          color: palette.pop,
                          probeAge: Float(index) * 0.03,
                          avoid: .zero,
                          replicaTarget: origin))
    }

    private func spawnGecko(index: Int, player: SIMD3<Float>) {
        let spot = pickWallSpot(from: player + SIMD3<Float>(0, 0.4, 0), avoiding: player)
            ?? fallbackWallSpot(player: player, index: index)
        let n = GameMath.safeNormalize(spot.normal, fallback: SIMD3<Float>(0, 0, 1))
        let pos = spot.point + n * 0.035
        let mats = geckoMaterials[index % geckoMaterials.count]
        let built = makeGecko(materials: mats)
        let scale = visualScale()
        built.entity.scale = SIMD3<Float>(repeating: scale)
        built.entity.setPosition(pos, relativeTo: nil)
        built.entity.setOrientation(orientationOnWall(normal: n, tangent: wallTangent(normal: n, seed: Float(index))), relativeTo: nil)
        root.addChild(built.entity)
        let netID = nextNetID
        nextNetID += 1
        geckos.append(Gecko(netID: netID,
                            lookIndex: index,
                            entity: built.entity,
                            hitbox: built.hitbox,
                            position: pos,
                            velocity: .zero,
                            wallPoint: spot.point,
                            wallNormal: n,
                            jumpStart: pos,
                            jumpEnd: pos,
                            jumpEndNormal: n,
                            jumpAge: 0,
                            jumpDuration: 0.6,
                            jumpArc: 0.28,
                            pause: Float.random(in: 0.6...1.6) + Float(index) * 0.12,
                            phase: .cling,
                            scored: false,
                            radius: 0.10 * scale,
                            color: mats.pop,
                            crawl: Float.random(in: 0...6),
                            replicaTarget: pos))
    }

    private func randomFlightPoint(player: SIMD3<Float>, index: Int) -> SIMD3<Float> {
        let pts = candidatePoints?() ?? []
        if pts.count >= 2, let p = pts.randomElement() {
            var origin = p
            origin.y += Float.random(in: 0.85...1.55)
            if simd_distance(origin, player) < 1.1 {
                origin += GameMath.safeNormalize(origin - player, fallback: SIMD3<Float>(1, 0, 0)) * 1.2
            }
            return origin
        }
        let ang = Float(index) * 1.7 + Float.random(in: 0...0.6)
        let rad = Float.random(in: 1.4...2.6) * spawnDistanceScale()
        return player + SIMD3<Float>(cos(ang) * rad, Float.random(in: -0.15...0.35), sin(ang) * rad)
    }

    private func fallbackWallSpot(player: SIMD3<Float>, index: Int) -> WallSpot {
        let ang = Float(index) * 1.9
        let dir = SIMD3<Float>(cos(ang), 0, sin(ang))
        if let hit = probe(origin: player + SIMD3<Float>(0, 0.2, 0), direction: dir, length: 4.5) {
            let n = GameMath.safeNormalize(hit.normal, fallback: -dir)
            if abs(n.y) < 0.55 {
                return WallSpot(point: hit.point, normal: n)
            }
        }
        let p = clampToVolume(player + dir * 2.1 + SIMD3<Float>(0, 0.15, 0), inset: 0.2)
        return WallSpot(point: p, normal: -dir)
    }

    /// Always-available cling points on the scanned / fallback room bounds so geckos spawn even when wall classification is thin.
    private func roomBoundsWallSpots(player: SIMD3<Float>) -> [WallSpot] {
        var spots: [WallSpot] = []
        let minB = volume.valid ? volume.minB : player + SIMD3<Float>(-2.6, -1.35, -2.6)
        let maxB = volume.valid ? volume.maxB : player + SIMD3<Float>(2.6, 1.1, 2.6)
        let floorY = volume.valid ? volume.floorY : player.y - 1.35
        let heights: [Float] = [0.55, 1.05, 1.50]
        let faces: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(minB.x + 0.08, 0, (minB.z + maxB.z) * 0.5), SIMD3<Float>(1, 0, 0)),
            (SIMD3<Float>(maxB.x - 0.08, 0, (minB.z + maxB.z) * 0.5), SIMD3<Float>(-1, 0, 0)),
            (SIMD3<Float>((minB.x + maxB.x) * 0.5, 0, minB.z + 0.08), SIMD3<Float>(0, 0, 1)),
            (SIMD3<Float>((minB.x + maxB.x) * 0.5, 0, maxB.z - 0.08), SIMD3<Float>(0, 0, -1))
        ]
        let xOffsets: [Float] = [-0.7, 0, 0.7]
        for h in heights {
            let y = floorY + h
            for face in faces {
                for o in xOffsets {
                    var p = face.0
                    p.y = y
                    if abs(face.1.x) > 0.5 {
                        p.z += o
                    } else {
                        p.x += o
                    }
                    spots.append(WallSpot(point: p, normal: face.1))
                }
            }
        }
        return spots
    }

    // MARK: - Volume / probes

    private func refreshVolumeIfNeeded(dt: Float, player: SIMD3<Float>) {
        volumeAge += dt
        guard volumeAge > 0.45 else { return }
        volumeAge = 0
        let pts = candidatePoints?() ?? []
        var minB = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var maxB = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
        var floorSum: Float = 0
        var floorN: Float = 0
        for p in pts where GameMath.isFinite(p) {
            minB = simd_min(minB, p)
            maxB = simd_max(maxB, p)
            floorSum += p.y
            floorN += 1
        }
        if floorN < 4 {
            minB = player + SIMD3<Float>(-2.6, -1.35, -2.6)
            maxB = player + SIMD3<Float>(2.6, 1.1, 2.6)
            volume = FlightVolume(minB: minB, maxB: maxB, floorY: player.y - 1.35, ceilingY: player.y + 1.05, center: player, valid: true)
            return
        }
        let floorY = floorSum / floorN
        var ceilingY = floorY + 2.45
        if let ceil = ceilingAbove?(SIMD3<Float>((minB.x + maxB.x) * 0.5, floorY + 1.1, (minB.z + maxB.z) * 0.5)) {
            ceilingY = max(floorY + 1.7, ceil.y)
        }
        minB.y = floorY
        maxB.y = ceilingY
        let center = SIMD3<Float>((minB.x + maxB.x) * 0.5, (floorY + ceilingY) * 0.5, (minB.z + maxB.z) * 0.5)
        volume = FlightVolume(minB: minB, maxB: maxB, floorY: floorY, ceilingY: ceilingY, center: center, valid: true)
    }

    private func refreshWallsIfNeeded(dt: Float, player: SIMD3<Float>) {
        wallRefreshAge += dt
        guard wallRefreshAge > 1.1 else { return }
        refreshWallCache(player: player)
    }

    private func refreshWallCache(player: SIMD3<Float>) {
        wallRefreshAge = 0
        var spots = wallSpotsProvider?() ?? []
        if spots.count < 6 {
            let dirs: [SIMD3<Float>] = [
                SIMD3<Float>(1, 0, 0), SIMD3<Float>(-1, 0, 0),
                SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 0, -1),
                SIMD3<Float>(0.7, 0, 0.7), SIMD3<Float>(-0.7, 0, 0.7),
                SIMD3<Float>(0.7, 0, -0.7), SIMD3<Float>(-0.7, 0, -0.7)
            ]
            let heights: [Float] = [0.55, 1.05, 1.45]
            for h in heights {
                let origin = SIMD3<Float>(player.x, localFloor(at: player) + h, player.z)
                for dir in dirs {
                    if let hit = probe(origin: origin, direction: dir, length: 6.5) {
                        let n = GameMath.safeNormalize(hit.normal, fallback: -dir)
                        if abs(n.y) < 0.48 {
                            spots.append(WallSpot(point: hit.point, normal: n))
                        }
                    }
                }
            }
        }
        if spots.count < 8 {
            spots.append(contentsOf: roomBoundsWallSpots(player: player))
        }
        if spots.isEmpty {
            for i in 0..<8 {
                spots.append(fallbackWallSpot(player: player, index: i))
            }
        }
        wallSpots = spots.map { spot in
            var n = GameMath.safeNormalize(spot.normal, fallback: SIMD3<Float>(0, 0, 1))
            if simd_dot(n, player - spot.point) < 0 { n = -n }
            n.y = 0
            n = GameMath.safeNormalize(n, fallback: SIMD3<Float>(0, 0, 1))
            return WallSpot(point: spot.point, normal: n)
        }
    }

    private func probe(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        guard probeBudget > 0 else { return nil }
        probeBudget -= 1
        return worldHit?(origin, direction, length)
    }

    private func localFloor(at p: SIMD3<Float>) -> Float {
        if let floor = surfaceBelow?(p) { return floor.y }
        return volume.floorY
    }

    private func localCeiling(at p: SIMD3<Float>) -> Float {
        if let ceil = ceilingAbove?(p) { return ceil.y }
        return volume.ceilingY
    }

    private func clampToVolume(_ p: SIMD3<Float>, inset: Float) -> SIMD3<Float> {
        guard volume.valid else { return p }
        var q = p
        q.x = GameMath.clamp(q.x, volume.minB.x + inset, volume.maxB.x - inset)
        q.z = GameMath.clamp(q.z, volume.minB.z + inset, volume.maxB.z - inset)
        q.y = GameMath.clamp(q.y, volume.floorY + 0.42, volume.ceilingY - 0.28)
        return q
    }

    private func preferredOrbitRadius() -> Float {
        guard volume.valid else { return 1.6 }
        let dx = max(0.8, (volume.maxB.x - volume.minB.x) * 0.28)
        let dz = max(0.8, (volume.maxB.z - volume.minB.z) * 0.28)
        return min(dx, dz)
    }

    private func refreshAliveCount() {
        aliveCount = ducks.filter { $0.alive }.count + geckos.filter { !$0.scored }.count
    }

    private func refreshLiveTargetScales() {
        let scale = visualScale()
        for i in ducks.indices where ducks[i].alive {
            ducks[i].entity.scale = SIMD3<Float>(repeating: scale)
            ducks[i].radius = 0.11 * scale
        }
        for i in geckos.indices {
            geckos[i].entity.scale = SIMD3<Float>(repeating: scale)
            geckos[i].radius = 0.10 * scale
        }
    }

    // MARK: - Orientation helpers

    private func flightOrientation(forward: SIMD3<Float>, bank: Float) -> simd_quatf {
        let dir = GameMath.safeNormalize(forward, fallback: SIMD3<Float>(0, 0, -1))
        let yaw = atan2(-dir.x, -dir.z)
        let pitch = asin(GameMath.clamp(dir.y, -1, 1))
        let qYaw = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        let qPitch = simd_quatf(angle: -pitch, axis: SIMD3<Float>(1, 0, 0))
        let qBank = simd_quatf(angle: bank, axis: SIMD3<Float>(0, 0, 1))
        return qYaw * qPitch * qBank
    }

    private func orientationOnWall(normal: SIMD3<Float>, tangent: SIMD3<Float>) -> simd_quatf {
        let up = GameMath.safeNormalize(normal, fallback: SIMD3<Float>(0, 0, 1))
        var forward = tangent - up * simd_dot(tangent, up)
        forward = GameMath.safeNormalize(forward, fallback: GameMath.safeNormalize(simd_cross(up, SIMD3<Float>(0, 1, 0)), fallback: SIMD3<Float>(1, 0, 0)))
        let right = GameMath.safeNormalize(simd_cross(up, forward), fallback: SIMD3<Float>(1, 0, 0))
        forward = GameMath.safeNormalize(simd_cross(right, up), fallback: forward)
        var basis = matrix_identity_float3x3
        basis.columns.0 = right
        basis.columns.1 = up
        basis.columns.2 = -forward
        return simd_quatf(basis)
    }

    private func wallTangent(normal: SIMD3<Float>, seed: Float) -> SIMD3<Float> {
        let n = GameMath.safeNormalize(normal, fallback: SIMD3<Float>(0, 0, 1))
        var t = simd_cross(n, SIMD3<Float>(0, 1, 0))
        if simd_length(t) < 0.08 {
            t = simd_cross(n, SIMD3<Float>(1, 0, 0))
        }
        t = GameMath.safeNormalize(t, fallback: SIMD3<Float>(1, 0, 0))
        let bitangent = GameMath.safeNormalize(simd_cross(n, t), fallback: SIMD3<Float>(0, 1, 0))
        return GameMath.safeNormalize(t * cos(seed * 0.35) + bitangent * sin(seed * 0.35), fallback: t)
    }

    private func signedYawRate(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Float {
        let na = GameMath.safeNormalize(a, fallback: SIMD3<Float>(0, 0, -1))
        let nb = GameMath.safeNormalize(b, fallback: na)
        let crossY = na.x * nb.z - na.z * nb.x
        let dot = GameMath.clamp(simd_dot(na, nb), -1, 1)
        return atan2(crossY, dot)
    }

    // MARK: - Duck mesh (Build 9 detailed mallards)

    private func makeDuck(look: DuckLook) -> (entity: Entity, left: Entity, right: Entity, hitbox: ModelEntity) {
        let mats = materialsByLook[look] ?? DuckMaterialSet(palette: Self.palette(for: look))
        let root = Entity()
        root.name = "duck"

        let body = ModelEntity(mesh: meshes.body, materials: [mats.body])
        body.scale = SIMD3<Float>(1.15, 0.85, 1.45)
        body.name = "duck"
        root.addChild(body)

        let breast = ModelEntity(mesh: meshes.breast, materials: [mats.breast])
        breast.scale = SIMD3<Float>(1.05, 0.92, 0.88)
        breast.position = SIMD3<Float>(0, -0.012, -0.048)
        breast.name = "duck"
        root.addChild(breast)

        let neck = ModelEntity(mesh: meshes.neck, materials: [mats.neckRing])
        neck.scale = SIMD3<Float>(1.18, 0.42, 1.18)
        neck.position = SIMD3<Float>(0, 0.028, -0.062)
        neck.name = "duck"
        root.addChild(neck)

        let head = ModelEntity(mesh: meshes.head, materials: [mats.head])
        head.position = SIMD3<Float>(0, 0.045, -0.08)
        head.name = "duck"
        root.addChild(head)

        let beak = ModelEntity(mesh: meshes.beak, materials: [mats.bill])
        beak.position = SIMD3<Float>(0, 0.038, -0.12)
        beak.name = "duck"
        root.addChild(beak)

        addEye(to: root, side: 1, materials: mats)
        addEye(to: root, side: -1, materials: mats)

        let left = makeWing(side: -1, materials: mats)
        root.addChild(left)
        let right = makeWing(side: 1, materials: mats)
        root.addChild(right)

        addFoot(to: root, side: -1, material: mats.feet)
        addFoot(to: root, side: 1, material: mats.feet)

        let hitbox = ModelEntity(mesh: meshes.hitbox, materials: [clearHitboxMaterial])
        hitbox.name = "duck-hitbox"
        hitbox.generateCollisionShapes(recursive: false)
        root.addChild(hitbox)
        return (root, left, right, hitbox)
    }

    private func makeWing(side: Float, materials: DuckMaterialSet) -> Entity {
        let pivot = Entity()
        pivot.position = SIMD3<Float>(side * 0.05, 0.01, 0)
        let wing = ModelEntity(mesh: meshes.wing, materials: [materials.wing])
        wing.position = SIMD3<Float>(side * 0.05, 0, 0)
        wing.name = "duck"
        pivot.addChild(wing)

        let speculum = ModelEntity(mesh: meshes.speculum, materials: [materials.speculum])
        speculum.position = SIMD3<Float>(side * 0.058, 0.006, 0.004)
        speculum.name = "duck"
        pivot.addChild(speculum)

        let bar = ModelEntity(mesh: meshes.speculumBar, materials: [materials.speculumBar])
        bar.position = SIMD3<Float>(side * 0.056, 0.008, -0.016)
        bar.name = "duck"
        pivot.addChild(bar)
        return pivot
    }

    private func addEye(to root: Entity, side: Float, materials: DuckMaterialSet) {
        let eye = ModelEntity(mesh: meshes.eye, materials: [materials.eye])
        eye.position = SIMD3<Float>(side * 0.02, 0.055, -0.10)
        eye.name = "duck"
        root.addChild(eye)

        let highlight = ModelEntity(mesh: meshes.catchlight, materials: [materials.catchlight])
        highlight.position = SIMD3<Float>(side * 0.024, 0.058, -0.106)
        highlight.name = "duck"
        root.addChild(highlight)
    }

    private func addFoot(to root: Entity, side: Float, material: UnlitMaterial) {
        let foot = ModelEntity(mesh: meshes.foot, materials: [material])
        foot.position = SIMD3<Float>(side * 0.022, -0.052, 0.012)
        foot.name = "duck"
        root.addChild(foot)
    }

    private func makeGecko(materials: GeckoMaterialSet) -> (entity: Entity, hitbox: ModelEntity) {
        let root = Entity()
        root.name = "gecko"

        let body = ModelEntity(mesh: geckoMeshes.body, materials: [materials.body])
        body.scale = SIMD3<Float>(0.72, 0.38, 1.35)
        body.name = "gecko"
        root.addChild(body)

        let belly = ModelEntity(mesh: geckoMeshes.belly, materials: [materials.belly])
        belly.scale = SIMD3<Float>(0.62, 0.22, 1.05)
        belly.position = SIMD3<Float>(0, -0.012, 0.01)
        belly.name = "gecko"
        root.addChild(belly)

        let head = ModelEntity(mesh: geckoMeshes.head, materials: [materials.body])
        head.position = SIMD3<Float>(0, 0.01, -0.09)
        head.name = "gecko"
        root.addChild(head)

        let tail = ModelEntity(mesh: geckoMeshes.tail, materials: [materials.accent])
        tail.position = SIMD3<Float>(0, 0.004, 0.12)
        tail.name = "gecko"
        root.addChild(tail)

        addGeckoEye(to: root, side: 1, material: materials.eye)
        addGeckoEye(to: root, side: -1, material: materials.eye)
        addGeckoLeg(to: root, x: -0.045, z: -0.035, material: materials.accent)
        addGeckoLeg(to: root, x: 0.045, z: -0.035, material: materials.accent)
        addGeckoLeg(to: root, x: -0.042, z: 0.05, material: materials.accent)
        addGeckoLeg(to: root, x: 0.042, z: 0.05, material: materials.accent)

        let hitbox = ModelEntity(mesh: geckoMeshes.hitbox, materials: [clearHitboxMaterial])
        hitbox.name = "gecko-hitbox"
        hitbox.generateCollisionShapes(recursive: false)
        root.addChild(hitbox)
        return (root, hitbox)
    }

    private func addGeckoEye(to root: Entity, side: Float, material: UnlitMaterial) {
        let eye = ModelEntity(mesh: geckoMeshes.eye, materials: [material])
        eye.position = SIMD3<Float>(side * 0.022, 0.018, -0.10)
        eye.name = "gecko"
        root.addChild(eye)
    }

    private func addGeckoLeg(to root: Entity, x: Float, z: Float, material: UnlitMaterial) {
        let leg = ModelEntity(mesh: geckoMeshes.leg, materials: [material])
        leg.position = SIMD3<Float>(x, -0.012, z)
        leg.name = "gecko"
        root.addChild(leg)
    }

    private func duckLook(at index: Int) -> DuckLook {
        switch ((index % 3) + 3) % 3 {
        case 0: return .mallardDrake
        case 1: return .mallardHen
        default: return .golden
        }
    }

    private static func palette(for look: DuckLook) -> DuckPalette {
        switch look {
        case .mallardDrake:
            return DuckPalette(
                body: UIColor(red: 0.62, green: 0.48, blue: 0.30, alpha: 1),
                breast: UIColor(red: 0.62, green: 0.28, blue: 0.16, alpha: 1),
                head: UIColor(red: 0.08, green: 0.52, blue: 0.28, alpha: 1),
                neckRing: UIColor(red: 0.96, green: 0.96, blue: 0.94, alpha: 1),
                wing: UIColor(red: 0.42, green: 0.32, blue: 0.22, alpha: 1),
                speculum: UIColor(red: 0.18, green: 0.38, blue: 0.78, alpha: 1),
                speculumBar: UIColor(red: 0.94, green: 0.94, blue: 0.92, alpha: 1),
                bill: UIColor(red: 1.0, green: 0.74, blue: 0.16, alpha: 1),
                feet: UIColor(red: 1.0, green: 0.52, blue: 0.10, alpha: 1),
                eye: UIColor(red: 0.08, green: 0.07, blue: 0.06, alpha: 1),
                catchlight: .white,
                pop: UIColor(red: 0.18, green: 0.62, blue: 0.28, alpha: 1)
            )
        case .mallardHen:
            return DuckPalette(
                body: UIColor(red: 0.58, green: 0.44, blue: 0.28, alpha: 1),
                breast: UIColor(red: 0.70, green: 0.50, blue: 0.30, alpha: 1),
                head: UIColor(red: 0.50, green: 0.38, blue: 0.24, alpha: 1),
                neckRing: UIColor(red: 0.78, green: 0.66, blue: 0.46, alpha: 1),
                wing: UIColor(red: 0.40, green: 0.30, blue: 0.20, alpha: 1),
                speculum: UIColor(red: 0.22, green: 0.40, blue: 0.72, alpha: 1),
                speculumBar: UIColor(red: 0.92, green: 0.90, blue: 0.84, alpha: 1),
                bill: UIColor(red: 0.86, green: 0.52, blue: 0.18, alpha: 1),
                feet: UIColor(red: 0.92, green: 0.48, blue: 0.12, alpha: 1),
                eye: UIColor(red: 0.08, green: 0.07, blue: 0.06, alpha: 1),
                catchlight: .white,
                pop: UIColor(red: 0.72, green: 0.52, blue: 0.28, alpha: 1)
            )
        case .golden:
            return DuckPalette(
                body: UIColor(red: 0.86, green: 0.70, blue: 0.28, alpha: 1),
                breast: UIColor(red: 0.90, green: 0.58, blue: 0.22, alpha: 1),
                head: UIColor(red: 0.92, green: 0.78, blue: 0.30, alpha: 1),
                neckRing: UIColor(red: 0.98, green: 0.94, blue: 0.78, alpha: 1),
                wing: UIColor(red: 0.70, green: 0.52, blue: 0.20, alpha: 1),
                speculum: UIColor(red: 0.28, green: 0.46, blue: 0.82, alpha: 1),
                speculumBar: UIColor(red: 0.98, green: 0.96, blue: 0.88, alpha: 1),
                bill: UIColor(red: 1.0, green: 0.70, blue: 0.14, alpha: 1),
                feet: UIColor(red: 1.0, green: 0.54, blue: 0.12, alpha: 1),
                eye: UIColor(red: 0.10, green: 0.08, blue: 0.05, alpha: 1),
                catchlight: .white,
                pop: UIColor(red: 0.92, green: 0.78, blue: 0.18, alpha: 1)
            )
        }
    }

    private func visualScale() -> Float {
        let fovFactor = GameMath.clamp(GameSettings.defaultFOV / max(GameSettings.minFOV, fieldOfView), 0.72, 1.38)
        return GameMath.clamp(duckScale * fovFactor, 0.22, 1.80)
    }

    private func spawnDistanceScale() -> Float {
        return GameMath.clamp(fieldOfView / GameSettings.defaultFOV, 0.82, 1.28)
    }

    private func segmentDistance(point p: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>) -> Float {
        let ab = b - a
        let len2 = simd_length_squared(ab)
        if len2 < 1e-8 { return simd_distance(p, a) }
        let t = GameMath.clamp(simd_dot(p - a, ab) / len2, 0, 1)
        return simd_distance(p, a + ab * t)
    }
}

/// Shared duck meshes so the 60fps update loop never rebuilds MeshResource objects.
private struct DuckMeshCache {
    let body = MeshResource.generateSphere(radius: 0.07)
    let breast = MeshResource.generateSphere(radius: 0.042)
    let neck = MeshResource.generateSphere(radius: 0.022)
    let head = MeshResource.generateSphere(radius: 0.038)
    let beak = MeshResource.generateBox(size: SIMD3<Float>(0.018, 0.012, 0.04))
    let wing = MeshResource.generateBox(size: SIMD3<Float>(0.10, 0.012, 0.05), cornerRadius: 0.004)
    let speculum = MeshResource.generateBox(size: SIMD3<Float>(0.046, 0.008, 0.028), cornerRadius: 0.003)
    let speculumBar = MeshResource.generateBox(size: SIMD3<Float>(0.050, 0.006, 0.010), cornerRadius: 0.002)
    let eye = MeshResource.generateSphere(radius: 0.008)
    let catchlight = MeshResource.generateSphere(radius: 0.0032)
    let foot = MeshResource.generateBox(size: SIMD3<Float>(0.018, 0.006, 0.028), cornerRadius: 0.002)
    let hitbox = MeshResource.generateSphere(radius: 0.11)
}

private struct GeckoMeshCache {
    let body = MeshResource.generateSphere(radius: 0.055)
    let belly = MeshResource.generateSphere(radius: 0.042)
    let head = MeshResource.generateSphere(radius: 0.032)
    let tail = MeshResource.generateBox(size: SIMD3<Float>(0.018, 0.012, 0.11), cornerRadius: 0.004)
    let eye = MeshResource.generateSphere(radius: 0.008)
    let leg = MeshResource.generateBox(size: SIMD3<Float>(0.028, 0.01, 0.016), cornerRadius: 0.003)
    let hitbox = MeshResource.generateSphere(radius: 0.10)
}

private struct DuckMaterialSet {
    let body: UnlitMaterial
    let breast: UnlitMaterial
    let head: UnlitMaterial
    let neckRing: UnlitMaterial
    let wing: UnlitMaterial
    let speculum: UnlitMaterial
    let speculumBar: UnlitMaterial
    let bill: UnlitMaterial
    let feet: UnlitMaterial
    let eye: UnlitMaterial
    let catchlight: UnlitMaterial

    init(palette: DuckHuntController.DuckPalette) {
        body = UnlitMaterial(color: palette.body)
        breast = UnlitMaterial(color: palette.breast)
        head = UnlitMaterial(color: palette.head)
        neckRing = UnlitMaterial(color: palette.neckRing)
        wing = UnlitMaterial(color: palette.wing)
        speculum = UnlitMaterial(color: palette.speculum)
        speculumBar = UnlitMaterial(color: palette.speculumBar)
        bill = UnlitMaterial(color: palette.bill)
        feet = UnlitMaterial(color: palette.feet)
        eye = UnlitMaterial(color: palette.eye)
        catchlight = UnlitMaterial(color: palette.catchlight)
    }
}

private struct GeckoMaterialSet {
    let body: UnlitMaterial
    let belly: UnlitMaterial
    let accent: UnlitMaterial
    let eye: UnlitMaterial
    let pop: UIColor

    init(body: UIColor, belly: UIColor, accent: UIColor) {
        self.body = UnlitMaterial(color: body)
        self.belly = UnlitMaterial(color: belly)
        self.accent = UnlitMaterial(color: accent)
        self.eye = UnlitMaterial(color: UIColor(red: 0.08, green: 0.07, blue: 0.05, alpha: 1))
        self.pop = body
    }
}
