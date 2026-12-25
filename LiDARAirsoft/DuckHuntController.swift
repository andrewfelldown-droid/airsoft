import Foundation
import UIKit
import RealityKit
import simd

/// Procedural ducks that swoop through the scanned room / hallway volume.
final class DuckHuntController {
    let root = Entity()

    private struct Duck {
        var entity: Entity
        var leftWing: Entity
        var rightWing: Entity
        var hitbox: ModelEntity
        var origin: SIMD3<Float>
        var dest: SIMD3<Float>
        var age: Float
        var duration: Float
        var arcHeight: Float
        var flap: Float
        var alive: Bool
        var radius: Float
        var color: UIColor
    }

    private var ducks: [Duck] = []
    private(set) var wave: Int = 1
    private(set) var score: Int = 0
    private(set) var streak: Int = 0
    private(set) var aliveCount: Int = 0
    private var running = false
    private var spawnTimer: Float = 0
    private var waveClearTimer: Float = 0
    private var colorIndex = 0
    private var awaitingFirstWave = false

    var candidatePoints: (() -> [SIMD3<Float>])?
    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?
    var onPop: ((SIMD3<Float>, UIColor) -> Void)?
    var onWaveStart: ((Int, Int) -> Void)?
    var onMissed: (() -> Void)?

    init() {
        root.name = "duck-hunt"
        root.isEnabled = false
    }

    var isRunning: Bool { running }

    func start() {
        running = true
        root.isEnabled = true
        wave = 1
        score = 0
        streak = 0
        awaitingFirstWave = true
    }

    func stop() {
        running = false
        clearAll()
        root.isEnabled = false
        wave = 1
        score = 0
        streak = 0
        spawnTimer = 0
        waveClearTimer = 0
        awaitingFirstWave = false
    }

    func clearAll() {
        for d in ducks { d.entity.removeFromParent() }
        ducks.removeAll()
        aliveCount = 0
    }

