import Foundation
import UIKit
import RealityKit
import simd

/// Arcade zombie wave: lots of little procedural figures that swarm the player camera.
final class ZombieSwarmController {
    let root = Entity()

    private struct MiniZombie {
        var entity: Entity
        var hitbox: ModelEntity
        var leftLeg: Entity
        var rightLeg: Entity
        var height: Float
        var hits: Int
        var hitsToPop: Int
        var walkPhase: Float
        var alive: Bool
        var paint: UIColor
    }

    private var zombies: [MiniZombie] = []
    private(set) var wave: Int = 1
    private(set) var kills: Int = 0
    private(set) var aliveCount: Int = 0
    private var waveClearTimer: Float = 0
    private var running = false

    var candidatePoints: (() -> [SIMD3<Float>])?
    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var onPlayerHit: (() -> Void)?
    var onPop: ((SIMD3<Float>, UIColor) -> Void)?
    var onWaveStart: ((Int, Int) -> Void)?

    init() {
        root.name = "zombie-swarm"
        root.isEnabled = false
    }

    var isRunning: Bool { running }

    func start() {
        running = true
        root.isEnabled = true
    }

    func stop() {
        running = false
        clearAll()
        root.isEnabled = false
        wave = 1
        kills = 0
        waveClearTimer = 0
    }

    func resetScores() {
        wave = 1
        kills = 0
    }

    func clearAll() {
        for z in zombies { z.entity.removeFromParent() }
        zombies.removeAll()
        aliveCount = 0
    }

    func contains(_ entity: Entity) -> Bool {
        var e: Entity? = entity
        while let cur = e {
            if cur === root { return true }
            if cur.name == "mini-zombie" { return true }
            e = cur.parent
        }
        return false
    }

    func zombieCount(for wave: Int) -> Int {
        return min(22, 8 + max(0, wave - 1) * 2)
    }

    func height(fromSlider slider: Float) -> Float {
        let t = GameMath.clamp((slider - GameSettings.minBotHeight) / max(0.01, GameSettings.maxBotHeight - GameSettings.minBotHeight), 0, 1)
        return 0.28 + t * 0.14
    }

    func spawnWave(around player: SIMD3<Float>, sliderHeight: Float, at cluster: SIMD3<Float>? = nil) {
        clearAll()
        start()
        let count = zombieCount(for: wave)
        let h = height(fromSlider: sliderHeight)
        var spots = candidatePoints?() ?? []
        spots.shuffle()
        var spawned = 0
        if let c = cluster, GameMath.isFinite(c) {
            for i in 0..<count {
                let ang = Float(i) / Float(max(1, count)) * Float.pi * 2
                let rad: Float = 0.35 + Float(i % 3) * 0.18
                var p = c + SIMD3<Float>(cos(ang) * rad, 0, sin(ang) * rad)
                if let s = surfaceBelow?(p + SIMD3<Float>(0, 0.4, 0)) { p.y = s.y }
                spawnOne(at: p, height: h, index: i)
                spawned += 1
            }
        } else {
            for p in spots {
                if spawned >= count { break }
                let d = GameMath.horizontalDistance(p, player)
                if d < 1.3 || d > 7.5 { continue }
                spawnOne(at: p, height: h, index: spawned)
                spawned += 1
            }
            while spawned < count {
                let ang = Float(spawned) * 0.9
                let rad: Float = 2.2 + Float(spawned % 4) * 0.35
                var p = player + SIMD3<Float>(cos(ang) * rad, -1.2, sin(ang) * rad)
                if let s = surfaceBelow?(p + SIMD3<Float>(0, 0.8, 0)) { p.y = s.y }
                spawnOne(at: p, height: h, index: spawned)
                spawned += 1
            }
        }
        aliveCount = zombies.filter { $0.alive }.count
        onWaveStart?(wave, aliveCount)
    }

    func update(dt rawDt: Float, playerPosition: SIMD3<Float>, sliderHeight: Float) {
        guard running else { return }
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }

        if aliveCount <= 0 {
            waveClearTimer += dt
            if waveClearTimer > 1.6 {
                waveClearTimer = 0
                wave += 1
                spawnWave(around: playerPosition, sliderHeight: sliderHeight)
            }
            return
        }

