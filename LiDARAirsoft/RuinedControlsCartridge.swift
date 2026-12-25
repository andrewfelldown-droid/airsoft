import Foundation
import CoreGraphics
import simd

/// Locked, reusable Ruined / Fight Parkour cartridge.
/// Jump, directional flip, wall-run, wall-jump, gravity, air control, and two-thumb
/// floating analogs are ported from Andrew's Fight Parkour (`game.js`) and Ruined
/// (`main.js`) builds, then scaled to the ~6-inch Mirage character.
enum RuinedControlsCartridge {

    // MARK: - Source body (Fight Parkour)

    /// Fight Parkour fighter height (`PH = 1.8`).
    static let sourceHeight: Float = 1.8
    /// Default LiDAR Airsoft Mirage height (~6 inches).
    static let mirageHeight: Float = 0.16

    static func scale(for height: Float) -> Float {
        let h = height.isFinite && height > 0.04 ? height : Self.mirageHeight
        return h / Self.sourceHeight
    }

    // MARK: - Parkour physics (game.js parkour movement v2)

    /// `PGRAV = 20`
    static let sourceGravity: Float = 20
    /// `PK_JUMP_V = 9.6` — apex ~2.3 m, air time ~0.96 s on the 1.8 m fighter.
    static let sourceJumpVelocity: Float = 9.6
    /// Fight hop height default (`M.jumpH = 0.9`).
    static let sourceJumpHeight: Float = 0.9
    /// Flip travel speed default (`M.flipSpd = 3`).
    static let sourceFlipSpeed: Float = 3
    /// Landing momentum kept (`M.landKeep = 1.0`).
    static let landKeep: Float = 1.0
    /// Walk speed: `2.4 * M.walkSpd` with `walkSpd = 1.2`.
    static let sourceWalkSpeed: Float = 2.88
    /// Ground accel uses `1 - exp(-12 * dt)` while idle.
    static let groundAccel: Float = 12
    /// Parkour wall kick (`pkLaunch` kick): planar 6.6, vertical 8.4.
    static let sourceWallKickSpeed: Float = 6.6
    static let sourceWallKickUp: Float = 8.4
    /// Parkour hand plant: planar 5.4, vertical 10.2.
    static let sourceHandPlantSpeed: Float = 5.4
    static let sourceHandPlantUp: Float = 10.2
    /// Fight wall-run-off planar speed 4.6.
    static let sourceWallRunOffSpeed: Float = 4.6
    /// `pkWallNear` reach 1.35 m on the 1.8 m fighter.
    static let sourceWallReach: Float = 1.35
    /// Fighter radius `PR = 0.36`.
    static let sourceRadius: Float = 0.36
    /// Wall-kick cooldown `.16`.
    static let wallKickCooldown: Float = 0.16
    /// Jump buffer `.25`.
    static let jumpBuffer: Float = 0.25
    /// Flip stays open until touchdown in parkour; fight mode closed after u > 0.82.
    static let flipCloseU: Float = 0.82
    /// Stick magnitude below this is a still flip (`mg < .4`).
    static let flipStillMagnitude: Float = 0.4
    /// Off-axis flip when both axes exceed `.38`.
    static let flipOffAxis: Float = 0.38
    /// Wall-run gravity is a fraction of parkour gravity so the tiny runner can hold a scanned wall.
    static let wallRunGravityScale: Float = 0.20
    /// Wall-run camera tilt (radians).
    static let wallRunCameraTilt: Float = 0.20
    /// Wall-run body lean (radians).
    static let wallRunBodyTilt: Float = 0.42
    /// Max wall-run hold, seconds.
    static let wallRunMaxTime: Float = 1.55
    /// Wall-run attach stand-off as a fraction of character height.
    static let wallRunStandOffScale: Float = 0.18

    static func gravity(for height: Float) -> Float { Self.sourceGravity * Self.scale(for: height) }
    static func jumpVelocity(for height: Float) -> Float { Self.sourceJumpVelocity * Self.scale(for: height) }
    static func flipSpeed(for height: Float) -> Float { Self.sourceFlipSpeed * Self.scale(for: height) }
    static func walkSpeed(for height: Float) -> Float { Self.sourceWalkSpeed * Self.scale(for: height) }
    static func wallKickSpeed(for height: Float) -> Float { Self.sourceWallKickSpeed * Self.scale(for: height) }
    static func wallKickUp(for height: Float) -> Float { Self.sourceWallKickUp * Self.scale(for: height) }
    static func wallReach(for height: Float) -> Float { Self.sourceWallReach * Self.scale(for: height) }
    static func bodyRadius(for height: Float) -> Float { Self.sourceRadius * Self.scale(for: height) }

