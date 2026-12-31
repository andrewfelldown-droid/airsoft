import Foundation
import UIKit
import ARKit
import RealityKit
import simd

enum BBOwner {
    case player
    case bot
}

struct BB {
    var position: SIMD3<Float>
    var velocity: SIMD3<Float>
    var bounces: Int
    var age: Float
    var owner: BBOwner
    var alive: Bool
    var color: UIColor
    var isArrow: Bool
    var isSlingshot: Bool
    var damage: Int
    var gravity: Float
    var hopUp: Float
    var maxAge: Float
    var visual: Entity?
    var launchOrigin: SIMD3<Float>
    var rangeRoomDist: Float
    var rangeVirtualDist: Float
}

struct WorldHit {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var distance: Float
    var isBot: Bool
    var isTarget: Bool
    var entity: Entity?
}

/// Custom sub-stepped raycast ballistics against the real LiDAR collision mesh, bot, and extra targets.
final class BallisticsSystem {
    unowned let arView: ARView
    let fxRoot = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    let splatRoot = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    let arrowRoot = AnchorEntity(world: SIMD3<Float>(repeating: 0))

    var maxBounces: Int = 1
    /// 0 = Real room ballistics. 100...1000 maps a virtual long-range shot back into the room.
    var rangeFeelMeters: Float = GameSettings.defaultRangeFeel
    var isBotEntity: ((Entity) -> Bool)?
    var isTargetEntity: ((Entity) -> Bool)?
    var onBotHit: ((Int, Bool) -> Void)?
    var onTargetHit: ((Entity, Int, Int) -> Void)?
    var onPlayerHit: (() -> Void)?
    var onRicochet: ((SIMD3<Float>) -> Void)?
    var onPaintSplat: ((SIMD3<Float>) -> Void)?
    var onArrowThud: ((SIMD3<Float>) -> Void)?
    var targetSphereHit: ((SIMD3<Float>, SIMD3<Float>) -> Entity?)?
    var botHeadSphere: (() -> (center: SIMD3<Float>, radius: Float)?)?
    var botTorsoSphere: (() -> (center: SIMD3<Float>, radius: Float)?)?
    var playerHitOrigin: (() -> SIMD3<Float>)?
    /// When a LiDAR / scene hit lands inside a shoot-through window, ignore it and keep going.
    var shouldPassThroughWorldHit: ((SIMD3<Float>) -> Bool)?

    private var bbs: [BB] = []
    private struct FX {
        var entity: Entity
        var life: Float
        var maxLife: Float
        var velocity: SIMD3<Float>
        var shrink: Bool
    }
    private var fx: [FX] = []
    private var splatters: [Entity] = []
    private var stuckArrows: [Entity] = []
    private let maxFX = 140
    private let maxBBs = 80
    private let maxSplatters = 80
    private let maxStuckArrows = 20
    private var playerPaintIndex = 0
    private var botPaintIndex = 0

    private let defaultGravity: Float = -6.2
    private let defaultHopUp: Float = 2.2
    private let bounceKeep: Float = 0.72
    private let maxLife: Float = 4.5

    private let playerTracerMesh = MeshResource.generateBox(size: SIMD3<Float>(0.010, 1, 0.010))
    private let botTracerMesh = MeshResource.generateBox(size: SIMD3<Float>(0.011, 1, 0.011))
    private let sparkMesh = MeshResource.generateSphere(radius: 0.012)
    private let paintballMesh = MeshResource.generateSphere(radius: 0.014)
    private let discMesh = MeshResource.generatePlane(width: 0.11, depth: 0.09)
    private let dropletMesh = MeshResource.generateSphere(radius: 0.012)
    private let arrowShaftMesh = MeshResource.generateBox(size: SIMD3<Float>(0.008, 0.42, 0.008))
    private let arrowFletchMesh = MeshResource.generateBox(size: SIMD3<Float>(0.028, 0.05, 0.004))

    init(arView: ARView) {
        self.arView = arView
        arView.scene.addAnchor(fxRoot)
        arView.scene.addAnchor(splatRoot)
        arView.scene.addAnchor(arrowRoot)
    }

    var activeBBCount: Int { bbs.count }

