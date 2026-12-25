import Foundation
import UIKit
import RealityKit
import simd

/// Playable 6-inch articulated fighter that walks, jumps, and shoots on the scanned LiDAR floor.
final class MirageCharacterController {
    let root = Entity()
    private let body = Entity()
    private let torsoPivot = Entity()
    private let headPivot = Entity()
    private var leftArm = Entity()
    private var rightArm = Entity()
    private var leftLeg = Entity()
    private var rightLeg = Entity()
    private let bowMount = Entity()
    private let marker = ModelEntity()

    private let authoredHeight: Float = 1.8
    private(set) var height: Float = GameSettings.mirageHeight
    var scale: Float { height / authoredHeight }

    private(set) var isActive = false
    private(set) var yaw: Float = 0
    private(set) var pitch: Float = 0
    private var verticalVelocity: Float = 0
    private var grounded = true
    private var walkPhase: Float = 0
    private var jumpQueued = false

    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?

    var position: SIMD3<Float> { root.position(relativeTo: nil) }

    var shoulderWorld: SIMD3<Float> {
        return torsoPivot.convert(position: SIMD3<Float>(0.04, 0.42, -0.08), to: nil)
    }

    var aimDirection: SIMD3<Float> {
        return GameMath.yawPitchDirection(yaw: yaw, pitch: pitch)
    }

    var headWorldCenter: SIMD3<Float> {
        return headPivot.convert(position: SIMD3<Float>(0, 0.14, 0), to: nil)
    }

    init() {
        root.name = "mirage-character"
        root.addChild(body)
        buildBody()
        setHeight(GameSettings.mirageHeight)
        root.isEnabled = false
    }

    func setHeight(_ h: Float) {
        height = GameMath.clamp(h, 0.14, 0.28)
        root.scale = SIMD3<Float>(repeating: height / authoredHeight)
    }

