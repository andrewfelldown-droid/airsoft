import Foundation
import UIKit
import RealityKit
import simd

/// Articulated procedural tactical operator + real-room tactical state machine.
final class TacticalBotController {
    let root = Entity()
    private let body = Entity()
    private let hitbox = ModelEntity()
    private let torsoPivot = Entity()
    private let headPivot = Entity()
    private var visor: ModelEntity?
    private var glint: ModelEntity?
    private var leftArm = Entity()
    private var rightArm = Entity()
    private var leftLeg = Entity()
    private var rightLeg = Entity()
    private let weaponMount = Entity()
    private var builtWeapon: WeaponKind? = nil

    // Model is authored at 1.8 m tall; root scale = height / 1.8.
    private let authoredHeight: Float = 1.8

    private(set) var state: BotState = .idle
    private(set) var height: Float = GameSettings.defaultToyHeight
    var scale: Float { height / authoredHeight }
    var combatRole: BotCombatRole = .soldier

    var position: SIMD3<Float> { root.position(relativeTo: nil) }
    var isPlaced = false
    var isEliminated: Bool { state == .eliminated }

    // Tunables (live from editor)
    var difficulty: Difficulty = .tactical
    var playstyle: Playstyle = .balanced
    var weapon: WeaponKind = .carbine

    // Combat
    private(set) var ammo: Int = 30
    private var stateTime: Float = 0
    private var fireCooldown: Float = 0
    private var burstLeft: Int = 0
    private var burstPauseTimer: Float = 0
    private var seenTime: Float = 0
    private var reloadTimer: Float = 0
    private var hitFlashTimer: Float = 0
    private var flinchTimer: Float = 0
    private var respawnTimer: Float = 0
    private var decisionTimer: Float = 0
    private var peekSide: Float = 1
    private var coverPoint: SIMD3<Float>? = nil
    private var peekPoint: SIMD3<Float>? = nil
    private var moveTarget: SIMD3<Float>? = nil
    private var walkPhase: Float = 0
    private var crouchAmount: Float = 0
    private var leanAmount: Float = 0
    private var strafeDir: Float = 0
    private var strafeTimer: Float = 0
    private var peeksFromCover = 0
    private var openingLockRemaining: Float = 0

    // Callbacks supplied by the engine
    var lineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?
    var muzzleLineOfSight: ((SIMD3<Float>, SIMD3<Float>) -> Bool)?
    var surfaceBelow: ((SIMD3<Float>) -> SIMD3<Float>?)?
    var candidatePoints: (() -> [SIMD3<Float>])?
    var fireBB: ((SIMD3<Float>, SIMD3<Float>, WeaponKind) -> Void)?
    var onReloadSound: (() -> Void)?
    var onRespawn: (() -> Void)?

    init() {
        root.name = "tactical-bot"
        root.addChild(body)
        buildBody()
        setWeapon(.carbine)
        root.isEnabled = false
    }

    // MARK: - Model construction

