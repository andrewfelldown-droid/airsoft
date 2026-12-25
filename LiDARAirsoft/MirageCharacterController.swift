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
    private(set) var cameraYaw: Float = 0
    private(set) var cameraPitch: Float = 0.18
    private(set) var cameraRoll: Float = 0
    private(set) var isWallRunning = false
    var isGrounded: Bool { grounded }
    var isFlipping: Bool { flipKind != .none }
    var canStopFire: Bool { grounded && !isWallRunning && flipKind == .none }
    private var verticalVelocity: Float = 0
    private var horizontalVelocity = SIMD3<Float>(repeating: 0)
    private var grounded = true
    private var walkPhase: Float = 0
    private var jumpQueued = false
    private var airJumpsLeft = 1
    private var lastMove = SIMD2<Float>(repeating: 0)
    private var wallNormal = SIMD3<Float>(0, 0, 1)
    private var wallTangent = SIMD3<Float>(1, 0, 0)
    private var wallRunTime: Float = 0
    private var wallSide: Float = 1
    private var flipKind: FlipKind = .none
    private var flipTime: Float = 0
    private let flipDuration: Float = 0.38
    private var landingRecover: Float = 0

    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?
    var wallProbe: ((SIMD3<Float>, SIMD3<Float>, Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)?)?

    private enum FlipKind {
        case none
        case front
        case back
        case sideLeft
        case sideRight
    }

    var position: SIMD3<Float> { root.position(relativeTo: nil) }

    var shoulderWorld: SIMD3<Float> {
        return torsoPivot.convert(position: SIMD3<Float>(0.04, 0.42, -0.08), to: nil)
    }

    var aimDirection: SIMD3<Float> {
        return GameMath.yawPitchDirection(yaw: cameraYaw, pitch: cameraPitch)
    }

    var cameraForwardFlat: SIMD3<Float> {
        return GameMath.safeNormalize(SIMD3<Float>(-sin(cameraYaw), 0, -cos(cameraYaw)), fallback: SIMD3<Float>(0, 0, -1))
    }

    var cameraRightFlat: SIMD3<Float> {
        return GameMath.safeNormalize(SIMD3<Float>(cos(cameraYaw), 0, -sin(cameraYaw)), fallback: SIMD3<Float>(1, 0, 0))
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
        root.scale = SIMD3<Float>(repeating: height / authoredHeight)
    }

    func spawn(at p: SIMD3<Float>, facing target: SIMD3<Float>) {
        guard GameMath.isFinite(p) else { return }
        root.setPosition(p, relativeTo: nil)
        let dir = SIMD3<Float>(target.x - p.x, 0, target.z - p.z)
        yaw = atan2(-dir.x, -dir.z)
        cameraYaw = yaw
        pitch = 0
        cameraPitch = 0.16
        cameraRoll = 0
        verticalVelocity = 0
        horizontalVelocity = .zero
        grounded = true
        jumpQueued = false
        airJumpsLeft = 1
        isWallRunning = false
        wallRunTime = 0
        flipKind = .none
        flipTime = 0
        landingRecover = 0
        body.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        root.setOrientation(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)), relativeTo: nil)
        root.isEnabled = true
        isActive = true
        marker.isEnabled = true
    }

    func recall() {
        isActive = false
        root.isEnabled = false
        verticalVelocity = 0
        horizontalVelocity = .zero
        grounded = true
        jumpQueued = false
        airJumpsLeft = 1
        isWallRunning = false
        cameraRoll = 0
        flipKind = .none
        flipTime = 0
        body.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    }

    func queueJump() {
        jumpQueued = true
    }

    func applyAimAssist(toward worldPoint: SIMD3<Float>, blend: Float) {
        let delta = worldPoint - shoulderWorld
        let flat = simd_length(SIMD3<Float>(delta.x, 0, delta.z))
        guard flat > 0.02, GameMath.isFinite(delta) else { return }
        let desiredYaw = atan2(-delta.x, -delta.z)
        let desiredPitch = GameMath.clamp(atan2(delta.y, flat), -0.55, 0.72)
        let t = GameMath.clamp(blend, 0, 1)
        cameraYaw = lerpAngle(cameraYaw, desiredYaw, t)
        cameraPitch = cameraPitch + (desiredPitch - cameraPitch) * t
        yaw = cameraYaw
        pitch = cameraPitch
    }

    func update(dt rawDt: Float, move: SIMD2<Float>, look: SIMD2<Float>) {
        guard isActive else { return }
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }

        lastMove = move
        cameraYaw += look.x * 2.6 * dt
        cameraPitch = GameMath.clamp(cameraPitch + look.y * 1.7 * dt, -0.42, 0.78)
        yaw = cameraYaw
        pitch = cameraPitch
        root.setOrientation(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)), relativeTo: nil)

        let wish = cameraForwardFlat * move.y + cameraRightFlat * move.x
        let wishLen = simd_length(wish)
        var moving = false
        var next = position

        if isWallRunning {
            moving = updateWallRun(dt: dt, wish: wish, wishLen: wishLen, next: &next)
        } else {
            if wishLen > 0.08 {
                let dir = wish / wishLen
                let speed: Float = grounded ? (0.62 + 0.42 * min(1, wishLen)) : (0.70 + 0.38 * min(1, wishLen))
                let step = dir * speed * dt
                let candidate = SIMD3<Float>(next.x + step.x, next.y, next.z + step.z)
                if grounded {
                    if isWalkable(from: next, to: candidate) {
                        next = candidate
                        moving = true
                        walkPhase += dt * 11
                    }
                } else {
                    next = candidate
                    moving = true
                    walkPhase += dt * 11
                }
            }

            if !grounded {
                tryStartWallRun(from: next, wish: wish, wishLen: wishLen)
            }
        }

        handleJumpInput(wish: wish, wishLen: wishLen)

        if isWallRunning {
            verticalVelocity -= 1.7 * dt
            next.y += verticalVelocity * dt
            cameraRoll += ((-wallSide) * 0.20 - cameraRoll) * min(1, dt * 8)
        } else {
            cameraRoll += (0 - cameraRoll) * min(1, dt * 7)
            if !grounded {
                verticalVelocity -= 8.4 * dt
                next.y += verticalVelocity * dt
                next.x += horizontalVelocity.x * dt
                next.z += horizontalVelocity.z * dt
                horizontalVelocity *= max(0, 1 - dt * 1.6)
            } else {
                horizontalVelocity = .zero
            }
        }

        if let floor = surfaceBelow?(next + SIMD3<Float>(0, 0.08, 0)) {
            if next.y <= floor.y + 0.004 {
                if !grounded {
                    landingRecover = 0.16
                }
                next.y = floor.y + 0.004
                verticalVelocity = 0
                grounded = true
                isWallRunning = false
                airJumpsLeft = 1
            } else if grounded && abs(floor.y - next.y) < 0.12 {
                next.y += (floor.y + 0.004 - next.y) * min(1, dt * 14)
            } else if next.y > floor.y + 0.02 {
                grounded = false
            }
        } else if !isWallRunning {
            grounded = false
        }

        if flipKind != .none {
            flipTime += dt
            if flipTime >= flipDuration {
                flipKind = .none
                flipTime = 0
            }
        }
        if landingRecover > 0 {
            landingRecover = max(0, landingRecover - dt)
        }

        root.setPosition(next, relativeTo: nil)
        animate(dt: dt, moving: moving || isWallRunning)
    }

    private func handleJumpInput(wish: SIMD3<Float>, wishLen: Float) {
        guard jumpQueued else { return }
        jumpQueued = false
        if isWallRunning {
            wallJump(wish: wish, wishLen: wishLen)
            return
        }
        if grounded {
            verticalVelocity = 1.55
            grounded = false
            if wishLen > 0.18 {
                beginFlip(wish: wish)
            }
            return
        }
        if airJumpsLeft > 0 {
            airJumpsLeft -= 1
            verticalVelocity = 1.42
            if wishLen > 0.12 {
                beginFlip(wish: wish)
            } else {
                beginFlip(wish: cameraForwardFlat)
            }
        }
    }

    private func wallJump(wish: SIMD3<Float>, wishLen: Float) {
        isWallRunning = false
        grounded = false
        airJumpsLeft = 1
        verticalVelocity = 1.48
        var push = wallNormal * 0.95
        if wishLen > 0.1 {
            push += GameMath.safeNormalize(wish) * 0.28
        } else {
            push += wallTangent * 0.22
        }
        horizontalVelocity = SIMD3<Float>(push.x, 0, push.z)
        beginFlip(wish: wallSide > 0 ? -cameraRightFlat : cameraRightFlat)
        wallRunTime = 0
    }

    private func tryStartWallRun(from p: SIMD3<Float>, wish: SIMD3<Float>, wishLen: Float) {
        guard wishLen > 0.22, verticalVelocity < 1.1 else { return }
        guard let wall = detectWall(from: p, wish: wish) else { return }
        let n = wall.normal
        var tangent = simd_cross(SIMD3<Float>(0, 1, 0), n)
        tangent = GameMath.safeNormalize(SIMD3<Float>(tangent.x, 0, tangent.z), fallback: cameraForwardFlat)
        if simd_dot(tangent, wish) < 0 { tangent = -tangent }
        wallNormal = n
        wallTangent = tangent
        wallSide = simd_dot(n, cameraRightFlat) >= 0 ? -1 : 1
        isWallRunning = true
        wallRunTime = 0
        grounded = false
        verticalVelocity = max(verticalVelocity, 0.18)
        airJumpsLeft = 1
    }

    private func updateWallRun(dt: Float, wish: SIMD3<Float>, wishLen: Float, next: inout SIMD3<Float>) -> Bool {
        wallRunTime += dt
        guard wishLen > 0.16, wallRunTime < 1.55, let wall = detectWall(from: next, wish: wish) else {
            isWallRunning = false
            return false
        }
        wallNormal = wall.normal
        var tangent = simd_cross(SIMD3<Float>(0, 1, 0), wallNormal)
        tangent = GameMath.safeNormalize(SIMD3<Float>(tangent.x, 0, tangent.z), fallback: wallTangent)
        if simd_dot(tangent, wallTangent) < 0 { tangent = -tangent }
        if wishLen > 0.16 && simd_dot(tangent, wish) < 0 { tangent = -tangent }
        wallTangent = tangent
        let speed: Float = 0.78 + 0.28 * min(1, wishLen)
        next += wallTangent * speed * dt
        let standOff: Float = 0.030
        let attached = wall.point + wallNormal * standOff
        next.x += (attached.x - next.x) * min(1, dt * 14)
        next.z += (attached.z - next.z) * min(1, dt * 14)
        walkPhase += dt * 14
        return true
    }

    private func detectWall(from p: SIMD3<Float>, wish: SIMD3<Float>) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        guard let probe = wallProbe else { return nil }
        let chest = p + SIMD3<Float>(0, height * 0.58, 0)
        var dirs: [SIMD3<Float>] = [cameraRightFlat, -cameraRightFlat, cameraForwardFlat, -cameraForwardFlat]
        if simd_length(wish) > 0.08 {
            dirs.append(GameMath.safeNormalize(wish))
        }
        var best: (point: SIMD3<Float>, normal: SIMD3<Float>)? = nil
        var bestD = Float.greatestFiniteMagnitude
        for dir in dirs {
            guard let hit = probe(chest, dir, 0.14) else { continue }
            var n = GameMath.safeNormalize(hit.normal, fallback: -dir)
            if simd_dot(n, dir) > 0 { n = -n }
            if abs(n.y) > 0.42 { continue }
            n.y = 0
            n = GameMath.safeNormalize(n, fallback: -dir)
            let d = simd_distance(chest, hit.point)
            if d < bestD {
                bestD = d
                best = (hit.point, n)
            }
        }
        return best
    }

    private func beginFlip(wish: SIMD3<Float>) {
        let forwardAmt = simd_dot(wish, cameraForwardFlat)
        let sideAmt = simd_dot(wish, cameraRightFlat)
        if abs(sideAmt) > abs(forwardAmt) + 0.08 {
            flipKind = sideAmt >= 0 ? .sideRight : .sideLeft
        } else if forwardAmt < -0.08 {
            flipKind = .back
        } else {
            flipKind = .front
        }
        flipTime = 0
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
        let swing: Float = (moving && (grounded || isWallRunning)) ? sin(walkPhase) * (isWallRunning ? 0.72 : 0.55) : 0
        leftLeg.orientation = simd_quatf(angle: swing, axis: SIMD3<Float>(1, 0, 0))
        rightLeg.orientation = simd_quatf(angle: -swing, axis: SIMD3<Float>(1, 0, 0))
        let arm: Float = grounded ? -0.85 : (isWallRunning ? -0.55 : -0.35)
        leftArm.orientation = simd_quatf(angle: arm, axis: SIMD3<Float>(1, 0, 0))
        rightArm.orientation = simd_quatf(angle: arm - pitch * 0.4, axis: SIMD3<Float>(1, 0, 0))
        headPivot.orientation = simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))

        var pose = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        if isWallRunning {
            pose = simd_quatf(angle: wallSide * 0.42, axis: SIMD3<Float>(0, 0, 1))
        }
        if flipKind != .none {
            let u = GameMath.clamp(flipTime / max(0.05, flipDuration), 0, 1)
            let eased = u * u * (3 - 2 * u)
            let angle = eased * Float.pi * 2
            let flip: simd_quatf
            switch flipKind {
            case .front:
                flip = simd_quatf(angle: angle, axis: SIMD3<Float>(1, 0, 0))
            case .back:
                flip = simd_quatf(angle: -angle, axis: SIMD3<Float>(1, 0, 0))
            case .sideLeft:
                flip = simd_quatf(angle: -angle, axis: SIMD3<Float>(0, 0, 1))
            case .sideRight:
                flip = simd_quatf(angle: angle, axis: SIMD3<Float>(0, 0, 1))
            case .none:
                flip = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
            }
            pose = pose * flip
        } else if landingRecover > 0 {
            let t = 1 - landingRecover / 0.16
            pose = simd_slerp(body.orientation, pose, min(1, t + dt * 8))
        } else if grounded {
            pose = simd_slerp(body.orientation, pose, min(1, dt * 12))
        }
        body.orientation = pose
        _ = lastMove
    }

    private func lerpAngle(_ a: Float, _ b: Float, _ t: Float) -> Float {
        var d = b - a
        while d > Float.pi { d -= Float.pi * 2 }
        while d < -Float.pi { d += Float.pi * 2 }
        return a + d * t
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
