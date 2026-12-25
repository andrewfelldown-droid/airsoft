import Foundation
import UIKit
import RealityKit
import simd

/// Procedural ducks that swoop through the scanned room / hallway volume.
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
    private var duckScale: Float = GameSettings.defaultDuckScale
    private var fieldOfView: Float = GameSettings.defaultFOV
    private let meshes = DuckMeshCache()
    private var materialsByLook: [DuckLook: DuckMaterialSet] = [:]
    private var clearHitboxMaterial: UnlitMaterial

    var candidatePoints: (() -> [SIMD3<Float>])?
    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?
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

    func applyTuning(scale: Float, fov: Float) {
        let nextScale = GameMath.clamp(scale, GameSettings.minDuckScale, GameSettings.maxDuckScale)
        let nextFOV = GameMath.clamp(fov, GameSettings.minFOV, GameSettings.maxFOV)
        if abs(nextScale - duckScale) < 0.0001 && abs(nextFOV - fieldOfView) < 0.0001 {
            return
        }
        duckScale = nextScale
        fieldOfView = nextFOV
        refreshLiveDuckScales()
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
                p.y = max(p.y, floor.y + 0.42)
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
        let far = spawnDistanceScale()
        var origin = player + SIMD3<Float>(Float.random(in: -3.4...3.4), 0.95, Float.random(in: (-10.5 * far)...(-3.4 * far)))
        var dest = player + SIMD3<Float>(Float.random(in: -3.4...3.4), 1.15, Float.random(in: (3.4 * far)...(10.5 * far)))
        if pts.count >= 2 {
            let a = pts.randomElement() ?? origin
            var b = pts.randomElement() ?? dest
            var tries = 0
            while GameMath.horizontalDistance(a, b) < 3.1 && tries < 8 {
                b = pts.randomElement() ?? b
                tries += 1
            }
            origin = a
            dest = b
        }
        if let floor = surfaceBelow?(origin) { origin.y = floor.y + Float.random(in: 0.70...1.55) }
        else { origin.y = player.y - 0.25 }
        if let floor = surfaceBelow?(dest) { dest.y = floor.y + Float.random(in: 0.70...1.65) }
        else { dest.y = origin.y }

        if let los = lineOfSight, !los(origin, dest) {
            dest = origin + GameMath.safeNormalize(dest - origin) * min(7.2, GameMath.horizontalDistance(origin, dest))
            dest.y = origin.y
        }

        let look = duckLook(at: colorIndex)
        colorIndex += 1
        let palette = Self.palette(for: look)
        let built = makeDuck(look: look)
        let scale = visualScale()
        built.entity.scale = SIMD3<Float>(repeating: scale)
        built.entity.setPosition(origin, relativeTo: nil)
        root.addChild(built.entity)
        let duration = Float.random(in: 4.6...7.4) / (1.0 + Float(wave) * 0.06)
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
                          radius: 0.11 * scale,
                          color: palette.pop))
    }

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

    private func refreshLiveDuckScales() {
        let scale = visualScale()
        for i in ducks.indices where ducks[i].alive {
            ducks[i].entity.scale = SIMD3<Float>(repeating: scale)
            ducks[i].radius = 0.11 * scale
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