    func clearAll() {
        bbs.removeAll()
        for f in fx { f.entity.removeFromParent() }
        fx.removeAll()
        for s in splatters { s.removeFromParent() }
        splatters.removeAll()
        for a in stuckArrows { a.removeFromParent() }
        stuckArrows.removeAll()
    }

    // MARK: - Spawning

    func fire(from origin: SIMD3<Float>, direction: SIMD3<Float>, speed: Float, owner: BBOwner) {
        fireProjectile(from: origin, direction: direction, speed: speed, owner: owner, isArrow: false, isSlingshot: false, draw: 1, damage: 1, gravityOverride: nil)
    }

    func fireSlingshot(from origin: SIMD3<Float>, direction: SIMD3<Float>) {
        fireProjectile(from: origin, direction: direction, speed: 9.2, owner: .bot, isArrow: false, isSlingshot: true, draw: 0.4, damage: 1, gravityOverride: nil)
    }

    func fireArrow(from origin: SIMD3<Float>, direction: SIMD3<Float>, draw: Float, mirageSkillShot: Bool = false) {
        let d = GameMath.clamp(draw, 0, 1)
        let speed = mirageSkillShot ? 27.5 : WeaponKind.bowLaunchSpeed(draw: d)
        let damage = d >= 0.98 ? 2 : 1
        fireProjectile(
            from: origin,
            direction: direction,
            speed: speed,
            owner: .player,
            isArrow: true,
            isSlingshot: false,
            draw: d,
            damage: damage,
            gravityOverride: mirageSkillShot ? -4.4 : nil
        )
    }

    private func fireProjectile(
        from origin: SIMD3<Float>,
        direction: SIMD3<Float>,
        speed: Float,
        owner: BBOwner,
        isArrow: Bool,
        isSlingshot: Bool,
        draw: Float,
        damage: Int,
        gravityOverride: Float? = nil
    ) {
        guard GameMath.isFinite(origin) else { return }
        if bbs.count >= maxBBs {
            if let vis = bbs.first?.visual { vis.removeFromParent() }
            bbs.removeFirst()
        }
        let dir = GameMath.safeNormalize(direction)
        let color: UIColor
        if owner == .player {
            color = Palette.playerPaint(at: playerPaintIndex)
            playerPaintIndex += 1
        } else {
            color = Palette.botPaint(at: botPaintIndex)
            botPaintIndex += 1
        }
        var gravity: Float
        let hop: Float
        var launchSpeed = max(1, speed)
        var arrowMaxAge = maxLife
        var rangeRoomDist: Float = 0
        var rangeVirtualDist: Float = 0
        if isArrow {
            gravity = gravityOverride ?? WeaponKind.bowGravity(draw: draw)
            hop = 0
            let ranged = rangedArrowLaunch(origin: origin, direction: dir, speed: launchSpeed, gravity: gravity)
            launchSpeed = ranged.speed
            gravity = ranged.gravity
            arrowMaxAge = ranged.maxAge
            rangeRoomDist = ranged.roomDist
            rangeVirtualDist = ranged.virtualDist
        } else if isSlingshot {
            gravity = -9.8
            hop = 0
        } else {
            gravity = defaultGravity
            hop = defaultHopUp
        }
        var visual: Entity? = nil
        if isArrow {
            let arrow = makeArrowEntity(color: color)
            arrow.position = origin
            arrow.orientation = GameMath.orientationAlongY(dir)
            arrow.scale = SIMD3<Float>(repeating: 1)
            fxRoot.addChild(arrow)
            visual = arrow
        } else {
            let mesh = isSlingshot ? MeshResource.generateSphere(radius: 0.016) : paintballMesh
            let head = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
            head.position = origin
            head.name = "fx"
            addFX(head, life: isSlingshot ? 0.12 : 0.07, velocity: dir * speed, shrink: false)
        }
        let bb = BB(position: origin, velocity: dir * launchSpeed, bounces: 0, age: 0, owner: owner, alive: true, color: color, isArrow: isArrow, isSlingshot: isSlingshot, damage: damage, gravity: gravity, hopUp: hop, maxAge: arrowMaxAge, visual: visual, launchOrigin: origin, rangeRoomDist: rangeRoomDist, rangeVirtualDist: rangeVirtualDist)
        bbs.append(bb)
    }

