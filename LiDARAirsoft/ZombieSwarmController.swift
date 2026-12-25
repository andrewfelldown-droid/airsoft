import Foundation
import UIKit
import RealityKit
import simd

/// Arcade swarm: gnomes and/or zombies with distinct archetypes and window crawl-out spawns.
final class ZombieSwarmController {
    let root = Entity()

    private struct MiniZombie {
        var entity: Entity
        var hitbox: ModelEntity
        var leftLeg: Entity
        var rightLeg: Entity
        var leftArm: Entity
        var rightArm: Entity
        var height: Float
        var hits: Int
        var hitsToPop: Int
        var walkPhase: Float
        var alive: Bool
        var paint: UIColor
        var archetype: SwarmArchetype
        var themeGnome: Bool
        var crawlTime: Float
        var crawlFrom: SIMD3<Float>
        var crawlTo: SIMD3<Float>
        var hopTimer: Float
        var flankAngle: Float
        var weaveSign: Float
    }

    private var zombies: [MiniZombie] = []
    private(set) var wave: Int = 1
    private(set) var kills: Int = 0
    private(set) var aliveCount: Int = 0
    private var waveClearTimer: Float = 0
    private var running = false
    var theme: SwarmTheme = .mixed

    var candidatePoints: (() -> [SIMD3<Float>])?
    var breachPoints: (() -> [BreachPoint])?
    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var onPlayerHit: (() -> Void)?
    var onPop: ((SIMD3<Float>, UIColor, Bool) -> Void)?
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
        var breaches = breachPoints?() ?? []
        breaches.shuffle()
        var spots = candidatePoints?() ?? []
        spots.shuffle()
        var spawned = 0