    /// Fight jump arc duration `2 * sqrt(2 * H / 9.81)` with default hop height.
    static var fightJumpDuration: Float {
        return 2 * sqrt(2 * Self.sourceJumpHeight / 9.81)
    }

    /// Parkour air time `2 * PK_JUMP_V / PGRAV`.
    static var parkourAirTime: Float {
        return 2 * Self.sourceJumpVelocity / Self.sourceGravity
    }

    static func ease(_ t: Float) -> Float {
        let u = GameMath.clamp(t, 0, 1)
        return u * u * (3 - 2 * u)
    }

    /// Flip rotation from Fight Parkour:
    /// `PI * 2 * ease(clamp((u - u0) / max(0.08, (1 - u0) * 0.9), 0, 1))`.
    static func flipRotation(u: Float, u0: Float) -> Float {
        let denom = max(0.08, (1 - u0) * 0.9)
        let p = GameMath.clamp((u - u0) / denom, 0, 1)
        return Float.pi * 2 * Self.ease(p)
    }

    // MARK: - Two-thumb floating analogs (Fight Parkour + Ruined)

    /// Fight Parkour analog radius `FR = 50`.
    static let analogRadius: Float = 50
    /// Fight Parkour move deadzone `d > 9`.
    static let analogDeadzonePixels: Float = 9
    static var analogDeadzone: Float { Self.analogDeadzonePixels / Self.analogRadius }
    /// Tap slop used by Fight Parkour tap-jump (`moved < 14`).
    static let tapMoveSlop: CGFloat = 14
    /// Ruined / current LiDAR double-tap window.
    static let doubleTapWindow: TimeInterval = 0.32
    /// Single tap max hold for a tap (not a drag).
    static let tapMaxHold: TimeInterval = 0.28
    /// Look rates from Fight Parkour `updateLook`: yaw 2.8, pitch 1.6 at `sens = 1`.
    static let lookYawRate: Float = 2.8
    static let lookPitchRate: Float = 1.6
    static let lookPitchMin: Float = -0.42
    static let lookPitchMax: Float = 0.78

    /// Classic Ruined stop-to-fire: settle this long after the move stick rests.
    static let stopFireSettle: Float = 0.15
    static let stopFireMoveThreshold: Float = 0.10

    /// Convert a floating-stick drag into a unit analog. Screen +Y is down, so stick.y is up-positive.
    static func stickVector(from origin: CGPoint, to point: CGPoint) -> SIMD2<Float> {
        let dx = Float(point.x - origin.x)
        let dy = Float(point.y - origin.y)
        var v = SIMD2<Float>(dx / Self.analogRadius, -dy / Self.analogRadius)
        let len = simd_length(v)
        if !len.isFinite { return .zero }
        if len > 1 { v /= len }
        if len < Self.analogDeadzone { return .zero }
        return v
    }

    static func knobPosition(origin: CGPoint, stick: SIMD2<Float>) -> CGPoint {
        CGPoint(
            x: origin.x + CGFloat(stick.x) * 40,
            y: origin.y - CGFloat(stick.y) * 40
        )
    }

    /// Right-stick look mapping for the Mirage 3rd-person camera.
    /// Dragging right looks right, dragging up looks up. `invert` flips both axes.
    ///
    /// Mirage yaw increases toward the character's left (`forward = (-sin yaw, 0, -cos yaw)`),
    /// so a rightward drag must produce a negative yaw delta.
    static func mapLook(_ stick: SIMD2<Float>, invert: Bool) -> SIMD2<Float> {
        var yaw = -stick.x
        var pitch = stick.y
        if invert {
            yaw = -yaw
            pitch = -pitch
        }
        return SIMD2<Float>(yaw, pitch)
    }

    static func isLeftHalf(x: CGFloat, width: CGFloat) -> Bool {
        return x < width * 0.5
    }
}

// MARK: - Double-tap tracker

struct RuinedTapTracker {
    var lastTap: TimeInterval = 0
    var beganAt: TimeInterval = 0
    var moved: Bool = false

    mutating func begin(now: TimeInterval) {
        beganAt = now
        moved = false
    }

    mutating func noteMove(_ distance: CGFloat) {
        if distance > RuinedControlsCartridge.tapMoveSlop {
            moved = true
        }
    }

