import Foundation
import UIKit
import RealityKit
import simd

/// One shoot-through opening on a scanned wall. Bullets that hit the wall
/// inside this rectangle keep flying; the rest of the wall still blocks.
struct ShootThroughWindow: Equatable {
    var id: UUID
    var center: SIMD3<Float>
    var normal: SIMD3<Float>
    var width: Float
    var height: Float
    var autoSpawned: Bool

    var right: SIMD3<Float> {
        let n = GameMath.safeNormalize(SIMD3<Float>(normal.x, 0, normal.z), fallback: SIMD3<Float>(0, 0, 1))
        return GameMath.safeNormalize(simd_cross(SIMD3<Float>(0, 1, 0), n), fallback: SIMD3<Float>(1, 0, 0))
    }

    var up: SIMD3<Float> { SIMD3<Float>(0, 1, 0) }

    func contains(_ point: SIMD3<Float>, planeSlop: Float = 0.14, inset: Float = 0.03) -> Bool {
        guard GameMath.isFinite(point) else { return false }
        let n = GameMath.safeNormalize(normal, fallback: SIMD3<Float>(0, 0, 1))
        let delta = point - center
        if abs(simd_dot(delta, n)) > planeSlop { return false }
        let localX = simd_dot(delta, right)
        let localY = simd_dot(delta, up)
        return abs(localX) <= max(0.08, width * 0.5 - inset) && abs(localY) <= max(0.08, height * 0.5 - inset)
    }
}

struct WindowNetPose: Codable, Equatable {
    var id: String
    var x: Float
    var y: Float
    var z: Float
    var nx: Float
    var ny: Float
    var nz: Float
    var width: Float
    var height: Float
    var autoSpawned: Bool

    init(_ window: ShootThroughWindow) {
        id = window.id.uuidString
        x = window.center.x
        y = window.center.y
        z = window.center.z
        nx = window.normal.x
        ny = window.normal.y
        nz = window.normal.z
        width = window.width
        height = window.height
        autoSpawned = window.autoSpawned
    }

    func makeWindow() -> ShootThroughWindow? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        let center = SIMD3<Float>(x, y, z)
        let normal = SIMD3<Float>(nx, ny, nz)
        guard GameMath.isFinite(center), GameMath.isFinite(normal) else { return nil }
        return ShootThroughWindow(
            id: uuid,
            center: center,
            normal: GameMath.safeNormalize(normal, fallback: SIMD3<Float>(0, 0, 1)),
            width: max(0.35, width),
            height: max(0.45, height),
            autoSpawned: autoSpawned
        )
    }
}

/// Places glowing framed openings on scanned walls and answers pass-through queries.
final class ShootThroughWindowController {
    static let entityName = "shoot-window"
    static let defaultWidth: Float = 0.74
    static let defaultHeight: Float = 0.96
    static let minSpacing: Float = 1.15

    private(set) var windows: [ShootThroughWindow] = []
    private var visuals: [UUID: Entity] = [:]
    private let root = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private weak var scene: Scene?
    private var lastAutoSignature: Int = 0

    var isEmpty: Bool { windows.isEmpty }
    var count: Int { windows.count }

    func attach(to scene: Scene) {
        self.scene = scene
        if root.parent == nil {
            scene.addAnchor(root)
        }
    }

    func setVisible(_ visible: Bool) {
        root.isEnabled = visible
    }

    func clear() {
        windows.removeAll()
        for (_, entity) in visuals { entity.removeFromParent() }
        visuals.removeAll()
        lastAutoSignature = 0
    }

    func snapshot() -> [WindowNetPose] {
        windows.map { WindowNetPose($0) }
    }

    func applySnapshot(_ poses: [WindowNetPose]) {
        let next = poses.compactMap { $0.makeWindow() }
        windows = next
        rebuildVisuals()
        lastAutoSignature = signature(of: next)
    }

    func rayPassesThrough(_ point: SIMD3<Float>) -> Bool {
        windows.contains { $0.contains(point) }
    }

    @discardableResult
    func place(at point: SIMD3<Float>, normal: SIMD3<Float>, autoSpawned: Bool) -> ShootThroughWindow? {
        guard GameMath.isFinite(point) else { return nil }
        var n = normal
        n.y = 0
        n = GameMath.safeNormalize(n, fallback: SIMD3<Float>(0, 0, 1))
        if windows.contains(where: { simd_distance($0.center, point) < 0.42 }) {
            return nil
        }
        var center = point
        if center.y < 0.85 { center.y = 1.18 }
        if center.y > 1.85 { center.y = 1.35 }
        let window = ShootThroughWindow(
            id: UUID(),
            center: center,
            normal: n,
            width: Self.defaultWidth,
            height: Self.defaultHeight,
            autoSpawned: autoSpawned
        )
        windows.append(window)
        spawnVisual(window)
        return window
    }