        if let c = cluster, GameMath.isFinite(c) {
            let breach = BreachPoint(position: c + SIMD3<Float>(0, 0.55, 0), normal: GameMath.safeNormalize(player - c, fallback: SIMD3<Float>(0, 0, 1)))
            for i in 0..<count {
                spawnOne(breach: breach, floorHint: c, height: h, index: i, player: player)
                spawned += 1
            }
        } else if !breaches.isEmpty {
            for i in 0..<count {
                let breach = breaches[i % breaches.count]
                var floor = breach.position + breach.normal * 0.35
                if let s = surfaceBelow?(floor + SIMD3<Float>(0, 0.4, 0)) { floor.y = s.y }
                spawnOne(breach: breach, floorHint: floor, height: h, index: i, player: player)
                spawned += 1
            }
        } else {
            for p in spots {
                if spawned >= count { break }
                let d = GameMath.horizontalDistance(p, player)
                if d < 1.3 || d > 7.5 { continue }
                let fake = BreachPoint(position: p + SIMD3<Float>(0, 0.7, 0), normal: GameMath.safeNormalize(player - p, fallback: SIMD3<Float>(0, 0, 1)))
                spawnOne(breach: fake, floorHint: p, height: h, index: spawned, player: player)
                spawned += 1
            }
            while spawned < count {
                let ang = Float(spawned) * 0.9
                let rad: Float = 2.2 + Float(spawned % 4) * 0.35
                var p = player + SIMD3<Float>(cos(ang) * rad, -1.2, sin(ang) * rad)
                if let s = surfaceBelow?(p + SIMD3<Float>(0, 0.8, 0)) { p.y = s.y }
                let fake = BreachPoint(position: p + SIMD3<Float>(0, 0.7, 0), normal: GameMath.safeNormalize(player - p, fallback: SIMD3<Float>(0, 0, 1)))
                spawnOne(breach: fake, floorHint: p, height: h, index: spawned, player: player)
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
    func applyHit(to entity: Entity, paint: UIColor, damage: Int) -> Bool {
        guard let idx = zombies.firstIndex(where: { contains(entity, in: $0) && $0.alive }) else { return false }
        zombies[idx].hits += max(1, damage)
        zombies[idx].paint = paint
        tint(zombies[idx].entity, color: paint)
        if zombies[idx].hits >= zombies[idx].hitsToPop {
            let pos = zombies[idx].entity.position(relativeTo: nil)
            let brute = zombies[idx].archetype == .brute
            zombies[idx].alive = false
            kills += 1
            onPop?(pos, paint, brute)
            return true
        }
        return false
    }

    func sphereHit(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Entity? {
        var best: Entity? = nil
        var bestD = Float.greatestFiniteMagnitude
        for z in zombies where z.alive {
            let c = z.entity.position(relativeTo: nil) + SIMD3<Float>(0, z.height * 0.5, 0)
            let r = max(0.10, z.height * (z.archetype == .brute ? 0.55 : 0.42))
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

    private func pickArchetype(index: Int) -> SwarmArchetype {
        let all = SwarmArchetype.allCases
        guard !all.isEmpty else { return .crawler }
        return all[index % all.count]
    }

    private func isGnome(index: Int) -> Bool {
        switch theme {
        case .gnomes: return true
        case .zombies: return false
        case .mixed: return index % 2 == 0
        }
    }

    private func spawnOne(breach: BreachPoint, floorHint: SIMD3<Float>, height: Float, index: Int, player: SIMD3<Float>) {
        guard GameMath.isFinite(breach.position) else { return }
        let archetype = pickArchetype(index: index)
        let gnome = isGnome(index: index)
        let built = buildFigure(height: height, archetype: archetype, gnome: gnome)
        built.root.position = breach.position
        built.root.name = "mini-zombie"
        root.addChild(built.root)
        var hp = 1
        if archetype == .brute { hp = 3 + (index % 2) }
        else if index % 2 == 1 { hp = 2 }
        var floor = floorHint
        if let s = surfaceBelow?(floor + SIMD3<Float>(0, 0.35, 0)) { floor.y = s.y }
        zombies.append(MiniZombie(
            entity: built.root,
            hitbox: built.hitbox,
            leftLeg: built.leftLeg,
            rightLeg: built.rightLeg,
            leftArm: built.leftArm,
            rightArm: built.rightArm,
            height: height * (archetype == .brute ? 1.45 : 1),
            hits: 0,
            hitsToPop: hp,
            walkPhase: Float.random(in: 0...6),
            alive: true,
            paint: gnome ? Palette.gnomeTunic : Palette.zombieBody,
            archetype: archetype,
            themeGnome: gnome,
            crawlTime: 0,
            crawlFrom: breach.position,
            crawlTo: floor,
            hopTimer: Float.random(in: 0...0.4),
            flankAngle: Float.random(in: 0.8...1.6) * (Bool.random() ? 1 : -1),
            weaveSign: Bool.random() ? 1 : -1
        ))
        _ = player
    }

    private func stepZombie(index: Int, dt: Float, playerPosition: SIMD3<Float>) {
        var z = zombies[index]
        if z.crawlTime < 1.1 {
            z.crawlTime += dt
            let u = GameMath.clamp(z.crawlTime / 1.1, 0, 1)
            let mid = (z.crawlFrom + z.crawlTo) * 0.5 + SIMD3<Float>(0, 0.18, 0)
            let a = z.crawlFrom + (mid - z.crawlFrom) * min(1, u * 1.4)
            let b = mid + (z.crawlTo - mid) * max(0, (u - 0.35) / 0.65)
            let pos = u < 0.35 ? a : b
            let bounce: Float = u > 0.82 ? sin((u - 0.82) / 0.18 * Float.pi) * 0.08 : 0
            z.entity.position = SIMD3<Float>(pos.x, pos.y + bounce, pos.z)
            z.walkPhase += dt * 14
            animateLimbs(&z, moving: true, scramble: true)
            zombies[index] = z
            return
        }

        var pos = z.entity.position(relativeTo: nil)
        let toPlayer = SIMD3<Float>(playerPosition.x - pos.x, 0, playerPosition.z - pos.z)
        let dist = simd_length(toPlayer)
        if dist.isFinite && dist < 0.55 {
            onPlayerHit?()
            z.alive = false
            zombies[index] = z
            return
        }

        var dir = dist > 0.05 ? toPlayer / dist : SIMD3<Float>(0, 0, -1)
        var speed: Float = 0.72 + z.height * 0.35
        switch z.archetype {
        case .crawler:
            speed *= 1.25
            let side = simd_cross(SIMD3<Float>(0, 1, 0), dir) * z.weaveSign
            dir = GameMath.safeNormalize(dir + side * 0.55, fallback: dir)
            if Int(z.walkPhase * 2) % 7 == 0 { z.weaveSign *= -1 }
        case .hopper:
            speed *= 1.05
            z.hopTimer -= dt
            if z.hopTimer <= 0 {
                z.hopTimer = Float.random(in: 0.35...0.7)
                z.weaveSign *= -1
            }
            let side = simd_cross(SIMD3<Float>(0, 1, 0), dir) * z.weaveSign
            dir = GameMath.safeNormalize(dir + side * 0.35, fallback: dir)
        case .brute:
            speed *= 0.62
        case .flanker:
            if dist > 1.6 {
                let side = simd_cross(SIMD3<Float>(0, 1, 0), dir) * (z.flankAngle > 0 ? 1 : -1)
                dir = GameMath.safeNormalize(dir * 0.35 + side, fallback: dir)
                speed *= 1.15
            } else {
                speed *= 1.35
            }
        }

        pos += dir * speed * dt
        z.entity.orientation = GameMath.yawFacing(dir)
        if let s = surfaceBelow?(pos + SIMD3<Float>(0, 0.35, 0)) {
            pos.y += (s.y - pos.y) * min(1, dt * 10)
        }
        z.walkPhase += dt * (z.archetype == .crawler ? 13 : (z.archetype == .brute ? 6 : 9))
        var bob = sin(z.walkPhase) * 0.018
        if z.archetype == .hopper { bob = abs(sin(z.walkPhase * 1.4)) * 0.07 }
        if z.archetype == .crawler { bob = sin(z.walkPhase) * 0.01 }
        z.entity.position = SIMD3<Float>(pos.x, pos.y + bob, pos.z)
        animateLimbs(&z, moving: true, scramble: z.archetype == .crawler)
        zombies[index] = z
    }

    private func animateLimbs(_ z: inout MiniZombie, moving: Bool, scramble: Bool) {
        let swing: Float = moving ? sin(z.walkPhase) * (scramble ? 0.85 : 0.55) : 0
        z.leftLeg.orientation = simd_quatf(angle: swing, axis: SIMD3<Float>(1, 0, 0))
        z.rightLeg.orientation = simd_quatf(angle: -swing, axis: SIMD3<Float>(1, 0, 0))
        z.leftArm.orientation = simd_quatf(angle: -swing * 0.7, axis: SIMD3<Float>(1, 0, 0))
        z.rightArm.orientation = simd_quatf(angle: swing * 0.7, axis: SIMD3<Float>(1, 0, 0))
    }

    private func buildFigure(height: Float, archetype: SwarmArchetype, gnome: Bool) -> (root: Entity, hitbox: ModelEntity, leftLeg: Entity, rightLeg: Entity, leftArm: Entity, rightArm: Entity) {
        let root = Entity()
        var scale = height / 0.36
        if archetype == .brute { scale *= 1.45 }
        if archetype == .crawler { scale *= 0.92 }
        root.scale = SIMD3<Float>(repeating: scale)

        let skin: UIColor
        let tunic: UIColor
        if gnome {
            skin = UIColor(red: 0.93, green: 0.78, blue: 0.64, alpha: 1)
            tunic = Palette.gnomeTunic
        } else {
            let tones: [UIColor] = [
                UIColor(red: 0.28, green: 0.46, blue: 0.30, alpha: 1),
                UIColor(red: 0.36, green: 0.40, blue: 0.34, alpha: 1),
                UIColor(red: 0.42, green: 0.33, blue: 0.28, alpha: 1),
                UIColor(red: 0.30, green: 0.38, blue: 0.42, alpha: 1)
            ]
            skin = tones[Int.random(in: 0..<tones.count)]
            tunic = Palette.zombieSlate
        }

        let torsoH: Float = archetype == .crawler ? 0.10 : 0.16
        let torso = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(archetype == .brute ? 0.20 : 0.16, torsoH, 0.10), cornerRadius: 0.02),
                                materials: [UnlitMaterial(color: tunic)])
        torso.position = SIMD3<Float>(0, archetype == .crawler ? 0.14 : 0.20, 0)
        if !gnome && archetype != .brute {
            torso.orientation = simd_quatf(angle: 0.25, axis: SIMD3<Float>(1, 0, 0))
        }
        root.addChild(torso)

        let head = ModelEntity(mesh: .generateSphere(radius: 0.055), materials: [UnlitMaterial(color: skin)])
        head.position = SIMD3<Float>(0, archetype == .crawler ? 0.24 : 0.32, 0)
        root.addChild(head)

        if gnome {
            let hat = ModelEntity(mesh: makeConeMesh(height: 0.14, radius: 0.055), materials: [UnlitMaterial(color: Palette.gnomeHat)])
            hat.position = SIMD3<Float>(0, 0.42, 0)
            root.addChild(hat)
            let beard = ModelEntity(mesh: .generateSphere(radius: 0.04), materials: [UnlitMaterial(color: Palette.gnomeBeard)])
            beard.position = SIMD3<Float>(0, 0.27, -0.03)
            beard.scale = SIMD3<Float>(1.1, 1.3, 0.8)
            root.addChild(beard)
        } else {
            let eyeL = ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [UnlitMaterial(color: Palette.zombieEye)])
            eyeL.position = SIMD3<Float>(-0.018, 0.33, -0.045)
            let eyeR = ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [UnlitMaterial(color: Palette.zombieEye)])
            eyeR.position = SIMD3<Float>(0.018, 0.33, -0.045)
            root.addChild(eyeL)
            root.addChild(eyeR)
        }

        var arms: [Entity] = []
        for side in [-1, 1] as [Float] {
            let arm = Entity()
            arm.position = SIMD3<Float>(side * 0.10, archetype == .crawler ? 0.16 : 0.22, 0)
            let limb = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.04, 0.04, 0.16), cornerRadius: 0.01),
                                   materials: [UnlitMaterial(color: tunic)])
            limb.position = SIMD3<Float>(0, 0, -0.08)
            arm.addChild(limb)
            root.addChild(arm)
            arms.append(arm)
        }

        let leftLeg = Entity()
        leftLeg.position = SIMD3<Float>(-0.04, 0.12, 0)
        let ll = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.045, 0.12, 0.05), cornerRadius: 0.01),
                             materials: [UnlitMaterial(color: gnome ? UIColor(red: 0.35, green: 0.22, blue: 0.12, alpha: 1) : tunic)])
        ll.position = SIMD3<Float>(0, -0.06, 0)
        leftLeg.addChild(ll)
        root.addChild(leftLeg)

        let rightLeg = Entity()
        rightLeg.position = SIMD3<Float>(0.04, 0.12, 0)
        let rl = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.045, 0.12, 0.05), cornerRadius: 0.01),
                             materials: [UnlitMaterial(color: gnome ? UIColor(red: 0.35, green: 0.22, blue: 0.12, alpha: 1) : tunic)])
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

        let leftArm = arms.isEmpty ? Entity() : arms[0]
        let rightArm = arms.count > 1 ? arms[1] : Entity()
        return (root, hitbox, leftLeg, rightLeg, leftArm, rightArm)
    }

    private func makeConeMesh(height: Float, radius: Float) -> MeshResource {
        let segments = 8
        var positions: [SIMD3<Float>] = [SIMD3<Float>(0, height * 0.5, 0)]
        for i in 0..<segments {
            let a = Float(i) / Float(segments) * Float.pi * 2
            positions.append(SIMD3<Float>(cos(a) * radius, -height * 0.5, sin(a) * radius))
        }
        var indices: [UInt32] = []
        for i in 0..<segments {
            let next = (i + 1) % segments
            indices.append(0)
            indices.append(UInt32(i + 1))
            indices.append(UInt32(next + 1))
        }
        var descriptor = MeshDescriptor(name: "gnome-hat")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [descriptor])) ?? MeshResource.generateSphere(radius: radius)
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
