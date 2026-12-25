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
}

struct WorldHit {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var distance: Float
    var isBot: Bool
}

/// Custom sub-stepped raycast ballistics against the real LiDAR collision mesh and the bot hitbox.
final class BallisticsSystem {
    unowned let arView: ARView
    let fxRoot = AnchorEntity(world: SIMD3<Float>(repeating: 0))

    var maxBounces: Int = 3
    /// Returns true if the entity (or an ancestor) is part of the bot.
    var isBotEntity: ((Entity) -> Bool)?
    /// Bot hit callback: (bounces before hit).
    var onBotHit: ((Int) -> Void)?
    /// Player hit callback.
    var onPlayerHit: (() -> Void)?
    var onRicochet: ((SIMD3<Float>) -> Void)?

    private var bbs: [BB] = []
    private struct FX {
        var entity: Entity
        var life: Float
        var maxLife: Float
        var velocity: SIMD3<Float>
        var shrink: Bool
    }
    private var fx: [FX] = []
    private let maxFX = 140
    private let maxBBs = 80

    private let gravity: Float = -6.2
    private let hopUp: Float = 2.2
    private let bounceKeep: Float = 0.72
    private let maxLife: Float = 3.0

    private let playerTracerMesh = MeshResource.generateBox(size: SIMD3<Float>(0.006, 1, 0.006))
    private let botTracerMesh = MeshResource.generateBox(size: SIMD3<Float>(0.008, 1, 0.008))
    private let sparkMesh = MeshResource.generateSphere(radius: 0.012)
    private let bbMesh = MeshResource.generateSphere(radius: 0.009)

    init(arView: ARView) {
        self.arView = arView
        arView.scene.addAnchor(fxRoot)
    }

    var activeBBCount: Int { bbs.count }

    func clearAll() {
        bbs.removeAll()
        for f in fx { f.entity.removeFromParent() }
        fx.removeAll()
    }

    // MARK: - Spawning