    private func mat(_ color: UIColor, metallic: Bool = false) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color)
        m.roughness = .init(floatLiteral: metallic ? 0.35 : 0.8)
        m.metallic = .init(floatLiteral: metallic ? 1.0 : 0.0)
        return m
    }

    private func box(_ size: SIMD3<Float>, _ color: UIColor, metallic: Bool = false) -> ModelEntity {
        return ModelEntity(mesh: .generateBox(size: size, cornerRadius: min(size.x, min(size.y, size.z)) * 0.18),
                           materials: [mat(color, metallic: metallic)])
    }

    private func buildBody() {
        let uniform = UIColor(red: 0.20, green: 0.23, blue: 0.18, alpha: 1)
        let vest = UIColor(red: 0.12, green: 0.13, blue: 0.12, alpha: 1)
        let gear = UIColor(red: 0.28, green: 0.27, blue: 0.22, alpha: 1)
        let skin = UIColor(red: 0.78, green: 0.62, blue: 0.50, alpha: 1)
        let boot = UIColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1)

        // Legs (pivot at hip, y = 0.92)
        for side in [-1, 1] as [Float] {
            let leg = Entity()
            leg.position = SIMD3<Float>(side * 0.11, 0.92, 0)
            let thigh = box(SIMD3<Float>(0.16, 0.46, 0.18), uniform)
            thigh.position = SIMD3<Float>(0, -0.23, 0)
            let shin = box(SIMD3<Float>(0.14, 0.40, 0.16), uniform)
            shin.position = SIMD3<Float>(0, -0.64, 0)
            let knee = box(SIMD3<Float>(0.15, 0.10, 0.08), gear)
            knee.position = SIMD3<Float>(0, -0.46, -0.08)
            let shoe = box(SIMD3<Float>(0.15, 0.10, 0.27), boot)
            shoe.position = SIMD3<Float>(0, -0.87, -0.04)
            leg.addChild(thigh)
            leg.addChild(shin)
            leg.addChild(knee)
            leg.addChild(shoe)
            body.addChild(leg)
            if side < 0 { leftLeg = leg } else { rightLeg = leg }
        }

        // Pelvis + torso
        torsoPivot.position = SIMD3<Float>(0, 0.92, 0)
        body.addChild(torsoPivot)
        let pelvis = box(SIMD3<Float>(0.34, 0.18, 0.22), uniform)
        pelvis.position = SIMD3<Float>(0, 0.04, 0)
        torsoPivot.addChild(pelvis)
        let torso = box(SIMD3<Float>(0.40, 0.52, 0.24), uniform)
        torso.position = SIMD3<Float>(0, 0.36, 0)
        torsoPivot.addChild(torso)
        // Plate carrier vest with pouches
        let carrier = box(SIMD3<Float>(0.42, 0.40, 0.30), vest)
        carrier.position = SIMD3<Float>(0, 0.38, 0)
        torsoPivot.addChild(carrier)
        for i in -1...1 {
            let pouch = box(SIMD3<Float>(0.10, 0.14, 0.06), gear)
            pouch.position = SIMD3<Float>(Float(i) * 0.12, 0.30, -0.17)
            torsoPivot.addChild(pouch)
        }
        let patch = box(SIMD3<Float>(0.12, 0.05, 0.01), UIColor(red: 0.85, green: 0.25, blue: 0.15, alpha: 1))
        patch.position = SIMD3<Float>(0, 0.50, -0.155)
        torsoPivot.addChild(patch)

        // Head + helmet + visor
        headPivot.position = SIMD3<Float>(0, 0.66, 0)
        torsoPivot.addChild(headPivot)
        let neck = box(SIMD3<Float>(0.10, 0.08, 0.10), skin)
        neck.position = SIMD3<Float>(0, 0.0, 0)
        headPivot.addChild(neck)
        let head = ModelEntity(mesh: .generateSphere(radius: 0.115), materials: [mat(skin)])
        head.position = SIMD3<Float>(0, 0.13, 0)
        headPivot.addChild(head)
        let helmet = ModelEntity(mesh: .generateSphere(radius: 0.135), materials: [mat(gear)])
        helmet.position = SIMD3<Float>(0, 0.16, 0.01)
        helmet.scale = SIMD3<Float>(1.0, 0.9, 1.05)
        headPivot.addChild(helmet)
        let brim = box(SIMD3<Float>(0.26, 0.03, 0.10), gear)
        brim.position = SIMD3<Float>(0, 0.19, -0.12)
        headPivot.addChild(brim)
        let v = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.20, 0.07, 0.03), cornerRadius: 0.012),
                            materials: [UnlitMaterial(color: Palette.visorPatrol)])
        v.position = SIMD3<Float>(0, 0.13, -0.115)
        headPivot.addChild(v)
        visor = v
        let g = ModelEntity(mesh: .generateSphere(radius: 0.028), materials: [UnlitMaterial(color: Palette.visorGlint)])
        g.position = SIMD3<Float>(0.04, 0.14, -0.14)
        g.isEnabled = false
        headPivot.addChild(g)
        glint = g

        // Arms (pivot at shoulder)
        for side in [-1, 1] as [Float] {
            let arm = Entity()
            arm.position = SIMD3<Float>(side * 0.25, 0.56, 0)
            let upper = box(SIMD3<Float>(0.12, 0.30, 0.13), uniform)
            upper.position = SIMD3<Float>(0, -0.15, 0)
            let fore = box(SIMD3<Float>(0.10, 0.28, 0.11), uniform)
            fore.position = SIMD3<Float>(-side * 0.06, -0.30, -0.14)
            fore.orientation = simd_quatf(angle: -1.1, axis: SIMD3<Float>(1, 0, 0))
            let glove = ModelEntity(mesh: .generateSphere(radius: 0.055), materials: [mat(boot)])
            glove.position = SIMD3<Float>(-side * 0.10, -0.30, -0.28)
            arm.addChild(upper)
            arm.addChild(fore)
            arm.addChild(glove)
            // Both arms angled forward to hold the weapon.
            arm.orientation = simd_quatf(angle: -0.9, axis: SIMD3<Float>(1, 0, 0))
            torsoPivot.addChild(arm)
            if side < 0 { leftArm = arm } else { rightArm = arm }
        }

        weaponMount.position = SIMD3<Float>(0.06, 0.30, -0.36)
        torsoPivot.addChild(weaponMount)

        // Invisible-ish hitbox: a thin dark collision proxy is not wanted, so use a clear material.
        var clear = UnlitMaterial(color: UIColor.clear)
        clear.blending = .transparent(opacity: .init(floatLiteral: 0.0))
        hitbox.model = ModelComponent(mesh: .generateBox(size: SIMD3<Float>(0.56, 1.80, 0.40)), materials: [clear])
        hitbox.name = "bot-hitbox"
        hitbox.position = SIMD3<Float>(0, 0.90, 0)
        hitbox.generateCollisionShapes(recursive: false)
        body.addChild(hitbox)
    }

    func setWeapon(_ w: WeaponKind) {
        if builtWeapon == w { return }
        builtWeapon = w
        weapon = w
        for c in weaponMount.children { c.removeFromParent() }
        let metal = UIColor(red: 0.10, green: 0.10, blue: 0.11, alpha: 1)
        let tan = UIColor(red: 0.55, green: 0.47, blue: 0.34, alpha: 1)
        func part(_ size: SIMD3<Float>, _ color: UIColor, _ pos: SIMD3<Float>) {
            let e = box(size, color, metallic: true)
            e.position = pos
            weaponMount.addChild(e)
        }
        switch w {
        case .pistol:
            part(SIMD3<Float>(0.04, 0.06, 0.22), metal, SIMD3<Float>(0, 0.02, -0.06))
            part(SIMD3<Float>(0.035, 0.12, 0.05), metal, SIMD3<Float>(0, -0.06, 0.02))
        case .smg:
            part(SIMD3<Float>(0.05, 0.09, 0.36), metal, SIMD3<Float>(0, 0.02, -0.10))
            part(SIMD3<Float>(0.035, 0.16, 0.05), metal, SIMD3<Float>(0, -0.09, -0.06))
            part(SIMD3<Float>(0.04, 0.05, 0.16), metal, SIMD3<Float>(0, 0.0, 0.14))
        case .carbine:
            part(SIMD3<Float>(0.05, 0.08, 0.62), metal, SIMD3<Float>(0, 0.02, -0.18))
            part(SIMD3<Float>(0.035, 0.18, 0.07), tan, SIMD3<Float>(0, -0.10, -0.10))
            part(SIMD3<Float>(0.045, 0.09, 0.20), tan, SIMD3<Float>(0, 0.0, 0.20))
            part(SIMD3<Float>(0.03, 0.05, 0.10), metal, SIMD3<Float>(0, 0.08, -0.05))
        case .shotgun:
            part(SIMD3<Float>(0.05, 0.07, 0.70), metal, SIMD3<Float>(0, 0.03, -0.22))
            part(SIMD3<Float>(0.045, 0.06, 0.16), tan, SIMD3<Float>(0, -0.02, -0.30))
            part(SIMD3<Float>(0.045, 0.10, 0.22), tan, SIMD3<Float>(0, -0.01, 0.22))
        case .bow:
            part(SIMD3<Float>(0.03, 0.03, 0.55), tan, SIMD3<Float>(0, 0.02, -0.12))
        }
        ammo = w.magazineSize
    }

    /// Muzzle position in world space.
    var muzzlePosition: SIMD3<Float> {
        let local = SIMD3<Float>(0, 0.03, -0.55)
        return weaponMount.convert(position: local, to: nil)
    }

    var eyePosition: SIMD3<Float> {
        return headPivot.convert(position: SIMD3<Float>(0, 0.13, -0.05), to: nil)
    }

    var headWorldCenter: SIMD3<Float> {
        return headPivot.convert(position: SIMD3<Float>(0, 0.14, 0), to: nil)
    }

    var headHitRadius: Float {
        return max(0.11, 0.13 * scale)
    }

    var torsoWorldCenter: SIMD3<Float> {
        return torsoPivot.convert(position: SIMD3<Float>(0, 0.36, 0), to: nil)
    }

    var torsoHitRadius: Float {
        return max(0.16, 0.24 * scale)
    }

    var chestWorldCenter: SIMD3<Float> {
        return torsoPivot.convert(position: SIMD3<Float>(0, 0.38, 0), to: nil)
    }

    func contains(_ entity: Entity) -> Bool {
        var e: Entity? = entity
        while let cur = e {
            if cur === root { return true }
            e = cur.parent
        }
        return false
    }

    // MARK: - Placement & scaling

    func place(at p: SIMD3<Float>, facing target: SIMD3<Float>) {
        guard GameMath.isFinite(p) else { return }
        root.setPosition(p, relativeTo: nil)
        let dir = target - p
        root.setOrientation(GameMath.yawFacing(dir), relativeTo: nil)
        root.isEnabled = true
        isPlaced = true
        if combatRole == .sniper {
            beginSniperHide(playerPosition: target)
        } else {
            beginOpeningCoverSprint(playerPosition: target)
        }
        ammo = weapon.magazineSize
    }

    func beginSniperHide(playerPosition: SIMD3<Float>) {
        openingLockRemaining = 0
        enter(.sniperHide)
        if let c = pickCoverPoint(playerPosition: playerPosition, flank: true) {
            moveTarget = c
            coverPoint = c
            enter(.sniperRelocate)
        } else if let far = pickFarthestLateralCover(playerPosition: playerPosition) {
            moveTarget = far
            coverPoint = far
            enter(.sniperRelocate)
        } else {
            coverPoint = position
            enter(.sniperHide)
        }
    }

    func beginOpeningCoverSprint(playerPosition: SIMD3<Float>) {
        openingLockRemaining = 3.0
        enter(.openingCoverSprint)
        if let c = pickCoverPoint(playerPosition: playerPosition, flank: true) {
            moveTarget = c
            coverPoint = c
        } else if let far = pickFarthestLateralCover(playerPosition: playerPosition) {
            moveTarget = far
            coverPoint = far
        } else {
            moveTarget = pickPatrolPoint(near: position, playerPosition: playerPosition)
        }
    }

    private func pickFarthestLateralCover(playerPosition: SIMD3<Float>) -> SIMD3<Float>? {
        let pts = candidatePoints?() ?? []
        if pts.isEmpty { return nil }
        let here = position
        let playerSide = GameMath.safeNormalize(SIMD3<Float>(here.x - playerPosition.x, 0, here.z - playerPosition.z))
        var best: SIMD3<Float>? = nil
        var bestScore: Float = -Float.greatestFiniteMagnitude
        for p in pts {
            let dHere = GameMath.horizontalDistance(p, here)
            if dHere < 0.3 || dHere > ScanRange.coverSearch { continue }
            let rel = GameMath.safeNormalize(SIMD3<Float>(p.x - playerPosition.x, 0, p.z - playerPosition.z))
            let lateral = simd_length(simd_cross(playerSide, rel))
            let hidden = !(lineOfSight?(p + SIMD3<Float>(0, 1.2 * scale, 0), playerPosition) ?? true)
            var score = lateral * 4.0 + dHere * 0.15
            if hidden { score += 3.0 }
            if score > bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    func remove() {
        root.isEnabled = false
        isPlaced = false
        state = .idle
    }

    func setHeight(_ h: Float) {
        let clamped = GameMath.clamp(h, GameSettings.minBotHeight, GameSettings.maxBotHeight)
        height = clamped
        let s = clamped / authoredHeight
        root.scale = SIMD3<Float>(repeating: s)
        // Hitbox follows automatically because it is a child of the scaled root.
    }

    // MARK: - Damage

    func applyHit() {
        guard isPlaced, state != .eliminated else { return }
        hitFlashTimer = 0.18
        flinchTimer = 0.25
        if state != .hitReact {
            enter(.hitReact)
        }
    }

    func eliminate() {
        guard isPlaced else { return }
        enter(.eliminated)
        respawnTimer = 3.0
    }

    private func enter(_ s: BotState) {
        state = s
        stateTime = 0
        switch s {
        case .peekAndFire:
            if combatRole == .sniper {
                burstLeft = 1
            } else {
                burstLeft = max(1, Int((Float(weapon.botBurst) * difficulty.burstScale).rounded()))
            }
            burstPauseTimer = 0
        case .sniperGlint:
            burstLeft = 1
            burstPauseTimer = 0
        case .reload:
            reloadTimer = weapon.reloadTime
            onReloadSound?()
        default:
            break
        }
    }

    // MARK: - Update

    func update(dt rawDt: Float, playerPosition: SIMD3<Float>) {
        guard isPlaced else { return }
        let dt = GameMath.clamp(rawDt, 0, 0.05)
        if dt <= 0 { return }
        stateTime += dt
        hitFlashTimer = max(0, hitFlashTimer - dt)
        flinchTimer = max(0, flinchTimer - dt)
        fireCooldown = max(0, fireCooldown - dt)
        openingLockRemaining = max(0, openingLockRemaining - dt)

        if state == .eliminated {
            respawnTimer -= dt
            animate(dt: dt, moving: false, playerPosition: playerPosition)
            if respawnTimer <= 0 {
                onRespawn?()
            }
            return
        }

        let eye = eyePosition
        let sees = canSeePlayer(playerPosition)
        if sees { seenTime += dt } else { seenTime = max(0, seenTime - dt * 2) }
        let reacted = seenTime >= difficulty.reactionTime

        decisionTimer -= dt
        let speed = 1.35 * scale * (playstyle == .rusher ? 1.35 : 1.0)
        var moving = false

        if combatRole == .sniper {
            moving = updateSniper(dt: dt, playerPosition: playerPosition, sees: sees, reacted: reacted, speed: speed)
            snapToSurface(dt: dt)
            animate(dt: dt, moving: moving, playerPosition: playerPosition)
            return
        }

        switch state {
        case .openingCoverSprint:
            let sprintSpeed = 1.35 * scale * 1.55
            if let t = moveTarget {
                moving = move(toward: t, speed: sprintSpeed, dt: dt)
                if !moving {
                    coverPoint = position
                    moveTarget = nil
                }
            }
            if openingLockRemaining <= 0 {
                enter(.inCover)
            }

        case .idle, .patrol:
            if reacted {
                chooseCoverOrEngage(playerPosition: playerPosition, sees: sees)
            } else {
                if moveTarget == nil || decisionTimer <= 0 {
                    decisionTimer = 3.0
                    moveTarget = pickPatrolPoint(near: position, playerPosition: playerPosition)
                }
                if let t = moveTarget {
                    moving = move(toward: t, speed: speed * 0.7, dt: dt)
                    if !moving { moveTarget = nil }
                }
                faceToward(playerPosition, dt: dt, rate: 2.0)
            }

        case .moveToCover, .flank, .rush:
            if let t = moveTarget {
                moving = move(toward: t, speed: speed * (state == .rush ? 1.25 : 1.0), dt: dt)
                if !moving {
                    coverPoint = position
                    moveTarget = nil
                    if state == .rush && sees {
                        enter(.peekAndFire)
                    } else {
                        enter(.inCover)
                    }
                }
            } else {
                enter(.inCover)
            }
            if state == .rush { faceToward(playerPosition, dt: dt, rate: 4) }

        case .inCover:
            faceToward(playerPosition, dt: dt, rate: 3)
            if ammo <= 0 {
                enter(.reload)
            } else if stateTime >= playstyle.coverHold * Float.random(in: 0.8...1.2) || (stateTime > 0.4 && playstyle == .rusher) {
                // Decide: peek, relocate, or flank.
                let roll = Float.random(in: 0...1)
                if peeksFromCover >= 2 || roll < playstyle.relocateChance * 0.5 {
                    peeksFromCover = 0
                    startRelocation(playerPosition: playerPosition)
                } else {
                    peeksFromCover += 1
                    peekSide = Bool.random() ? 1 : -1
                    peekPoint = computePeekPoint(playerPosition: playerPosition)
                    enter(.peekAndFire)
                }
            }

        case .peekAndFire:
            // Step out toward the peek point until we have line of sight.
            var hasLOS = sees
            if let pp = peekPoint, !hasLOS {
                moving = move(toward: pp, speed: speed * 0.8, dt: dt)
                hasLOS = canSeePlayer(playerPosition)
            }
            faceToward(playerPosition, dt: dt, rate: 6)
            if hasLOS && seenTime >= difficulty.reactionTime * 0.6 {
                if ammo <= 0 {
                    enter(.reload)
                } else {
                    fireBurst(dt: dt, playerPosition: playerPosition)
                }
            }
            let peekDuration: Float = difficulty == .rookie ? 3.2 : 2.4
            if stateTime > peekDuration || (burstLeft <= 0 && burstPauseTimer <= 0 && stateTime > 0.8) {
                // Back to cover.
                if let cp = coverPoint {
                    moveTarget = cp
                    enter(.moveToCover)
                } else {
                    enter(.inCover)
                }
            }
            if !hasLOS && stateTime > 1.6 {
                startRelocation(playerPosition: playerPosition)
            }

        case .reload:
            reloadTimer -= dt
            faceToward(playerPosition, dt: dt, rate: 2)
            if reloadTimer <= 0 {
                ammo = weapon.magazineSize
                enter(.inCover)
            }

        case .hitReact:
            if stateTime > 0.3 {
                if openingLockRemaining > 0 {
                    enter(.openingCoverSprint)
                } else if sees && playstyle != .coverCamper {
                    enter(.peekAndFire)
                } else {
                    startRelocation(playerPosition: playerPosition)
                }
            }

        case .eliminated:
            break

        case .sniperHide, .sniperGlint, .sniperRelocate:
            enter(.inCover)
        }

        // Combat strafe while engaging in the open.
        if state == .peekAndFire && playstyle != .coverCamper {
            strafeTimer -= dt
            if strafeTimer <= 0 {
                strafeTimer = Float.random(in: 0.6...1.2)
                strafeDir = Float([-1, 0, 1].randomElement() ?? 0)
            }
            if strafeDir != 0 {
                let toPlayer = GameMath.safeNormalize(SIMD3<Float>(playerPosition.x - position.x, 0, playerPosition.z - position.z))
                let side = simd_cross(SIMD3<Float>(0, 1, 0), toPlayer) * strafeDir
                let step = position + side * speed * 0.6 * dt
                if isWalkable(from: position, to: step) {
                    root.setPosition(step, relativeTo: nil)
                    moving = true
                }
            }
        }

        snapToSurface(dt: dt)
        animate(dt: dt, moving: moving, playerPosition: playerPosition)
    }

    // MARK: - Decisions

    private func chooseCoverOrEngage(playerPosition: SIMD3<Float>, sees: Bool) {
        if playstyle == .rusher {
            if let t = pickAdvancePoint(playerPosition: playerPosition) {
                moveTarget = t
                enter(.rush)
            } else {
                enter(.peekAndFire)
            }
            return
        }
        if let c = pickCoverPoint(playerPosition: playerPosition, flank: playstyle == .flanker) {
            moveTarget = c
            enter(playstyle == .flanker ? .flank : .moveToCover)
        } else if sees {
            coverPoint = position
            peekPoint = nil
            enter(.peekAndFire)
        } else {
            moveTarget = pickPatrolPoint(near: position, playerPosition: playerPosition)
            enter(.patrol)
        }
    }

    private func startRelocation(playerPosition: SIMD3<Float>) {
        let flank = playstyle == .flanker || (playstyle == .balanced && Bool.random())
        if playstyle == .rusher, let t = pickAdvancePoint(playerPosition: playerPosition) {
            moveTarget = t
            enter(.rush)
            return
        }
        if let c = pickCoverPoint(playerPosition: playerPosition, flank: flank) {
            moveTarget = c
            enter(flank ? .flank : .moveToCover)
        } else {
            moveTarget = pickPatrolPoint(near: position, playerPosition: playerPosition)
            enter(.patrol)
        }
    }

    private func chestHeight() -> Float { 1.15 * scale }
    private func crouchChestHeight() -> Float { 0.70 * scale }

    /// Cover = a reachable floor point where the standing bot is hidden from the player
    /// OR crouched bot is hidden, but a peek spot beside it can see the player.
    private func pickCoverPoint(playerPosition: SIMD3<Float>, flank: Bool) -> SIMD3<Float>? {
        let pts = candidatePoints?() ?? []
        if pts.isEmpty { return nil }
        var best: SIMD3<Float>? = nil
        var bestScore = -Float.greatestFiniteMagnitude
        let here = position
        let playerSide = GameMath.safeNormalize(SIMD3<Float>(here.x - playerPosition.x, 0, here.z - playerPosition.z))
        for p in pts {
            let dHere = GameMath.horizontalDistance(p, here)
            if dHere < 0.25 * max(scale, 0.3) || dHere > ScanRange.coverSearch { continue }
            let dPlayer = GameMath.horizontalDistance(p, playerPosition)
            if dPlayer < 1.0 { continue }
            let standEye = p + SIMD3<Float>(0, 1.55 * scale, 0)
            let crouchEye = p + SIMD3<Float>(0, crouchChestHeight(), 0)
            let standSeen = lineOfSight?(standEye, playerPosition) ?? true
            let crouchSeen = lineOfSight?(crouchEye, playerPosition) ?? true
            var score: Float = 0
            if !standSeen { score += 3.0 } else if !crouchSeen { score += 2.0 }
            // Prefer moderate travel distance.
            score -= dHere * 0.25
            if flank {
                // Reward lateral displacement relative to the player->bot axis.
                let rel = GameMath.safeNormalize(SIMD3<Float>(p.x - playerPosition.x, 0, p.z - playerPosition.z))
                let lateral = simd_length(simd_cross(playerSide, rel))
                score += lateral * 3.0
            }
            if playstyle == .coverCamper {
                score -= abs(dPlayer - GameMath.horizontalDistance(here, playerPosition)) * 0.2
            }
            score += Float.random(in: 0...0.6)
            if score > bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    private func pickAdvancePoint(playerPosition: SIMD3<Float>) -> SIMD3<Float>? {
        let pts = candidatePoints?() ?? []
        let here = position
        var best: SIMD3<Float>? = nil
        var bestScore = -Float.greatestFiniteMagnitude
        for p in pts {
            let dPlayer = GameMath.horizontalDistance(p, playerPosition)
            let dHere = GameMath.horizontalDistance(p, here)
            if dPlayer < 1.2 || dHere < 0.3 || dHere > ScanRange.coverSearch { continue }
            if dPlayer > GameMath.horizontalDistance(here, playerPosition) { continue }
            var score = -dPlayer - dHere * 0.2 + Float.random(in: 0...0.5)
            let eye = p + SIMD3<Float>(0, 1.55 * scale, 0)
            if lineOfSight?(eye, playerPosition) ?? false { score += 1.0 }
            if score > bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    private func pickPatrolPoint(near p: SIMD3<Float>, playerPosition: SIMD3<Float>) -> SIMD3<Float>? {
        let pts = candidatePoints?() ?? []
        var options: [SIMD3<Float>] = []
        for c in pts {
            let d = GameMath.horizontalDistance(c, p)
            if d > 0.4 && d < min(8.0, ScanRange.coverSearch) && GameMath.horizontalDistance(c, playerPosition) > 0.8 {
                options.append(c)
            }
        }
        if options.isEmpty { return nil }
        return options.randomElement()
    }

    private func computePeekPoint(playerPosition: SIMD3<Float>) -> SIMD3<Float> {
        let base = coverPoint ?? position
        let toPlayer = GameMath.safeNormalize(SIMD3<Float>(playerPosition.x - base.x, 0, playerPosition.z - base.z))
        let side = simd_cross(SIMD3<Float>(0, 1, 0), toPlayer)
        let offset = max(0.45 * scale, 0.12)
        let candidate = base + side * peekSide * offset
        if isWalkable(from: base, to: candidate) { return candidate }
        let other = base - side * peekSide * offset
        if isWalkable(from: base, to: other) {
            peekSide = -peekSide
            return other
        }
        return base + toPlayer * offset * 0.6
    }

    // MARK: - Movement

    /// Moves horizontally toward target; returns true while still moving.
    private func move(toward target: SIMD3<Float>, speed: Float, dt: Float) -> Bool {
        let here = position
        let delta = SIMD3<Float>(target.x - here.x, 0, target.z - here.z)
        let d = simd_length(delta)
        let arrive = max(0.06, 0.08 * scale)
        if !d.isFinite || d < arrive { return false }
        let dir = delta / d
        let stepLen = min(d, speed * dt)
        let next = here + dir * stepLen
        if !isWalkable(from: here, to: next) {
            // Blocked by real furniture/wall: stop and let the state machine re-decide.
            return false
        }
        root.setPosition(SIMD3<Float>(next.x, here.y, next.z), relativeTo: nil)
        // Face movement direction while travelling.
        let current = root.orientation(relativeTo: nil)
        let desired = GameMath.yawFacing(dir)
        root.setOrientation(simd_slerp(current, desired, min(1, dt * 6)), relativeTo: nil)
        walkPhase += dt * (8.0)
        return true
    }

    /// Checks the bot's body doesn't run into real geometry and that there is floor ahead.
    private func isWalkable(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Bool {
        let delta = SIMD3<Float>(b.x - a.x, 0, b.z - a.z)
        let d = simd_length(delta)
        guard d.isFinite, d > 1e-5 else { return true }
        let dir = delta / d
        let los = lineOfSight
        for h in [0.35, 0.9, 1.4] as [Float] {
            let y = h * scale
            let start = a + SIMD3<Float>(0, y, 0)
            let end = b + dir * (0.18 * scale) + SIMD3<Float>(0, y, 0)
            if let l = los, !l(start, end) { return false }
        }
        // Floor continuity: don't walk off tables/counters or into drops > 0.35 of height.
        if let sb = surfaceBelow {
            let probe = b + dir * (0.12 * scale)
            if let s = sb(probe + SIMD3<Float>(0, 0.05, 0)) {
                if abs(s.y - a.y) > max(0.25, 0.35 * scale) + 0.1 { return false }
            }
        }
        return true
    }

    private func snapToSurface(dt: Float) {
        guard let sb = surfaceBelow else { return }
        let p = position
        if let s = sb(p + SIMD3<Float>(0, 0.3 * scale + 0.05, 0)) {
            let dy = s.y - p.y
            if abs(dy) < 0.6 {
                let ny = p.y + dy * min(1, dt * 10)
                root.setPosition(SIMD3<Float>(p.x, ny, p.z), relativeTo: nil)
            }
        }
    }

    private func faceToward(_ target: SIMD3<Float>, dt: Float, rate: Float) {
        let p = position
        let dir = SIMD3<Float>(target.x - p.x, 0, target.z - p.z)
        if simd_length(dir) < 1e-4 { return }
        let current = root.orientation(relativeTo: nil)
        let desired = GameMath.yawFacing(dir)
        root.setOrientation(simd_slerp(current, desired, min(1, dt * rate)), relativeTo: nil)
    }

    // MARK: - Firing

    private func canSeePlayer(_ playerPosition: SIMD3<Float>) -> Bool {
        let muzzle = muzzlePosition
        if let muzzleLOS = muzzleLineOfSight {
            return muzzleLOS(muzzle, playerPosition)
        }
        return lineOfSight?(eyePosition, playerPosition) ?? false
    }

    private func canFireAt(_ playerPosition: SIMD3<Float>) -> Bool {
        let muzzle = muzzlePosition
        let chest = chestWorldCenter
        if let los = lineOfSight, !los(chest, muzzle) { return false }
        return canSeePlayer(playerPosition)
    }

    private func fireBurst(dt: Float, playerPosition: SIMD3<Float>) {
        if openingLockRemaining > 0 { return }
        if !canFireAt(playerPosition) {
            if combatRole == .sniper {
                startSniperRelocation(playerPosition: playerPosition)
            } else {
                startRelocation(playerPosition: playerPosition)
            }
            return
        }
        if burstLeft <= 0 {
            burstPauseTimer -= dt
            if burstPauseTimer <= 0 {
                burstLeft = max(1, Int((Float(weapon.botBurst) * difficulty.burstScale).rounded()))
            } else {
                return
            }
        }
        if fireCooldown > 0 { return }
        fireCooldown = weapon.fireInterval * 1.15
        burstLeft -= 1
        if burstLeft <= 0 { burstPauseTimer = difficulty.burstPause }
        guard ammo > 0 else { return }

        let muzzle = muzzlePosition
        // Lead-free aim at the player's camera/chest area with difficulty-tuned error.
        var target = playerPosition
        target.y -= 0.10
        // Small bots shoot from low; aim stays at player.
        var dir = GameMath.safeNormalize(target - muzzle)
        // Compensate a little for gravity drop over distance.
        let dist = simd_distance(target, muzzle)
        let flight = dist / max(1, weapon.muzzleSpeed)
        dir.y += 0.5 * 5.0 * flight * flight / max(dist, 0.1)
        dir = GameMath.safeNormalize(dir)
        let err = difficulty.aimError + weapon.spread
        let pellets = weapon.pellets
        for _ in 0..<max(1, pellets) {
            let d = GameMath.randomSpread(dir, halfAngle: err)
            fireBB?(muzzle, d, weapon)
        }
        ammo -= 1
    }

    // MARK: - Animation

    private func animate(dt: Float, moving: Bool, playerPosition: SIMD3<Float>) {
        // Crouch in cover, stand when peeking.
        let wantCrouch: Float = (state == .inCover || state == .reload || state == .eliminated || state == .sniperHide || (state == .openingCoverSprint && moveTarget == nil)) ? 1 : 0
        crouchAmount += (wantCrouch - crouchAmount) * min(1, dt * 6)
        let wantLean: Float = state == .peekAndFire ? 0.0 : 0
        leanAmount += (wantLean - leanAmount) * min(1, dt * 6)

        let eliminated = state == .eliminated
        if eliminated {
            body.orientation = simd_slerp(body.orientation, simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)), min(1, dt * 6))
            body.position = SIMD3<Float>(0, 0.25, 0)
        } else {
            body.orientation = simd_slerp(body.orientation, simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), min(1, dt * 8))
            let crouchDrop = -0.38 * crouchAmount
            let flinch = flinchTimer > 0 ? sin(flinchTimer * 25) * 0.04 : 0
            body.position = SIMD3<Float>(0, crouchDrop + flinch, 0)
        }

        let swing: Float = moving ? sin(walkPhase) * 0.55 : 0
        let crouchLeg = crouchAmount * 1.1
        leftLeg.orientation = simd_quatf(angle: swing - crouchLeg * 0.6, axis: SIMD3<Float>(1, 0, 0))
        rightLeg.orientation = simd_quatf(angle: -swing - crouchLeg * 0.6, axis: SIMD3<Float>(1, 0, 0))

        // Weapon aim: arms stay forward; slight recoil kick while firing.
        let kick: Float = (state == .peekAndFire && fireCooldown > weapon.fireInterval * 0.6) ? 0.08 : 0
        let armAngle: Float = -0.9 + kick - crouchAmount * 0.15
        leftArm.orientation = simd_quatf(angle: armAngle, axis: SIMD3<Float>(1, 0, 0))
        rightArm.orientation = simd_quatf(angle: armAngle, axis: SIMD3<Float>(1, 0, 0))

        // Hitbox shrinks when crouched.
        hitbox.scale = SIMD3<Float>(1, 1 - 0.28 * crouchAmount, 1)
        hitbox.position = SIMD3<Float>(0, 0.90 * (1 - 0.28 * crouchAmount), 0)

        updateVisor()
    }

    private func updateVisor() {
        guard let v = visor else { return }
        let color: UIColor
        if hitFlashTimer > 0 {
            color = Palette.visorHit
        } else {
            switch state {
            case .peekAndFire, .rush, .sniperGlint: color = state == .sniperGlint ? Palette.visorGlint : Palette.visorFiring
            case .inCover, .moveToCover, .flank, .reload, .hitReact, .openingCoverSprint, .sniperHide, .sniperRelocate: color = Palette.visorAlert
            case .eliminated: color = UIColor(white: 0.15, alpha: 1)
            default: color = Palette.visorPatrol
            }
        }
        v.model?.materials = [UnlitMaterial(color: color)]
        glint?.isEnabled = state == .sniperGlint
    }

    // MARK: - Sniper

    private func updateSniper(dt: Float, playerPosition: SIMD3<Float>, sees: Bool, reacted: Bool, speed: Float) -> Bool {
        var moving = false
        switch state {
        case .sniperRelocate, .moveToCover, .flank, .openingCoverSprint:
            if let t = moveTarget {
                moving = move(toward: t, speed: speed * 1.15, dt: dt)
                if !moving {
                    coverPoint = position
                    moveTarget = nil
                    enter(.sniperHide)
                }
            } else {
                enter(.sniperHide)
            }

        case .sniperHide, .inCover, .idle, .patrol:
            faceToward(playerPosition, dt: dt, rate: 2.2)
            let hold = max(2.8, playstyle.coverHold + 1.6)
            if ammo <= 0 {
                enter(.reload)
            } else if stateTime >= hold * Float.random(in: 0.85...1.2) {
                peekSide = Bool.random() ? 1 : -1
                peekPoint = computePeekPoint(playerPosition: playerPosition)
                enter(.sniperGlint)
            }

        case .sniperGlint:
            var hasLOS = sees
            if let pp = peekPoint, !hasLOS {
                moving = move(toward: pp, speed: speed * 0.7, dt: dt)
                hasLOS = canSeePlayer(playerPosition)
            }
            faceToward(playerPosition, dt: dt, rate: 7)
            if hasLOS && (reacted || stateTime > 0.35) {
                fireBurst(dt: dt, playerPosition: playerPosition)
                if let cp = coverPoint {
                    moveTarget = cp
                }
                if Float.random(in: 0...1) < 0.55 {
                    startSniperRelocation(playerPosition: playerPosition)
                } else {
                    enter(.sniperHide)
                }
            } else if stateTime > 1.15 {
                startSniperRelocation(playerPosition: playerPosition)
            }

        case .peekAndFire:
            enter(.sniperGlint)

        case .reload:
            reloadTimer -= dt
            faceToward(playerPosition, dt: dt, rate: 2)
            if reloadTimer <= 0 {
                ammo = weapon.magazineSize
                enter(.sniperHide)
            }

        case .hitReact:
            if stateTime > 0.22 {
                startSniperRelocation(playerPosition: playerPosition)
            }

        case .rush:
            startSniperRelocation(playerPosition: playerPosition)

        case .eliminated:
            break
        }
        return moving
    }

    private func startSniperRelocation(playerPosition: SIMD3<Float>) {
        if let c = pickCoverPoint(playerPosition: playerPosition, flank: true) {
            moveTarget = c
            enter(.sniperRelocate)
        } else {
            moveTarget = pickPatrolPoint(near: position, playerPosition: playerPosition)
            enter(.sniperRelocate)
        }
    }

    var respawnCountdown: Int {
        return max(0, Int(ceil(respawnTimer)))
    }
}