    /// Returns true when this release completes a double-tap.
    mutating func end(now: TimeInterval) -> Bool {
        let held = now - beganAt
        let isTap = !moved && held <= RuinedControlsCartridge.tapMaxHold
        defer {
            if isTap {
                lastTap = now
            } else {
                lastTap = 0
            }
        }
        guard isTap else { return false }
        let doubled = lastTap > 0 && (now - lastTap) <= RuinedControlsCartridge.doubleTapWindow
        if doubled {
            lastTap = 0
        }
        return doubled
    }
}

// MARK: - Flip kinds

enum RuinedFlipKind: Equatable {
    case none
    case front
    case back
    case sideLeft
    case sideRight
    case offAxisFrontLeft
    case offAxisFrontRight
    case offAxisBackLeft
    case offAxisBackRight

    var isFlipping: Bool { self != .none }
}

// MARK: - Parkour motor

/// Fight / Parkour locomotion for the tiny Mirage. Physics numbers stay locked to the cartridge.
final class RuinedParkourMotor {
    private(set) var position = SIMD3<Float>(repeating: 0)
    private(set) var yaw: Float = 0
    private(set) var pitch: Float = 0
    private(set) var cameraYaw: Float = 0
    private(set) var cameraPitch: Float = 0.16
    private(set) var cameraRoll: Float = 0
    private(set) var grounded = true
    private(set) var isWallRunning = false
    private(set) var flipKind: RuinedFlipKind = .none
    private(set) var flipTime: Float = 0
    private(set) var flipDuration: Float = RuinedControlsCartridge.parkourAirTime
    private(set) var flipAngle: Float = 0
    private(set) var wallSide: Float = 1
    private(set) var landingRecover: Float = 0
    private(set) var walkPhase: Float = 0
    private(set) var moving = false
    private(set) var height: Float = RuinedControlsCartridge.mirageHeight

    var invertRightStick = false
    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?
    var wallProbe: ((SIMD3<Float>, SIMD3<Float>, Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)?)?

    private var verticalVelocity: Float = 0
    private var horizontalVelocity = SIMD3<Float>(repeating: 0)
    private var jumpQueued = false
    private var jumpBufferLeft: Float = 0
    private var airTime: Float = 0
    private var airDuration: Float = RuinedControlsCartridge.parkourAirTime
    private var flipU0: Float = 0
    private var didFlip = false
    private var launchedJump = false
    private var lastMoveAge: Float = 99
    private var wallNormal = SIMD3<Float>(0, 0, 1)
    private var wallTangent = SIMD3<Float>(1, 0, 0)
    private var wallRunTime: Float = 0
    private var wallKickCooldown: Float = 0
    private var lastMove = SIMD2<Float>(repeating: 0)

    var isFlipping: Bool { flipKind.isFlipping }
    var canStopFire: Bool { grounded && !isWallRunning && !flipKind.isFlipping }

    var cameraForwardFlat: SIMD3<Float> {
        return GameMath.safeNormalize(SIMD3<Float>(-sin(cameraYaw), 0, -cos(cameraYaw)), fallback: SIMD3<Float>(0, 0, -1))
    }

    var cameraRightFlat: SIMD3<Float> {
        return GameMath.safeNormalize(SIMD3<Float>(cos(cameraYaw), 0, -sin(cameraYaw)), fallback: SIMD3<Float>(1, 0, 0))
    }

    var aimDirection: SIMD3<Float> {
        return GameMath.yawPitchDirection(yaw: cameraYaw, pitch: cameraPitch)
    }

    func setHeight(_ h: Float) {
        height = GameMath.clamp(h, 0.14, 0.28)
    }

    func spawn(at p: SIMD3<Float>, facing target: SIMD3<Float>) {
        guard GameMath.isFinite(p) else { return }
        position = p
        let dir = SIMD3<Float>(target.x - p.x, 0, target.z - p.z)
        yaw = atan2(-dir.x, -dir.z)
        cameraYaw = yaw
        pitch = 0
        cameraPitch = 0.16
        cameraRoll = 0
        resetMotion()
    }

    func recall() {
        resetMotion()
        cameraRoll = 0
    }

    func queueJump() {
        jumpQueued = true
        jumpBufferLeft = RuinedControlsCartridge.jumpBuffer
    }

    func applyAimAssist(toward worldPoint: SIMD3<Float>, from shoulder: SIMD3<Float>, blend: Float) {
        let delta = worldPoint - shoulder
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
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }

        if simd_length(move) >= RuinedControlsCartridge.flipStillMagnitude {
            lastMove = move
            lastMoveAge = 0
        } else {
            lastMoveAge += dt
        }
        wallKickCooldown = max(0, wallKickCooldown - dt)
        jumpBufferLeft = max(0, jumpBufferLeft - dt)

        let mapped = RuinedControlsCartridge.mapLook(look, invert: invertRightStick)
        cameraYaw += mapped.x * RuinedControlsCartridge.lookYawRate * dt
        cameraPitch = GameMath.clamp(
            cameraPitch + mapped.y * RuinedControlsCartridge.lookPitchRate * dt,
            RuinedControlsCartridge.lookPitchMin,
            RuinedControlsCartridge.lookPitchMax
        )
        yaw = cameraYaw
        pitch = cameraPitch

        let wish = cameraForwardFlat * move.y + cameraRightFlat * move.x
        let wishLen = simd_length(wish)
        moving = false
        var next = position

        if isWallRunning {
            moving = updateWallRun(dt: dt, wish: wish, wishLen: wishLen, next: &next)
        } else {
            if grounded {
                applyGroundMove(dt: dt, wish: wish, wishLen: wishLen, next: &next)
            } else if !didFlip {
                applyAirCarry(dt: dt, next: &next)
            } else {
                next.x += horizontalVelocity.x * dt
                next.z += horizontalVelocity.z * dt
                moving = simd_length(SIMD3<Float>(horizontalVelocity.x, 0, horizontalVelocity.z)) > 0.02
            }

            if !grounded {
                tryStartWallRun(from: next, wish: wish, wishLen: wishLen)
            }
        }

        handleJumpInput(wish: wish, wishLen: wishLen, move: move)

        let g = RuinedControlsCartridge.gravity(for: height)
        if isWallRunning {
            verticalVelocity -= g * RuinedControlsCartridge.wallRunGravityScale * dt
            next.y += verticalVelocity * dt
            cameraRoll += ((-wallSide) * RuinedControlsCartridge.wallRunCameraTilt - cameraRoll) * min(1, dt * 8)
        } else {
            cameraRoll += (0 - cameraRoll) * min(1, dt * 7)
            if !grounded {
                verticalVelocity -= g * dt
                next.y += verticalVelocity * dt
                airTime += dt
            }
        }

        resolveFloor(dt: dt, next: &next)

        if flipKind.isFlipping {
            flipTime += dt
            let u = GameMath.clamp(airTime / max(0.05, airDuration), 0, 1)
            flipAngle = RuinedControlsCartridge.flipRotation(u: u, u0: flipU0)
            if grounded || flipTime >= flipDuration {
                flipKind = .none
                flipTime = 0
                flipAngle = 0
                didFlip = false
            }
        }
        if landingRecover > 0 {
            landingRecover = max(0, landingRecover - dt)
        }