    /// Apollo's Arc feel targets, used only above Real.
    private let apolloArrowSpeed: Float = 245
    private let apolloGravity: Float = 30
    private let apolloFastForward: Float = 3
    private let apolloMeshScalePerMeter: Float = 0.006

    /// Real keeps today's launch. Above Real, the arrow stays at full room speed
    /// (never slower than Real). Virtual Apollo drop is mapped into the room by
    /// roomDistance/virtualDistance, and the mesh shrinks as the shot flies out.
    private func rangedArrowLaunch(origin: SIMD3<Float>, direction: SIMD3<Float>, speed: Float, gravity: Float) -> (speed: Float, gravity: Float, maxAge: Float, roomDist: Float, virtualDist: Float) {
        let feel = GameSettings.snappedRangeFeel(rangeFeelMeters)
        if feel < 50 {
            return (speed, gravity, maxLife, 0, 0)
        }
        var roomDist: Float = 4.0
        if let hit = nearestWorldHit(origin: origin, direction: direction, length: ScanRange.aimCast) {
            roomDist = hit.distance
        }
        roomDist = GameMath.clamp(roomDist, 1.4, 12)
        let realSpeed = max(1, speed)
        let mappedApolloSpeed = apolloArrowSpeed * apolloFastForward * (roomDist / feel)
        let launchSpeed = max(realSpeed, mappedApolloSpeed)
        let virtualTOF = feel / apolloArrowSpeed
        let virtualDrop = 0.5 * apolloGravity * virtualTOF * virtualTOF
        let roomDrop = virtualDrop * (roomDist / feel)
        let playTOF = roomDist / launchSpeed
        let mappedGravity = -2 * roomDrop / max(0.0008, playTOF * playTOF)
        return (launchSpeed, mappedGravity, maxLife, roomDist, feel)
    }

    private func rangedArrowVisualScale(traveled: Float, roomDist: Float, virtualDist: Float) -> Float {
        guard virtualDist >= 50, roomDist > 0.2 else { return 1 }
        let u = GameMath.clamp(traveled / roomDist, 0, 1.25)
        let virtualTraveled = traveled * (virtualDist / roomDist)
        let worldScale = roomDist / virtualDist
        let apolloKeep = max(1, virtualTraveled * apolloMeshScalePerMeter)
        let far = GameMath.clamp(worldScale * apolloKeep * 16, 0.18, 0.62)
        return 1 + (far - 1) * min(1, u)
    }

    func muzzleFlash(at p: SIMD3<Float>, color: UIColor) {
        guard GameMath.isFinite(p) else { return }
        let flash = ModelEntity(mesh: MeshResource.generateSphere(radius: 0.025), materials: [UnlitMaterial(color: color)])
        flash.position = p
        flash.name = "fx"
        addFX(flash, life: 0.05, velocity: .zero, shrink: true)
    }

    func hitSpark(at p: SIMD3<Float>, color: UIColor) {
        spawnSparks(at: p, normal: SIMD3<Float>(0, 1, 0), color: color, count: 6)
    }

    func paintBurst(at p: SIMD3<Float>, color: UIColor) {
        spawnSparks(at: p, normal: SIMD3<Float>(0, 1, 0), color: color, count: 10)
        spawnMiniSplash(at: p, normal: SIMD3<Float>(0, 1, 0), color: color)
    }

    // MARK: - Raycasts

    func castRay(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float, ignoreBot: Bool = false) -> WorldHit? {
        guard GameMath.isFinite(origin), length > 0 else { return nil }
        let dir = GameMath.safeNormalize(direction)
        var cursor = origin
        var remaining = length
        var traveled: Float = 0
        for _ in 0..<8 {
            guard remaining > 0.01 else { return nil }
            let hits = arView.scene.raycast(origin: cursor, direction: dir, length: remaining,
                                            query: .all, mask: .all, relativeTo: nil)
            var best: WorldHit? = nil
            for h in hits {
                if isEffectEntity(h.entity) { continue }
                let bot = isBotEntity?(h.entity) ?? false
                let target = isTargetEntity?(h.entity) ?? false
                if bot && ignoreBot { continue }
                if target && ignoreBot { continue }
                let d = h.distance
                guard d.isFinite, d >= 0 else { continue }
                if let b = best, b.distance <= d { continue }
                var n = h.normal
                if !GameMath.isFinite(n) || simd_length(n) < 1e-4 {
                    n = -dir
                } else {
                    n = simd_normalize(n)
                }
                if simd_dot(n, dir) > 0 { n = -n }
                best = WorldHit(position: h.position, normal: n, distance: d, isBot: bot, isTarget: target, entity: h.entity)
            }
            guard var hit = best else { return nil }
            if !hit.isBot && !hit.isTarget && shouldPassThroughWorldHit?(hit.position) == true {
                let advance = hit.distance + 0.035
                traveled += advance
                remaining -= advance
                cursor = hit.position + dir * 0.035
                continue
            }
            hit.distance += traveled
            return hit
        }
        return nil
    }