    func spawn(at p: SIMD3<Float>, facing target: SIMD3<Float>) {
        guard GameMath.isFinite(p) else { return }
        root.setPosition(p, relativeTo: nil)
        let dir = SIMD3<Float>(target.x - p.x, 0, target.z - p.z)
        yaw = atan2(-dir.x, -dir.z)
        pitch = 0
        verticalVelocity = 0
        grounded = true
        root.setOrientation(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)), relativeTo: nil)
        root.isEnabled = true
        isActive = true
        marker.isEnabled = true
    }

    func recall() {
        isActive = false
        root.isEnabled = false
        verticalVelocity = 0
        grounded = true
        jumpQueued = false
    }

    func queueJump() {
        jumpQueued = true
    }

    func update(dt rawDt: Float, move: SIMD2<Float>, look: SIMD2<Float>) {
        guard isActive else { return }
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }

        yaw += look.x * 2.4 * dt
        pitch = GameMath.clamp(pitch + look.y * 1.6 * dt, -0.85, 0.85)
        root.setOrientation(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)), relativeTo: nil)

        let forward = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        let wish = forward * move.y + right * move.x
        let wishLen = simd_length(wish)
        var moving = false
        var next = position
        if wishLen > 0.08 {
            let dir = wish / wishLen
            let speed: Float = 0.55 + 0.35 * min(1, wishLen)
            let step = dir * speed * dt
            let candidate = SIMD3<Float>(next.x + step.x, next.y, next.z + step.z)
            if isWalkable(from: next, to: candidate) {
                next = candidate
                moving = true
                walkPhase += dt * 10
            }
        }

        if jumpQueued && grounded {
            verticalVelocity = 1.35
            grounded = false
            jumpQueued = false
        } else {
            jumpQueued = false
        }

        if !grounded {
            verticalVelocity -= 4.6 * dt
            next.y += verticalVelocity * dt
        }

        if let floor = surfaceBelow?(next + SIMD3<Float>(0, 0.08, 0)) {
            if next.y <= floor.y + 0.004 {
                next.y = floor.y + 0.004
                verticalVelocity = 0
                grounded = true
            } else if grounded && abs(floor.y - next.y) < 0.12 {
                next.y += (floor.y + 0.004 - next.y) * min(1, dt * 12)
            }
        } else if grounded {
            // Keep last known height if the mesh is briefly missing.
        }

        root.setPosition(next, relativeTo: nil)
        animate(dt: dt, moving: moving)
    }

    private func isWalkable(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Bool {
        let delta = SIMD3<Float>(b.x - a.x, 0, b.z - a.z)
        let d = simd_length(delta)
        guard d.isFinite, d > 1e-5 else { return true }
        let dir = delta / d
        if let los = lineOfSight {
            for h in [0.04, 0.10, 0.14] as [Float] {
                let start = a + SIMD3<Float>(0, h, 0)
                let end = b + dir * 0.03 + SIMD3<Float>(0, h, 0)
                if !los(start, end) { return false }
            }
        }
        if let sb = surfaceBelow {
            if let s = sb(b + SIMD3<Float>(0, 0.06, 0)) {
                if abs(s.y - a.y) > 0.10 && grounded { return false }
            }
        }
        return true
    }

    private func animate(dt: Float, moving: Bool) {
        let swing: Float = moving && grounded ? sin(walkPhase) * 0.55 : 0
        leftLeg.orientation = simd_quatf(angle: swing, axis: SIMD3<Float>(1, 0, 0))
        rightLeg.orientation = simd_quatf(angle: -swing, axis: SIMD3<Float>(1, 0, 0))
        let arm: Float = grounded ? -0.85 : -0.35
        leftArm.orientation = simd_quatf(angle: arm, axis: SIMD3<Float>(1, 0, 0))
        rightArm.orientation = simd_quatf(angle: arm - pitch * 0.4, axis: SIMD3<Float>(1, 0, 0))
        headPivot.orientation = simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
        _ = dt
    }

    private func mat(_ color: UIColor, metallic: Bool = false) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color)
        m.roughness = .init(floatLiteral: metallic ? 0.32 : 0.78)
        m.metallic = .init(floatLiteral: metallic ? 1.0 : 0.0)
        return m
    }

    private func box(_ size: SIMD3<Float>, _ color: UIColor, metallic: Bool = false) -> ModelEntity {
        return ModelEntity(mesh: .generateBox(size: size, cornerRadius: min(size.x, min(size.y, size.z)) * 0.18),
                           materials: [mat(color, metallic: metallic)])
    }

    private func buildBody() {
        let armor = UIColor(red: 0.18, green: 0.42, blue: 0.62, alpha: 1)
        let plate = UIColor(red: 0.10, green: 0.16, blue: 0.22, alpha: 1)
        let trim = UIColor(red: 0.35, green: 0.92, blue: 1.0, alpha: 1)
        let skin = UIColor(red: 0.78, green: 0.62, blue: 0.50, alpha: 1)
        let boot = UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1)

        for side in [-1, 1] as [Float] {
            let leg = Entity()
            leg.position = SIMD3<Float>(side * 0.11, 0.92, 0)
            let thigh = box(SIMD3<Float>(0.16, 0.46, 0.18), armor)
            thigh.position = SIMD3<Float>(0, -0.23, 0)
            let shin = box(SIMD3<Float>(0.14, 0.40, 0.16), armor)
            shin.position = SIMD3<Float>(0, -0.64, 0)
            let shoe = box(SIMD3<Float>(0.15, 0.10, 0.27), boot)
            shoe.position = SIMD3<Float>(0, -0.87, -0.04)
            leg.addChild(thigh)
            leg.addChild(shin)
            leg.addChild(shoe)
            body.addChild(leg)
            if side < 0 { leftLeg = leg } else { rightLeg = leg }
        }

        torsoPivot.position = SIMD3<Float>(0, 0.92, 0)
        body.addChild(torsoPivot)
        let pelvis = box(SIMD3<Float>(0.34, 0.18, 0.22), armor)
        pelvis.position = SIMD3<Float>(0, 0.04, 0)
        torsoPivot.addChild(pelvis)
        let torso = box(SIMD3<Float>(0.40, 0.52, 0.24), armor)
        torso.position = SIMD3<Float>(0, 0.36, 0)
        torsoPivot.addChild(torso)
        let carrier = box(SIMD3<Float>(0.42, 0.40, 0.30), plate)
        carrier.position = SIMD3<Float>(0, 0.38, 0)
        torsoPivot.addChild(carrier)
        let glow = box(SIMD3<Float>(0.16, 0.04, 0.02), trim)
        glow.position = SIMD3<Float>(0, 0.50, -0.16)
        torsoPivot.addChild(glow)

        headPivot.position = SIMD3<Float>(0, 0.66, 0)
        torsoPivot.addChild(headPivot)
        let head = ModelEntity(mesh: .generateSphere(radius: 0.115), materials: [mat(skin)])
        head.position = SIMD3<Float>(0, 0.13, 0)
        headPivot.addChild(head)
        let helm = ModelEntity(mesh: .generateSphere(radius: 0.132), materials: [mat(plate)])
        helm.position = SIMD3<Float>(0, 0.16, 0.01)
        helm.scale = SIMD3<Float>(1.0, 0.88, 1.04)
        headPivot.addChild(helm)
        let visor = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.20, 0.06, 0.03), cornerRadius: 0.01),
                                materials: [UnlitMaterial(color: trim)])
        visor.position = SIMD3<Float>(0, 0.13, -0.115)
        headPivot.addChild(visor)

        for side in [-1, 1] as [Float] {
            let arm = Entity()
            arm.position = SIMD3<Float>(side * 0.25, 0.56, 0)
            let upper = box(SIMD3<Float>(0.12, 0.30, 0.13), armor)
            upper.position = SIMD3<Float>(0, -0.15, 0)
            let fore = box(SIMD3<Float>(0.10, 0.28, 0.11), armor)
            fore.position = SIMD3<Float>(-side * 0.06, -0.30, -0.14)
            fore.orientation = simd_quatf(angle: -1.1, axis: SIMD3<Float>(1, 0, 0))
            arm.addChild(upper)
            arm.addChild(fore)
            arm.orientation = simd_quatf(angle: -0.9, axis: SIMD3<Float>(1, 0, 0))
            torsoPivot.addChild(arm)
            if side < 0 { leftArm = arm } else { rightArm = arm }
        }

        bowMount.position = SIMD3<Float>(0.05, 0.30, -0.34)
        torsoPivot.addChild(bowMount)
        let bow = box(SIMD3<Float>(0.03, 0.03, 0.52), UIColor(red: 0.55, green: 0.38, blue: 0.22, alpha: 1))
        bow.position = SIMD3<Float>(0, 0.02, -0.10)
        bowMount.addChild(bow)

        marker.model = ModelComponent(mesh: .generateSphere(radius: 0.035), materials: [UnlitMaterial(color: Palette.mirageGlow)])
        marker.position = SIMD3<Float>(0, 0.02, 0)
        marker.name = "fx"
        root.addChild(marker)
    }
}