    func replaceAutoWindows(from spots: [(point: SIMD3<Float>, normal: SIMD3<Float>)], count: Int) {
        let kept = windows.filter { !$0.autoSpawned }
        windows = kept
        for (id, entity) in visuals where !kept.contains(where: { $0.id == id }) {
            entity.removeFromParent()
            visuals.removeValue(forKey: id)
        }

        let target = max(0, count)
        guard target > 0, !spots.isEmpty else {
            lastAutoSignature = signature(of: windows)
            return
        }

        let picked = pickSpacedSpots(spots, count: target, existing: kept)
        for spot in picked {
            _ = place(at: spot.point, normal: spot.normal, autoSpawned: true)
        }
        lastAutoSignature = signature(of: windows)
    }

    func autoWindowsMatch(count: Int, spots: [(point: SIMD3<Float>, normal: SIMD3<Float>)]) -> Bool {
        let autoCount = windows.filter(\.autoSpawned).count
        if count <= 0 { return autoCount == 0 }
        if autoCount == min(count, max(spots.count, autoCount)) && autoCount > 0 { return true }
        return false
    }

    private func pickSpacedSpots(
        _ spots: [(point: SIMD3<Float>, normal: SIMD3<Float>)],
        count: Int,
        existing: [ShootThroughWindow]
    ) -> [(point: SIMD3<Float>, normal: SIMD3<Float>)] {
        var usable = spots.filter { GameMath.isFinite($0.point) }
        usable.sort { a, b in
            let aa = atan2(a.point.x, a.point.z)
            let bb = atan2(b.point.x, b.point.z)
            if abs(aa - bb) > 0.001 { return aa < bb }
            return a.point.y < b.point.y
        }
        var picked: [(point: SIMD3<Float>, normal: SIMD3<Float>)] = []
        let step = max(1, usable.count / max(count * 3, 1))
        var i = 0
        while i < usable.count && picked.count < count {
            let spot = usable[i]
            let farFromPicked = picked.allSatisfy { simd_distance($0.point, spot.point) >= Self.minSpacing }
            let farFromExisting = existing.allSatisfy { simd_distance($0.center, spot.point) >= Self.minSpacing }
            if farFromPicked && farFromExisting {
                var p = spot.point
                if p.y < 0.9 || p.y > 1.7 { p.y = 1.22 }
                picked.append((p, spot.normal))
            }
            i += step
        }
        if picked.count < count {
            for spot in usable where picked.count < count {
                let farFromPicked = picked.allSatisfy { simd_distance($0.point, spot.point) >= Self.minSpacing * 0.72 }
                let farFromExisting = existing.allSatisfy { simd_distance($0.center, spot.point) >= Self.minSpacing * 0.72 }
                if farFromPicked && farFromExisting {
                    var p = spot.point
                    if p.y < 0.9 || p.y > 1.7 { p.y = 1.22 }
                    picked.append((p, spot.normal))
                }
            }
        }
        return picked
    }

    private func rebuildVisuals() {
        for (_, entity) in visuals { entity.removeFromParent() }
        visuals.removeAll()
        for window in windows {
            spawnVisual(window)
        }
    }

    private func spawnVisual(_ window: ShootThroughWindow) {
        let entity = makeFrame(window)
        root.addChild(entity)
        visuals[window.id] = entity
    }

    private func makeFrame(_ window: ShootThroughWindow) -> Entity {
        let rootEntity = Entity()
        rootEntity.name = Self.entityName
        rootEntity.position = window.center
        let n = GameMath.safeNormalize(window.normal, fallback: SIMD3<Float>(0, 0, 1))
        rootEntity.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: n)

        let glow = Palette.portalGlow
        var frameMat = UnlitMaterial(color: glow)
        frameMat.blending = .transparent(opacity: .init(floatLiteral: 0.92))
        var paneMat = UnlitMaterial(color: glow)
        paneMat.blending = .transparent(opacity: .init(floatLiteral: 0.16))

        let w = window.width
        let h = window.height
        let t: Float = 0.035
        let depth: Float = 0.028

        func bar(size: SIMD3<Float>, position: SIMD3<Float>, material: UnlitMaterial) -> ModelEntity {
            let bar = ModelEntity(mesh: .generateBox(size: size), materials: [material])
            bar.name = Self.entityName
            bar.position = position
            return bar
        }

        rootEntity.addChild(bar(size: SIMD3<Float>(w + t, t, depth), position: SIMD3<Float>(0, h * 0.5, 0), material: frameMat))
        rootEntity.addChild(bar(size: SIMD3<Float>(w + t, t, depth), position: SIMD3<Float>(0, -h * 0.5, 0), material: frameMat))
        rootEntity.addChild(bar(size: SIMD3<Float>(t, h, depth), position: SIMD3<Float>(-w * 0.5, 0, 0), material: frameMat))
        rootEntity.addChild(bar(size: SIMD3<Float>(t, h, depth), position: SIMD3<Float>(w * 0.5, 0, 0), material: frameMat))

        let pane = ModelEntity(mesh: .generatePlane(width: w * 0.92, depth: h * 0.92), materials: [paneMat])
        pane.name = Self.entityName
        pane.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        rootEntity.addChild(pane)
        return rootEntity
    }

    private func signature(of list: [ShootThroughWindow]) -> Int {
        var hash = list.count &* 1_000_003
        for window in list {
            hash ^= window.id.hashValue
            hash ^= Int(window.center.x * 100)
            hash ^= Int(window.center.z * 100) << 3
        }
        return hash
    }
}