    /// Nearest LiDAR / scene hit, ignoring bots, extra targets, and effects.
    func nearestWorldHit(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float) -> WorldHit? {
        guard GameMath.isFinite(origin), length > 0 else { return nil }
        let dir = GameMath.safeNormalize(direction)
        let hits = arView.scene.raycast(origin: origin, direction: dir, length: length,
                                        query: .nearest, mask: .all, relativeTo: nil)
        var nearest: WorldHit? = nil
        for h in hits {
            if isEffectEntity(h.entity) { continue }
            if isBotEntity?(h.entity) == true { continue }
            if isTargetEntity?(h.entity) == true { continue }
            if shouldPassThroughWorldHit?(h.position) == true { continue }
            var n = h.normal
            if !GameMath.isFinite(n) || simd_length(n) < 1e-4 {
                n = -dir
            } else {
                n = simd_normalize(n)
            }
            if simd_dot(n, dir) > 0 { n = -n }
            nearest = WorldHit(position: h.position, normal: n, distance: h.distance, isBot: false, isTarget: false, entity: h.entity)
            break
        }
        if let nearest { return nearest }
        return castRay(origin: origin, direction: dir, length: length, ignoreBot: true)
    }

    func hasLineOfSight(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Bool {
        let delta = b - a
        let dist = simd_length(delta)
        guard dist.isFinite else { return false }
        if dist < 0.05 { return true }
        let dir = delta / dist
        let start = a + dir * 0.03
        let len = dist - 0.06
        if len <= 0 { return true }
        if let hit = nearestWorldHit(origin: start, direction: dir, length: len) {
            return hit.distance >= len - 0.02
        }
        return true
    }

    func surfaceBelow(_ p: SIMD3<Float>, up: Float = 0.6, depth: Float = 3.0) -> SIMD3<Float>? {
        let origin = p + SIMD3<Float>(0, up, 0)
        if let hit = nearestWorldHit(origin: origin, direction: SIMD3<Float>(0, -1, 0), length: up + depth) {
            return hit.position
        }
        return nil
    }

    // MARK: - Update

    func update(dt rawDt: Float, cameraPosition: SIMD3<Float>, playerHitRadius: Float) {
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }

        for i in bbs.indices {
            if !bbs[i].alive { continue }
            stepBB(index: i, dt: dt, cameraPosition: cameraPosition, playerHitRadius: playerHitRadius)
        }
        bbs.removeAll { bb in
            if !bb.alive {
                bb.visual?.removeFromParent()
                return true
            }
            return false
        }

        for i in fx.indices {
            fx[i].life -= dt
            let e = fx[i].entity
            if fx[i].velocity != .zero {
                e.position += fx[i].velocity * dt
                fx[i].velocity *= 0.92
            }
            if fx[i].shrink {
                let f = max(0.01, fx[i].life / max(0.001, fx[i].maxLife))
                e.scale = SIMD3<Float>(repeating: f)
            }
        }
        var kept: [FX] = []
        kept.reserveCapacity(fx.count)
        for f in fx {
            if f.life <= 0 {
                f.entity.removeFromParent()
            } else {
                kept.append(f)
            }
        }
        fx = kept
    }