    func contains(_ entity: Entity) -> Bool {
        var e: Entity? = entity
        while let cur = e {
            if cur === root { return true }
            if cur.name == "duck" || cur.name == "duck-hitbox" { return true }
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
        return best
    }

    @discardableResult
    func applyHit(to entity: Entity) -> Bool {
        guard let idx = ducks.firstIndex(where: { $0.alive && ($0.hitbox === entity || $0.entity === entity || entity.parent === $0.entity) }) else {
            return false
        }
        ducks[idx].alive = false
        let p = ducks[idx].entity.position(relativeTo: nil)
        let color = ducks[idx].color
        ducks[idx].entity.removeFromParent()
        score += 100 + streak * 25
        streak += 1
        aliveCount = ducks.filter { $0.alive }.count
        onPop?(p, color)
        return true
    }

    func noteMiss() {
        streak = 0
        onMissed?()
    }

    func nearestAimPoint(from origin: SIMD3<Float>, direction: SIMD3<Float>, maxAngle: Float) -> SIMD3<Float>? {
        let dir = GameMath.safeNormalize(direction)
        var best: SIMD3<Float>? = nil
        var bestScore = Float.greatestFiniteMagnitude
        for d in ducks where d.alive {
            let p = d.entity.position(relativeTo: nil)
            let delta = p - origin
            let dist = simd_length(delta)
            guard dist.isFinite, dist > 0.04 else { continue }
            let nd = delta / dist
            let ang = acos(GameMath.clamp(simd_dot(dir, nd), -1, 1))
            if ang > maxAngle { continue }
            let score = ang * 2.4 + dist * 0.04
            if score < bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    func update(dt rawDt: Float, playerPosition: SIMD3<Float>) {
        guard running else { return }
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }
        if awaitingFirstWave {
            awaitingFirstWave = false
            spawnWave(around: playerPosition)
        }

        for i in ducks.indices {
            guard ducks[i].alive else { continue }
            ducks[i].age += dt
            ducks[i].flap += dt * 14
            let u = GameMath.clamp(ducks[i].age / max(0.2, ducks[i].duration), 0, 1)
            let a = ducks[i].origin
            let b = ducks[i].dest
            var p = a + (b - a) * u
            p.y += sin(u * Float.pi) * ducks[i].arcHeight
            if let floor = surfaceBelow?(p) {
                p.y = max(p.y, floor.y + 0.38)
            }
            ducks[i].entity.setPosition(p, relativeTo: nil)
            let dir = GameMath.safeNormalize(b - a, fallback: SIMD3<Float>(0, 0, -1))
            ducks[i].entity.setOrientation(GameMath.yawFacing(dir), relativeTo: nil)
            let flap = sin(ducks[i].flap) * 0.7
            ducks[i].leftWing.orientation = simd_quatf(angle: flap, axis: SIMD3<Float>(0, 0, 1))
            ducks[i].rightWing.orientation = simd_quatf(angle: -flap, axis: SIMD3<Float>(0, 0, 1))
            if u >= 1 {
                ducks[i].alive = false
                ducks[i].entity.removeFromParent()
                streak = 0
            }
        }
        ducks.removeAll { !$0.alive }
        aliveCount = ducks.count

        if aliveCount == 0 {
            waveClearTimer += dt
            if waveClearTimer > 1.4 {
                waveClearTimer = 0
                wave += 1
                spawnWave(around: playerPosition)
            }
        } else {
            waveClearTimer = 0
        }
        _ = spawnTimer
    }

    private func spawnWave(around player: SIMD3<Float>? = nil) {
        let count = min(8, 3 + wave)
        let playerPos = player ?? SIMD3<Float>(0, 1.4, 0)
        onWaveStart?(wave, count)
        for i in 0..<count {
            spawnDuck(index: i, player: playerPos)
        }
        aliveCount = ducks.filter { $0.alive }.count
    }

    private func spawnDuck(index: Int, player: SIMD3<Float>) {
        let pts = candidatePoints?() ?? []
        var origin = player + SIMD3<Float>(Float.random(in: -3...3), 0.9, Float.random(in: -8.0 ... -2.0))
        var dest = player + SIMD3<Float>(Float.random(in: -3...3), 1.1, Float.random(in: 2.0...8.0))
        if pts.count >= 2 {
            let a = pts.randomElement() ?? origin
            var b = pts.randomElement() ?? dest
            var tries = 0
            while GameMath.horizontalDistance(a, b) < 2.5 && tries < 8 {
                b = pts.randomElement() ?? b
                tries += 1
            }
            origin = a
            dest = b
        }
        if let floor = surfaceBelow?(origin) { origin.y = floor.y + Float.random(in: 0.55...1.35) }
        else { origin.y = player.y - 0.4 }
        if let floor = surfaceBelow?(dest) { dest.y = floor.y + Float.random(in: 0.55...1.45) }
        else { dest.y = origin.y }

        if let los = lineOfSight, !los(origin, dest) {
            dest = origin + GameMath.safeNormalize(dest - origin) * min(6, GameMath.horizontalDistance(origin, dest))
            dest.y = origin.y
        }

        let color = Palette.duckBody(at: colorIndex)
        colorIndex += 1
        let built = makeDuck(color: color)
        built.entity.setPosition(origin, relativeTo: nil)
        root.addChild(built.entity)
        let duration = Float.random(in: 4.2...7.0) / (1.0 + Float(wave) * 0.06)
        ducks.append(Duck(entity: built.entity,
                          leftWing: built.left,
                          rightWing: built.right,
                          hitbox: built.hitbox,
                          origin: origin,
                          dest: dest,
                          age: Float(index) * 0.18,
                          duration: duration,
                          arcHeight: Float.random(in: 0.18...0.55),
                          flap: Float.random(in: 0...6),
                          alive: true,
                          radius: 0.11,
                          color: color))
    }

    private func makeDuck(color: UIColor) -> (entity: Entity, left: Entity, right: Entity, hitbox: ModelEntity) {
        let root = Entity()
        root.name = "duck"
        let body = ModelEntity(mesh: .generateSphere(radius: 0.07), materials: [UnlitMaterial(color: color)])
        body.scale = SIMD3<Float>(1.15, 0.85, 1.45)
        body.name = "duck"
        root.addChild(body)

        let head = ModelEntity(mesh: .generateSphere(radius: 0.038), materials: [UnlitMaterial(color: color)])
        head.position = SIMD3<Float>(0, 0.045, -0.08)
        head.name = "duck"
        root.addChild(head)

        let beak = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.018, 0.012, 0.04)),
                               materials: [UnlitMaterial(color: UIColor(red: 1.0, green: 0.62, blue: 0.12, alpha: 1))])
        beak.position = SIMD3<Float>(0, 0.038, -0.12)
        beak.name = "duck"
        root.addChild(beak)

        let eye = ModelEntity(mesh: .generateSphere(radius: 0.008), materials: [UnlitMaterial(color: .white)])
        eye.position = SIMD3<Float>(0.02, 0.055, -0.10)
        eye.name = "duck"
        root.addChild(eye)

        let left = Entity()
        left.position = SIMD3<Float>(-0.05, 0.01, 0)
        let leftWing = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.10, 0.012, 0.05), cornerRadius: 0.004),
                                   materials: [UnlitMaterial(color: color)])
        leftWing.position = SIMD3<Float>(-0.05, 0, 0)
        leftWing.name = "duck"
        left.addChild(leftWing)
        root.addChild(left)

        let right = Entity()
        right.position = SIMD3<Float>(0.05, 0.01, 0)
        let rightWing = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.10, 0.012, 0.05), cornerRadius: 0.004),
                                    materials: [UnlitMaterial(color: color)])
        rightWing.position = SIMD3<Float>(0.05, 0, 0)
        rightWing.name = "duck"
        right.addChild(rightWing)
        root.addChild(right)

        var clear = UnlitMaterial(color: UIColor.clear)
        clear.blending = .transparent(opacity: .init(floatLiteral: 0.0))
        let hitbox = ModelEntity(mesh: .generateSphere(radius: 0.11), materials: [clear])
        hitbox.name = "duck-hitbox"
        hitbox.generateCollisionShapes(recursive: false)
        root.addChild(hitbox)
        return (root, left, right, hitbox)
    }

    private func segmentDistance(point p: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>) -> Float {
        let ab = b - a
        let len2 = simd_length_squared(ab)
        if len2 < 1e-8 { return simd_distance(p, a) }
        let t = GameMath.clamp(simd_dot(p - a, ab) / len2, 0, 1)
        return simd_distance(p, a + ab * t)
    }
}