        for i in zombies.indices {
            if !zombies[i].alive { continue }
            stepZombie(index: i, dt: dt, playerPosition: playerPosition)
        }
        zombies.removeAll { z in
            if !z.alive {
                z.entity.removeFromParent()
                return true
            }
            return false
        }
        aliveCount = zombies.count
    }

    @discardableResult
    func applyHit(to entity: Entity, paint: UIColor) -> Bool {
        guard let idx = zombies.firstIndex(where: { contains(entity, in: $0) && $0.alive }) else { return false }
        zombies[idx].hits += 1
        zombies[idx].paint = paint
        tint(zombies[idx].entity, color: paint)
        if zombies[idx].hits >= zombies[idx].hitsToPop {
            let pos = zombies[idx].entity.position(relativeTo: nil)
            zombies[idx].alive = false
            kills += 1
            onPop?(pos, paint)
            return true
        }
        return false
    }

    func sphereHit(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Entity? {
        var best: Entity? = nil
        var bestD = Float.greatestFiniteMagnitude
        for z in zombies where z.alive {
            let c = z.entity.position(relativeTo: nil) + SIMD3<Float>(0, z.height * 0.5, 0)
            let r = max(0.10, z.height * 0.42)
            let d = segmentDistance(point: c, a: a, b: b)
            if d < r && d < bestD {
                bestD = d
                best = z.hitbox
            }
        }
        return best
    }

    // MARK: - Internals

    private func contains(_ entity: Entity, in zombie: MiniZombie) -> Bool {
        var e: Entity? = entity
        while let cur = e {
            if cur === zombie.entity { return true }
            e = cur.parent
        }
        return false
    }

    private func spawnOne(at p: SIMD3<Float>, height: Float, index: Int) {
        guard GameMath.isFinite(p) else { return }
        let built = buildFigure(height: height)
        built.root.position = p
        built.root.name = "mini-zombie"
        root.addChild(built.root)
        let hitsToPop = (index % 2 == 0) ? 1 : 2
        zombies.append(MiniZombie(
            entity: built.root,
            hitbox: built.hitbox,
            leftLeg: built.leftLeg,
            rightLeg: built.rightLeg,
            height: height,
            hits: 0,
            hitsToPop: hitsToPop,
            walkPhase: Float.random(in: 0...6),
            alive: true,
            paint: Palette.zombieBody
        ))
    }

    private func stepZombie(index: Int, dt: Float, playerPosition: SIMD3<Float>) {
        var z = zombies[index]
        var pos = z.entity.position(relativeTo: nil)
        let toPlayer = SIMD3<Float>(playerPosition.x - pos.x, 0, playerPosition.z - pos.z)
        let dist = simd_length(toPlayer)
        if dist.isFinite && dist < 0.55 {
            onPlayerHit?()
            z.alive = false
            zombies[index] = z
            return
        }
        if dist.isFinite && dist > 0.05 {
            let dir = toPlayer / dist
            let speed: Float = 0.72 + z.height * 0.4
            pos += dir * speed * dt
            z.entity.orientation = GameMath.yawFacing(dir)
        }
        if let s = surfaceBelow?(pos + SIMD3<Float>(0, 0.35, 0)) {
            pos.y += (s.y - pos.y) * min(1, dt * 10)
        }
        z.walkPhase += dt * 9.0
        let bob = sin(z.walkPhase) * 0.018
        z.entity.position = SIMD3<Float>(pos.x, pos.y + bob, pos.z)
        let swing = sin(z.walkPhase) * 0.55
        z.leftLeg.orientation = simd_quatf(angle: swing, axis: SIMD3<Float>(1, 0, 0))
        z.rightLeg.orientation = simd_quatf(angle: -swing, axis: SIMD3<Float>(1, 0, 0))
        zombies[index] = z
    }

    private func buildFigure(height: Float) -> (root: Entity, hitbox: ModelEntity, leftLeg: Entity, rightLeg: Entity) {
        let root = Entity()
        let scale = height / 0.36
        root.scale = SIMD3<Float>(repeating: scale)

        let bodyColor = Palette.zombieBody
        let slate = Palette.zombieSlate
        let torso = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.16, 0.16, 0.10), cornerRadius: 0.02),
                                materials: [UnlitMaterial(color: bodyColor)])
        torso.position = SIMD3<Float>(0, 0.20, 0)
        root.addChild(torso)

        let head = ModelEntity(mesh: .generateSphere(radius: 0.055), materials: [UnlitMaterial(color: slate)])
        head.position = SIMD3<Float>(0, 0.32, 0)
        root.addChild(head)

        let eyeL = ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [UnlitMaterial(color: Palette.zombieEye)])
        eyeL.position = SIMD3<Float>(-0.018, 0.33, -0.045)
        let eyeR = ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [UnlitMaterial(color: Palette.zombieEye)])
        eyeR.position = SIMD3<Float>(0.018, 0.33, -0.045)
        root.addChild(eyeL)
        root.addChild(eyeR)

        for side in [-1, 1] as [Float] {
            let arm = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.04, 0.04, 0.16), cornerRadius: 0.01),
                                  materials: [UnlitMaterial(color: bodyColor)])
            arm.position = SIMD3<Float>(side * 0.10, 0.22, -0.10)
            root.addChild(arm)
        }

        let leftLeg = Entity()
        leftLeg.position = SIMD3<Float>(-0.04, 0.12, 0)
        let ll = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.045, 0.12, 0.05), cornerRadius: 0.01),
                             materials: [UnlitMaterial(color: slate)])
        ll.position = SIMD3<Float>(0, -0.06, 0)
        leftLeg.addChild(ll)
        root.addChild(leftLeg)

        let rightLeg = Entity()
        rightLeg.position = SIMD3<Float>(0.04, 0.12, 0)
        let rl = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.045, 0.12, 0.05), cornerRadius: 0.01),
                             materials: [UnlitMaterial(color: slate)])
        rl.position = SIMD3<Float>(0, -0.06, 0)
        rightLeg.addChild(rl)
        root.addChild(rightLeg)

        var clear = UnlitMaterial(color: UIColor.clear)
        clear.blending = .transparent(opacity: .init(floatLiteral: 0.0))
        let hitbox = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.22, 0.36, 0.18)), materials: [clear])
        hitbox.name = "zombie-hitbox"
        hitbox.position = SIMD3<Float>(0, 0.18, 0)
        hitbox.generateCollisionShapes(recursive: false)
        root.addChild(hitbox)

        return (root, hitbox, leftLeg, rightLeg)
    }

    private func tint(_ entity: Entity, color: UIColor) {
        if let model = entity as? ModelEntity, entity.name != "zombie-hitbox" {
            model.model?.materials = [UnlitMaterial(color: color)]
        }
        for child in entity.children {
            tint(child, color: color)
        }
    }

    private func segmentDistance(point p: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>) -> Float {
        let ab = b - a
        let len2 = simd_length_squared(ab)
        if len2 < 1e-8 { return simd_distance(p, a) }
        let t = GameMath.clamp(simd_dot(p - a, ab) / len2, 0, 1)
        return simd_distance(p, a + ab * t)
    }
}