        position = next
        _ = lastMove
    }

    private func resetMotion() {
        verticalVelocity = 0
        horizontalVelocity = .zero
        grounded = true
        jumpQueued = false
        jumpBufferLeft = 0
        launchedJump = false
        lastMoveAge = 99
        isWallRunning = false
        wallRunTime = 0
        wallKickCooldown = 0
        flipKind = .none
        flipTime = 0
        flipAngle = 0
        didFlip = false
        airTime = 0
        landingRecover = 0
        moving = false
        walkPhase = 0
    }

    private func applyGroundMove(dt: Float, wish: SIMD3<Float>, wishLen: Float, next: inout SIMD3<Float>) {
        let speed = RuinedControlsCartridge.walkSpeed(for: height) * min(1, max(wishLen, 0))
        var target = SIMD3<Float>(repeating: 0)
        if wishLen > 0.08 {
            target = (wish / wishLen) * speed
        }
        let k = 1 - exp(-RuinedControlsCartridge.groundAccel * dt)
        horizontalVelocity += (target - horizontalVelocity) * k
        let step = SIMD3<Float>(horizontalVelocity.x, 0, horizontalVelocity.z) * dt
        if simd_length(step) > 1e-5 {
            let candidate = SIMD3<Float>(next.x + step.x, next.y, next.z + step.z)
            if isWalkable(from: next, to: candidate) {
                next = candidate
                moving = wishLen > 0.08
                walkPhase += dt * 11
            } else {
                horizontalVelocity = .zero
            }
        }
    }

    private func applyAirCarry(dt: Float, next: inout SIMD3<Float>) {
        next.x += horizontalVelocity.x * dt
        next.z += horizontalVelocity.z * dt
        moving = simd_length(SIMD3<Float>(horizontalVelocity.x, 0, horizontalVelocity.z)) > 0.02
        if moving { walkPhase += dt * 11 }
    }

    private func handleJumpInput(wish: SIMD3<Float>, wishLen: Float, move: SIMD2<Float>) {
        let wantsJump = jumpQueued || jumpBufferLeft > 0
        guard wantsJump else { return }
        jumpQueued = false

        if isWallRunning {
            jumpBufferLeft = 0
            wallJump(wish: wish, wishLen: wishLen)
            return
        }
        if grounded || !launchedJump {
            jumpBufferLeft = 0
            launchJump()
            return
        }
        if !didFlip {
            jumpBufferLeft = 0
            beginFlip(move: move, wish: wish, wishLen: wishLen)
        }
    }

    private func launchJump() {
        verticalVelocity = RuinedControlsCartridge.jumpVelocity(for: height)
        grounded = false
        launchedJump = true
        didFlip = false
        airTime = 0
        airDuration = RuinedControlsCartridge.parkourAirTime
        flipDuration = airDuration
        flipKind = .none
        flipAngle = 0
    }

    private func beginFlip(move: SIMD2<Float>, wish: SIMD3<Float>, wishLen: Float) {
        let u = GameMath.clamp(airTime / max(0.05, airDuration), 0, 1)
        if u > RuinedControlsCartridge.flipCloseU && grounded { return }
        var stick = move
        var mag = simd_length(stick)
        if mag < RuinedControlsCartridge.flipStillMagnitude, lastMoveAge < 0.28 {
            stick = lastMove
            mag = simd_length(stick)
        }
        if mag < RuinedControlsCartridge.flipStillMagnitude {
            let vel = SIMD3<Float>(horizontalVelocity.x, 0, horizontalVelocity.z)
            let speedNow = simd_length(vel)
            if speedNow > 0.04 {
                let n = vel / speedNow
                stick = SIMD2<Float>(simd_dot(n, cameraRightFlat), simd_dot(n, cameraForwardFlat))
                mag = simd_length(stick)
            }
        }
        let still = mag < RuinedControlsCartridge.flipStillMagnitude
        if still {
            verticalVelocity = max(verticalVelocity, RuinedControlsCartridge.jumpVelocity(for: height) * 0.42)
            horizontalVelocity *= 0.35
            flipKind = .none
            flipAngle = 0
            flipTime = 0
            didFlip = true
            _ = wish
            _ = wishLen
            _ = u
            return
        }
        var fw = stick.y / mag
        var rt = stick.x / mag
        let speed = RuinedControlsCartridge.flipSpeed(for: height)
        let dir = cameraForwardFlat * fw + cameraRightFlat * rt
        let n = GameMath.safeNormalize(dir, fallback: cameraForwardFlat)
        horizontalVelocity = SIMD3<Float>(n.x, 0, n.z) * speed
        flipKind = classifyFlip(fw: fw, rt: rt)
        flipU0 = u
        flipTime = 0
        didFlip = true
        _ = wish
        _ = wishLen
    }

    private func classifyFlip(fw: Float, rt: Float) -> RuinedFlipKind {
        let diagonal = abs(fw) > RuinedControlsCartridge.flipOffAxis && abs(rt) > RuinedControlsCartridge.flipOffAxis
        if diagonal {
            if fw > 0 && rt > 0 { return .offAxisFrontRight }
            if fw > 0 && rt < 0 { return .offAxisFrontLeft }
            if fw < 0 && rt > 0 { return .offAxisBackRight }
            return .offAxisBackLeft
        }
        if abs(fw) >= abs(rt) {
            return fw > 0 ? .front : .back
        }
        return rt > 0 ? .sideRight : .sideLeft
    }

    private func wallJump(wish: SIMD3<Float>, wishLen: Float) {
        isWallRunning = false
        grounded = false
        launchedJump = true
        didFlip = false
        wallKickCooldown = RuinedControlsCartridge.wallKickCooldown
        verticalVelocity = RuinedControlsCartridge.wallKickUp(for: height)
        var dx = wallNormal.x
        var dz = wallNormal.z
        if wishLen > 0.3 {
            let steer = GameMath.safeNormalize(wish, fallback: wallNormal)
            var vx = wallNormal.x * 0.75 + steer.x * 0.95
            var vz = wallNormal.z * 0.75 + steer.z * 0.95
            let len = max(1e-4, sqrt(vx * vx + vz * vz))
            vx /= len
            vz /= len
            let away = vx * wallNormal.x + vz * wallNormal.z
            if away < 0.25 {
                vx += wallNormal.x * (0.25 - away)
                vz += wallNormal.z * (0.25 - away)
                let len2 = max(1e-4, sqrt(vx * vx + vz * vz))
                vx /= len2
                vz /= len2
            }
            dx = vx
            dz = vz
        }
        let sp = RuinedControlsCartridge.wallKickSpeed(for: height)
        horizontalVelocity = SIMD3<Float>(dx * sp, 0, dz * sp)
        yaw = atan2(-dx, -dz)
        cameraYaw = yaw
        beginFlip(move: SIMD2<Float>(wallSide > 0 ? -1 : 1, 0.15), wish: wish, wishLen: wishLen)
        wallRunTime = 0
        airTime = 0
    }

    private func tryStartWallRun(from p: SIMD3<Float>, wish: SIMD3<Float>, wishLen: Float) {
        guard wallKickCooldown <= 0 else { return }
        guard wishLen > 0.22, verticalVelocity < RuinedControlsCartridge.jumpVelocity(for: height) * 0.85 else { return }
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
        verticalVelocity = max(verticalVelocity, RuinedControlsCartridge.jumpVelocity(for: height) * 0.12)
    }

    private func updateWallRun(dt: Float, wish: SIMD3<Float>, wishLen: Float, next: inout SIMD3<Float>) -> Bool {
        wallRunTime += dt
        guard wishLen > 0.16, wallRunTime < RuinedControlsCartridge.wallRunMaxTime, let wall = detectWall(from: next, wish: wish) else {
            isWallRunning = false
            return false
        }
        wallNormal = wall.normal
        var tangent = simd_cross(SIMD3<Float>(0, 1, 0), wallNormal)
        tangent = GameMath.safeNormalize(SIMD3<Float>(tangent.x, 0, tangent.z), fallback: wallTangent)
        if simd_dot(tangent, wallTangent) < 0 { tangent = -tangent }
        if wishLen > 0.16 && simd_dot(tangent, wish) < 0 { tangent = -tangent }
        wallTangent = tangent
        let speed = RuinedControlsCartridge.walkSpeed(for: height) * (1.05 + 0.20 * min(1, wishLen))
        next += wallTangent * speed * dt
        let standOff = max(0.018, height * RuinedControlsCartridge.wallRunStandOffScale)
        let attached = wall.point + wallNormal * standOff
        next.x += (attached.x - next.x) * min(1, dt * 14)
        next.z += (attached.z - next.z) * min(1, dt * 14)
        walkPhase += dt * 14
        return true
    }

    private func detectWall(from p: SIMD3<Float>, wish: SIMD3<Float>) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        guard let probe = wallProbe else { return nil }
        let chest = p + SIMD3<Float>(0, height * 0.58, 0)
        let reach = RuinedControlsCartridge.wallReach(for: height)
        var dirs: [SIMD3<Float>] = [cameraRightFlat, -cameraRightFlat, cameraForwardFlat, -cameraForwardFlat]
        if simd_length(wish) > 0.08 {
            dirs.append(GameMath.safeNormalize(wish))
        }
        var best: (point: SIMD3<Float>, normal: SIMD3<Float>)? = nil
        var bestD = Float.greatestFiniteMagnitude
        for dir in dirs {
            guard let hit = probe(chest, dir, reach) else { continue }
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

    private func resolveFloor(dt: Float, next: inout SIMD3<Float>) {
        if let floor = surfaceBelow?(next + SIMD3<Float>(0, 0.08, 0)) {
            if next.y <= floor.y + 0.004 {
                if !grounded {
                    landingRecover = 0.16
                    horizontalVelocity *= RuinedControlsCartridge.landKeep
                }
                next.y = floor.y + 0.004
                verticalVelocity = 0
                grounded = true
                launchedJump = false
                isWallRunning = false
                didFlip = false
                flipKind = .none
                flipAngle = 0
                airTime = 0
            } else if grounded && abs(floor.y - next.y) < 0.12 {
                next.y += (floor.y + 0.004 - next.y) * min(1, dt * 14)
            } else if next.y > floor.y + 0.02 {
                grounded = false
            }
        } else if !isWallRunning {
            grounded = false
        }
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

    private func lerpAngle(_ a: Float, _ b: Float, _ t: Float) -> Float {
        var d = b - a
        while d > Float.pi { d -= Float.pi * 2 }
        while d < -Float.pi { d += Float.pi * 2 }
        return a + d * t
    }
}