    private func stepBB(index: Int, dt: Float, cameraPosition: SIMD3<Float>, playerHitRadius: Float) {
        var bb = bbs[index]
        let speed = simd_length(bb.velocity)
        if !speed.isFinite || !GameMath.isFinite(bb.position) {
            bb.alive = false
            bbs[index] = bb
            return
        }
        let travel = speed * dt
        let steps = max(1, min(24, Int(ceil(travel / 0.06))))
        let sdt = dt / Float(steps)

        for _ in 0..<steps {
            if !bb.alive { break }
            bb.age += sdt
            if bb.age > bb.maxAge {
                bb.alive = false
                break
            }
            let hop = bb.hopUp * max(0, 1 - bb.age / 0.6)
            bb.velocity.y += (bb.gravity + hop) * sdt

            let start = bb.position
            let move = bb.velocity * sdt
            let dist = simd_length(move)
            var end = start + move

            if dist > 1e-5 {
                let dir = move / dist
                if bb.owner == .player {
                    if let head = botHeadSphere?(), segmentDistance(point: head.center, a: start, b: end) <= head.radius {
                        paintBurst(at: head.center, color: bb.color)
                        onBotHit?(bb.bounces, true)
                        bb.alive = false
                        break
                    }
                    if let torso = botTorsoSphere?(), segmentDistance(point: torso.center, a: start, b: end) <= torso.radius {
                        hitSpark(at: torso.center, color: Palette.gold)
                        onBotHit?(bb.bounces, false)
                        bb.alive = false
                        break
                    }
                    if let target = targetSphereHit?(start, end) {
                        paintBurst(at: end, color: bb.color)
                        onTargetHit?(target, bb.bounces, bb.damage)
                        bb.alive = false
                        break
                    }
                }
                if let hit = castRay(origin: start, direction: dir, length: dist + 0.004) {
                    if hit.isTarget, bb.owner == .player, let entity = hit.entity {
                        paintBurst(at: hit.position, color: bb.color)
                        onTargetHit?(entity, bb.bounces, bb.damage)
                        bb.alive = false
                        break
                    }
                    if hit.isBot {
                        if bb.owner == .player {
                            hitSpark(at: hit.position, color: Palette.gold)
                            onBotHit?(bb.bounces, false)
                            bb.alive = false
                            break
                        }
                    } else if !hit.isTarget {
                        if bb.isSlingshot {
                            if bb.bounces < 1 {
                                let n = hit.normal
                                var reflected = bb.velocity - 2 * simd_dot(bb.velocity, n) * n
                                reflected *= bounceKeep
                                if GameMath.isFinite(reflected) && simd_length(reflected) >= 0.8 {
                                    bb.bounces += 1
                                    bb.velocity = reflected
                                    bb.position = hit.position + n * 0.006
                                    spawnPaintStreak(at: hit.position, normal: n, direction: reflected, color: bb.color)
                                    onRicochet?(hit.position)
                                    continue
                                }
                            }
                            spawnSplatter(at: hit.position, normal: hit.normal, color: bb.color)
                            onPaintSplat?(hit.position)
                            bb.alive = false
                            break
                        }
                        if bb.isArrow {
                            if maxBounces > 0 && bb.bounces < 1 {
                                let n = hit.normal
                                var reflected = bb.velocity - 2 * simd_dot(bb.velocity, n) * n
                                reflected *= bounceKeep
                                if GameMath.isFinite(reflected) && simd_length(reflected) >= 0.8 {
                                    bb.bounces += 1
                                    bb.velocity = reflected
                                    bb.position = hit.position + n * 0.006
                                    spawnPaintStreak(at: hit.position, normal: n, direction: reflected, color: bb.color)
                                    onRicochet?(hit.position)
                                    continue
                                }
                            }
                            stickArrow(at: hit.position, direction: dir, color: bb.color, scale: bb.visual?.scale.x ?? 1)
                            spawnSplatter(at: hit.position, normal: hit.normal, color: bb.color)
                            onArrowThud?(hit.position)
                            onPaintSplat?(hit.position)
                            bb.alive = false
                            break
                        }
                        if bb.bounces >= maxBounces {
                            spawnSplatter(at: hit.position, normal: hit.normal, color: bb.color)
                            onPaintSplat?(hit.position)
                            bb.alive = false
                            break
                        }
                        let n = hit.normal
                        let v = bb.velocity
                        var reflected = v - 2 * simd_dot(v, n) * n
                        reflected *= bounceKeep
                        if !GameMath.isFinite(reflected) || simd_length(reflected) < 0.8 {
                            spawnSplatter(at: hit.position, normal: n, color: bb.color)
                            onPaintSplat?(hit.position)
                            bb.alive = false
                            break
                        }
                        bb.bounces += 1
                        bb.velocity = reflected
                        bb.position = hit.position + n * 0.006
                        spawnPaintStreak(at: hit.position, normal: n, direction: reflected, color: bb.color)
                        spawnMiniSplash(at: hit.position, normal: n, color: bb.color)
                        onRicochet?(hit.position)
                        continue
                    }
                }
            }

            if bb.owner == .bot && bb.age > 0.05 {
                let victim = playerHitOrigin?() ?? cameraPosition
                if segmentDistance(point: victim, a: start, b: end) < playerHitRadius {
                    hitSpark(at: end, color: bb.color)
                    onPlayerHit?()
                    bb.alive = false
                    break
                }
            }

            if !bb.isArrow {
                spawnSegment(from: start, to: end, owner: bb.owner, color: bb.color)
            }
            bb.position = end
            if let vis = bb.visual {
                vis.position = bb.position
                vis.orientation = GameMath.orientationAlongY(bb.velocity)
                if bb.rangeVirtualDist >= 50 {
                    let traveled = simd_distance(bb.launchOrigin, bb.position)
                    let s = rangedArrowVisualScale(traveled: traveled, roomDist: bb.rangeRoomDist, virtualDist: bb.rangeVirtualDist)
                    vis.scale = SIMD3<Float>(repeating: s)
                }
            }
            if bb.position.y < cameraPosition.y - 6 { bb.alive = false }
            end = bb.position
        }
        bbs[index] = bb
    }

