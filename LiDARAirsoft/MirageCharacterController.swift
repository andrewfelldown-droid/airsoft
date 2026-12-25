import Foundation
import UIKit
import RealityKit
import simd

/// Playable 6-inch articulated fighter that walks, jumps, and shoots on the scanned LiDAR floor.
/// Locomotion, flips, wall-run, and look mapping come from `RuinedParkourMotor`.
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
    private let motor = RuinedParkourMotor()

    private let authoredHeight: Float = 1.8
    private(set) var height: Float = GameSettings.mirageHeight
    var scale: Float { height / authoredHeight }

    private(set) var isActive = false
    var yaw: Float { motor.yaw }
    var pitch: Float { motor.pitch }
    var cameraYaw: Float { motor.cameraYaw }
    var cameraPitch: Float { motor.cameraPitch }
    var cameraRoll: Float { motor.cameraRoll }
    var isWallRunning: Bool { motor.isWallRunning }
    var isGrounded: Bool { motor.grounded }
    var isFlipping: Bool { motor.isFlipping }
    var canStopFire: Bool { motor.canStopFire }
    var invertRightStick: Bool {
        get { motor.invertRightStick }
        set { motor.invertRightStick = newValue }
    }

    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)? {
        get { motor.surfaceBelow }
        set { motor.surfaceBelow = newValue }
    }
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)? {
        get { motor.lineOfSight }
        set { motor.lineOfSight = newValue }
    }
    var wallProbe: ((SIMD3<Float>, SIMD3<Float>, Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)?)? {
        get { motor.wallProbe }
        set { motor.wallProbe = newValue }
    }

    var position: SIMD3<Float> { root.position(relativeTo: nil) }

    var shoulderWorld: SIMD3<Float> {
        return torsoPivot.convert(position: SIMD3<Float>(0.04, 0.42, -0.08), to: nil)
    }

    var aimDirection: SIMD3<Float> {
        return motor.aimDirection
    }

    var cameraForwardFlat: SIMD3<Float> {
        return motor.cameraForwardFlat
    }

    var cameraRightFlat: SIMD3<Float> {
        return motor.cameraRightFlat
    }

    var headWorldCenter: SIMD3<Float> {
        return headPivot.convert(position: SIMD3<Float>(0, 0.14, 0), to: nil)
    }

    var lookTarget: SIMD3<Float> {
        return position + SIMD3<Float>(0, height * 0.78, 0)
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
        motor.setHeight(height)
        root.scale = SIMD3<Float>(repeating: height / authoredHeight)
    }

    func spawn(at p: SIMD3<Float>, facing target: SIMD3<Float>) {
        guard GameMath.isFinite(p) else { return }
        motor.setHeight(height)
        motor.spawn(at: p, facing: target)
        root.setPosition(p, relativeTo: nil)
        body.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        root.setOrientation(simd_quatf(angle: motor.yaw, axis: SIMD3<Float>(0, 1, 0)), relativeTo: nil)
        root.isEnabled = true
        isActive = true
        marker.isEnabled = true
    }

    func recall() {
        isActive = false
        root.isEnabled = false
        motor.recall()
        body.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    }

    func queueJump() {
        motor.queueJump()
    }

    func applyAimAssist(toward worldPoint: SIMD3<Float>, blend: Float) {
        motor.applyAimAssist(toward: worldPoint, from: shoulderWorld, blend: blend)
    }

    func update(dt rawDt: Float, move: SIMD2<Float>, look: SIMD2<Float>) {
        guard isActive else { return }
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }
        motor.update(dt: dt, move: move, look: look)
        root.setOrientation(simd_quatf(angle: motor.yaw, axis: SIMD3<Float>(0, 1, 0)), relativeTo: nil)
        root.setPosition(motor.position, relativeTo: nil)
        animate(dt: dt, moving: motor.moving || motor.isWallRunning)
    }

    private func animate(dt: Float, moving: Bool) {
        let grounded = motor.grounded
        let isWallRunning = motor.isWallRunning
        let swing: Float = (moving && (grounded || isWallRunning)) ? sin(motor.walkPhase) * (isWallRunning ? 0.72 : 0.55) : 0
        leftLeg.orientation = simd_quatf(angle: swing, axis: SIMD3<Float>(1, 0, 0))
        rightLeg.orientation = simd_quatf(angle: -swing, axis: SIMD3<Float>(1, 0, 0))
        let arm: Float = grounded ? -0.85 : (isWallRunning ? -0.55 : -0.35)
        leftArm.orientation = simd_quatf(angle: arm, axis: SIMD3<Float>(1, 0, 0))
        rightArm.orientation = simd_quatf(angle: arm - motor.pitch * 0.4, axis: SIMD3<Float>(1, 0, 0))
        headPivot.orientation = simd_quatf(angle: motor.pitch, axis: SIMD3<Float>(1, 0, 0))

        var pose = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        if isWallRunning {
            pose = simd_quatf(angle: motor.wallSide * RuinedControlsCartridge.wallRunBodyTilt, axis: SIMD3<Float>(0, 0, 1))
        }
        if motor.flipKind.isFlipping {
            let angle = motor.flipAngle
            pose = pose * flipOrientation(kind: motor.flipKind, angle: angle)
        } else if motor.landingRecover > 0 {
            let t = 1 - motor.landingRecover / 0.16
            pose = simd_slerp(body.orientation, pose, min(1, t + dt * 8))
        } else if grounded {
            pose = simd_slerp(body.orientation, pose, min(1, dt * 12))
        }
        body.orientation = pose
    }

    private func flipOrientation(kind: RuinedFlipKind, angle: Float) -> simd_quatf {
        switch kind {
        case .front:
            // Character forward is local -Z. Negative pitch around +X sends the head over the nose.
            return simd_quatf(angle: -angle, axis: SIMD3<Float>(1, 0, 0))
        case .back:
            return simd_quatf(angle: angle, axis: SIMD3<Float>(1, 0, 0))
        case .sideLeft:
            // Positive roll around +Z sends the head toward local -X (left).
            return simd_quatf(angle: angle, axis: SIMD3<Float>(0, 0, 1))
        case .sideRight:
            return simd_quatf(angle: -angle, axis: SIMD3<Float>(0, 0, 1))
        case .offAxisFrontRight:
            return simd_quatf(angle: -angle, axis: GameMath.safeNormalize(SIMD3<Float>(1, 0, -1), fallback: SIMD3<Float>(1, 0, 0)))
        case .offAxisFrontLeft:
            return simd_quatf(angle: -angle, axis: GameMath.safeNormalize(SIMD3<Float>(1, 0, 1), fallback: SIMD3<Float>(1, 0, 0)))
        case .offAxisBackRight:
            return simd_quatf(angle: angle, axis: GameMath.safeNormalize(SIMD3<Float>(1, 0, 1), fallback: SIMD3<Float>(1, 0, 0)))
        case .offAxisBackLeft:
            return simd_quatf(angle: angle, axis: GameMath.safeNormalize(SIMD3<Float>(1, 0, -1), fallback: SIMD3<Float>(1, 0, 0)))
        case .none:
            return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        }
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