    func fire(from origin: SIMD3<Float>, direction: SIMD3<Float>, speed: Float, owner: BBOwner) {
        guard GameMath.isFinite(origin) else { return }
        if bbs.count >= maxBBs { bbs.removeFirst() }
        let dir = GameMath.safeNormalize(direction)
        let bb = BB(position: origin, velocity: dir * max(1, speed), bounces: 0, age: 0, owner: owner, alive: true)
        bbs.append(bb)
        // Small glowing BB head.
        let color = owner == .player ? Palette.playerTracer : Palette.botTracer
        let head = ModelEntity(mesh: bbMesh, materials: [UnlitMaterial(color: color)])
        head.position = origin
        head.name = "fx"
        addFX(head, life: 0.06, velocity: dir * speed, shrink: false)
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

    // MARK: - Raycasts

    /// Nearest world/bot hit along a ray. Skips effect entities.
    func castRay(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float, ignoreBot: Bool = false) -> WorldHit? {
        guard GameMath.isFinite(origin), length > 0 else { return nil }
        let dir = GameMath.safeNormalize(direction)
        let hits = arView.scene.raycast(origin: origin, direction: dir, length: length,
                                        query: .all, mask: .all, relativeTo: nil)
        var best: WorldHit? = nil
        for h in hits {
            if h.entity.name == "fx" { continue }
            let bot = isBotEntity?(h.entity) ?? false
            if bot && ignoreBot { continue }
            let d = h.distance
            guard d.isFinite, d >= 0 else { continue }
            if let b = best, b.distance <= d { continue }
            var n = h.normal
            if !GameMath.isFinite(n) || simd_length(n) < 1e-4 {
                n = -dir
            } else {
                n = simd_normalize(n)
            }
            // Make sure the normal faces the incoming ray.
            if simd_dot(n, dir) > 0 { n = -n }
            best = WorldHit(position: h.position, normal: n, distance: d, isBot: bot)
        }
        return best
    }

    /// True if nothing solid is between the two points (bot ignored).
    func hasLineOfSight(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Bool {
        let delta = b - a
        let dist = simd_length(delta)
        guard dist.isFinite else { return false }
        if dist < 0.05 { return true }
        let dir = delta / dist
        let start = a + dir * 0.03
        let len = dist - 0.06
        if len <= 0 { return true }
        if let hit = castRay(origin: start, direction: dir, length: len, ignoreBot: true) {
            return hit.distance >= len - 0.02
        }
        return true
    }

    /// Downward cast to find the surface under a point.
    func surfaceBelow(_ p: SIMD3<Float>, up: Float = 0.6, depth: Float = 3.0) -> SIMD3<Float>? {
        let origin = p + SIMD3<Float>(0, up, 0)
        if let hit = castRay(origin: origin, direction: SIMD3<Float>(0, -1, 0), length: up + depth, ignoreBot: true) {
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
        bbs.removeAll { !$0.alive }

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
        // Sub-steps so fast BBs never tunnel through thin walls.
        let travel = speed * dt
        let steps = max(1, min(24, Int(ceil(travel / 0.06))))
        let sdt = dt / Float(steps)

        for _ in 0..<steps {
            if !bb.alive { break }
            bb.age += sdt
            if bb.age > maxLife {
                bb.alive = false
                break
            }
            // Gravity + hop-up (backspin lift that fades over the first ~0.6 s).
            let hop = hopUp * max(0, 1 - bb.age / 0.6)
            bb.velocity.y += (gravity + hop) * sdt

            let start = bb.position
            let move = bb.velocity * sdt
            let dist = simd_length(move)
            var end = start + move

            if dist > 1e-5 {
                let dir = move / dist
                // Start slightly ahead to avoid re-hitting the surface we just bounced off.
                if let hit = castRay(origin: start, direction: dir, length: dist + 0.004) {
                    if hit.isBot {
                        if bb.owner == .player {
                            spawnSegment(from: start, to: hit.position, owner: bb.owner)
                            hitSpark(at: hit.position, color: Palette.gold)
                            onBotHit?(bb.bounces)
                            bb.alive = false
                            break
                        }
                        // Bot's own BB leaving its body: ignore and continue.
                    } else {
                        spawnSegment(from: start, to: hit.position, owner: bb.owner)
                        if bb.bounces >= maxBounces {
                            spawnSparks(at: hit.position, normal: hit.normal, color: Palette.spark, count: 3)
                            bb.alive = false
                            break
                        }
                        // Reflect: v - 2 dot(v, n) n
                        let n = hit.normal
                        let v = bb.velocity
                        var reflected = v - 2 * simd_dot(v, n) * n
                        reflected *= bounceKeep
                        if !GameMath.isFinite(reflected) || simd_length(reflected) < 0.8 {
                            bb.alive = false
                            break
                        }
                        bb.bounces += 1
                        bb.velocity = reflected
                        bb.position = hit.position + n * 0.006
                        spawnSparks(at: hit.position, normal: n, color: Palette.spark, count: 7)
                        onRicochet?(hit.position)
                        continue
                    }
                }
            }

            // Bot BB hitting the player (camera).
            if bb.owner == .bot && bb.age > 0.05 {
                if segmentDistance(point: cameraPosition, a: start, b: end) < playerHitRadius {
                    hitSpark(at: end, color: Palette.botTracer)
                    onPlayerHit?()
                    bb.alive = false
                    break
                }
            }

            spawnSegment(from: start, to: end, owner: bb.owner)
            bb.position = end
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

    // MARK: - Effects

    private func spawnSegment(from a: SIMD3<Float>, to b: SIMD3<Float>, owner: BBOwner) {
        let d = b - a
        let len = simd_length(d)
        guard len.isFinite, len > 0.002, GameMath.isFinite(a), GameMath.isFinite(b) else { return }
        let mesh = owner == .player ? playerTracerMesh : botTracerMesh
        let color = owner == .player ? Palette.playerTracer : Palette.botTracer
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

    private func addFX(_ e: Entity, life: Float, velocity: SIMD3<Float>, shrink: Bool) {
        if fx.count >= maxFX {
            let old = fx.removeFirst()
            old.entity.removeFromParent()
        }
        fxRoot.addChild(e)
        fx.append(FX(entity: e, life: life, maxLife: life, velocity: velocity, shrink: shrink))
    }
}