    private func segmentDistance(point p: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>) -> Float {
        let ab = b - a
        let len2 = simd_length_squared(ab)
        if len2 < 1e-8 { return simd_distance(p, a) }
        let t = GameMath.clamp(simd_dot(p - a, ab) / len2, 0, 1)
        return simd_distance(p, a + ab * t)
    }

    private func isEffectEntity(_ entity: Entity) -> Bool {
        var e: Entity? = entity
        while let cur = e {
            if cur.name == "fx" || cur.name == "splatter" || cur.name == "arrow" || cur.name == "portal" || cur.name == "shoot-window" || cur.name == "mirage-marker" || cur.name == "mirage-grenade" || cur.name == "mirage-room" || cur.name == "mirage-room-edge" || cur.name == "mirage-character" { return true }
            e = cur.parent
        }
        return false
    }

    // MARK: - Effects

    private func makeArrowEntity(color: UIColor) -> Entity {
        let root = Entity()
        root.name = "arrow"
        let shaft = ModelEntity(mesh: arrowShaftMesh, materials: [UnlitMaterial(color: Palette.arrowShaft)])
        shaft.name = "arrow"
        root.addChild(shaft)
        let head = ModelEntity(mesh: makeConeMesh(height: 0.06, radius: 0.016), materials: [UnlitMaterial(color: color)])
        head.name = "arrow"
        head.position = SIMD3<Float>(0, 0.24, 0)
        root.addChild(head)
        let fletch = ModelEntity(mesh: arrowFletchMesh, materials: [UnlitMaterial(color: color)])
        fletch.name = "arrow"
        fletch.position = SIMD3<Float>(0, -0.18, 0)
        root.addChild(fletch)
        return root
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
        var descriptor = MeshDescriptor(name: "arrow-head")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [descriptor])) ?? MeshResource.generateSphere(radius: radius)
    }

    private func stickArrow(at p: SIMD3<Float>, direction: SIMD3<Float>, color: UIColor, scale: Float = 1) {
        let arrow = makeArrowEntity(color: color)
        let dir = GameMath.safeNormalize(direction)
        arrow.position = p - dir * 0.12
        arrow.orientation = GameMath.orientationAlongY(dir)
        arrow.scale = SIMD3<Float>(repeating: max(0.18, scale))
        if stuckArrows.count >= maxStuckArrows {
            stuckArrows.removeFirst().removeFromParent()
        }
        arrowRoot.addChild(arrow)
        stuckArrows.append(arrow)
    }

    private func spawnSegment(from a: SIMD3<Float>, to b: SIMD3<Float>, owner: BBOwner, color: UIColor) {
        let d = b - a
        let len = simd_length(d)
        guard len.isFinite, len > 0.002, GameMath.isFinite(a), GameMath.isFinite(b) else { return }
        let mesh = owner == .player ? playerTracerMesh : botTracerMesh
        let seg = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
        seg.name = "fx"
        seg.position = (a + b) * 0.5
        seg.orientation = GameMath.orientationAlongY(d)
        seg.scale = SIMD3<Float>(1, len, 1)
        addFX(seg, life: owner == .player ? 0.28 : 0.38, velocity: .zero, shrink: false)
    }

    private func spawnSparks(at p: SIMD3<Float>, normal: SIMD3<Float>, color: UIColor, count: Int) {
        guard GameMath.isFinite(p), count > 0 else { return }
        for _ in 0..<count {
            let s = ModelEntity(mesh: sparkMesh, materials: [UnlitMaterial(color: color)])
            s.name = "fx"
            s.position = p
            let r = SIMD3<Float>(Float.random(in: -1...1), Float.random(in: -1...1), Float.random(in: -1...1))
            let dir = GameMath.safeNormalize(normal * 1.2 + r * 0.8, fallback: SIMD3<Float>(0, 1, 0))
            addFX(s, life: Float.random(in: 0.18...0.35), velocity: dir * Float.random(in: 0.8...2.2), shrink: true)
        }
    }

    private func spawnPaintStreak(at p: SIMD3<Float>, normal: SIMD3<Float>, direction: SIMD3<Float>, color: UIColor) {
        let dir = GameMath.safeNormalize(direction, fallback: normal)
        let streak = ModelEntity(mesh: playerTracerMesh, materials: [UnlitMaterial(color: color)])
        streak.name = "fx"
        streak.position = p + normal * 0.01
        streak.orientation = GameMath.orientationAlongY(dir)
        streak.scale = SIMD3<Float>(1.4, 0.16, 1.4)
        addFX(streak, life: 0.22, velocity: .zero, shrink: true)
    }

    private func spawnMiniSplash(at p: SIMD3<Float>, normal: SIMD3<Float>, color: UIColor) {
        spawnSparks(at: p, normal: normal, color: color, count: 4)
    }

    private func spawnSplatter(at p: SIMD3<Float>, normal: SIMD3<Float>, color: UIColor) {
        guard GameMath.isFinite(p) else { return }
        let n = GameMath.safeNormalize(normal, fallback: SIMD3<Float>(0, 1, 0))
        let root = Entity()
        root.name = "splatter"
        root.position = p + n * 0.004
        root.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(n))

        var mat = UnlitMaterial(color: color)
        mat.blending = .transparent(opacity: .init(floatLiteral: 0.88))
        let disc = ModelEntity(mesh: discMesh, materials: [mat])
        disc.name = "splatter"
        disc.scale = SIMD3<Float>(Float.random(in: 0.85...1.25), 1, Float.random(in: 0.75...1.2))
        root.addChild(disc)

        let drops = Int.random(in: 2...3)
        for i in 0..<drops {
            let drop = ModelEntity(mesh: dropletMesh, materials: [UnlitMaterial(color: color)])
            drop.name = "splatter"
            let ang = Float(i) * 2.1 + Float.random(in: 0...0.6)
            let rad = Float.random(in: 0.045...0.08)
            drop.position = SIMD3<Float>(cos(ang) * rad, 0.002, sin(ang) * rad)
            drop.scale = SIMD3<Float>(repeating: Float.random(in: 0.35...0.7))
            root.addChild(drop)
        }
        addSplatter(root)
    }

    private func addFX(_ e: Entity, life: Float, velocity: SIMD3<Float>, shrink: Bool) {
        if fx.count >= maxFX {
            let old = fx.removeFirst()
            old.entity.removeFromParent()
        }
        fxRoot.addChild(e)
        fx.append(FX(entity: e, life: life, maxLife: life, velocity: velocity, shrink: shrink))
    }

    private func addSplatter(_ e: Entity) {
        if splatters.count >= maxSplatters {
            let old = splatters.removeFirst()
            old.removeFromParent()
        }
        splatRoot.addChild(e)
        splatters.append(e)
    }
}
