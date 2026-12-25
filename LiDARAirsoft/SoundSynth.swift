import Foundation
import AVFoundation
import UIKit

enum GameSound {
    case pistolPop
    case smgPop
    case riflePop
    case shotgunPop
    case botPop
    case ricochet
    case hit
    case bankShot
    case paintSplat
    case zombiePop
    case playerHit
    case reload
    case eliminated
    case bowTwang
    case arrowThud
    case headshot
    case slingshotSnap
    case quack
    case duckHit
    case mirageToss
    case mirageLand
    case mirageRecall
}

/// Procedurally synthesized warm, ear-friendly paintball sounds (no audio files needed).
final class SoundSynth {
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private var buffers: [GameSound: AVAudioPCMBuffer] = [:]
    private let format: AVAudioFormat
    private let sampleRate: Double = 44100
    private var started = false
    var enabled = true

    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    private let notify = UINotificationFeedbackGenerator()
    var hapticsEnabled = true

    init() {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) ?? AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        buildBuffers()
    }

    func start() {
        guard !started else {
            if !engine.isRunning { try? engine.start() }
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Audio session failure is non-fatal; the game still plays silently.
        }
        for _ in 0..<8 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        engine.mainMixerNode.outputVolume = 0.62
        do {
            try engine.start()
            for p in players { p.play() }
            started = true
        } catch {
            started = false
        }
        lightImpact.prepare()
        mediumImpact.prepare()
        heavyImpact.prepare()
    }

    func play(_ sound: GameSound, volume: Float = 1.0) {
        guard enabled, started, !players.isEmpty, let buf = buffers[sound] else { return }
        let p = players[nextPlayer % players.count]
        nextPlayer += 1
        p.volume = GameMath.clamp(volume, 0, 1)
        p.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        if !p.isPlaying { p.play() }
    }

    // MARK: - Haptics

    func recoil(_ weapon: WeaponKind) {
        guard hapticsEnabled else { return }
        switch weapon {
        case .pistol: mediumImpact.impactOccurred(intensity: 0.55)
        case .smg: lightImpact.impactOccurred(intensity: 0.4)
        case .carbine: mediumImpact.impactOccurred(intensity: 0.5)
        case .shotgun: heavyImpact.impactOccurred(intensity: 0.7)
        case .bow: mediumImpact.impactOccurred(intensity: 0.45)
        }
    }

    func tap() {
        guard hapticsEnabled else { return }
        lightImpact.impactOccurred()
    }

    func hitConfirm() {
        guard hapticsEnabled else { return }
        mediumImpact.impactOccurred(intensity: 0.7)
    }

    func tookHit() {
        guard hapticsEnabled else { return }
        heavyImpact.impactOccurred(intensity: 0.75)
    }

    func roundEnd(won: Bool) {
        guard hapticsEnabled else { return }
        notify.notificationOccurred(won ? .success : .error)
    }

    // MARK: - Synthesis

    private func makeBuffer(_ seconds: Double, _ sample: (Double) -> Float) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(max(1, Int(seconds * sampleRate)))
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let data = buf.floatChannelData else { return nil }
        buf.frameLength = frames
        let ptr = data[0]
        var lp: Double = 0
        let alpha: Double = 0.18
        for i in 0..<Int(frames) {
            let t = Double(i) / sampleRate
            var v = Double(sample(t))
            if !v.isFinite { v = 0 }
            lp += alpha * (v - lp)
            ptr[i] = Float(max(-0.72, min(0.72, lp)))
        }
        return buf
    }

    private func softEnv(_ t: Double, attack: Double, decay: Double) -> Double {
        let a = min(1.0, t / max(0.0008, attack))
        return a * exp(-t * decay)
    }

    private func sine(_ freq: Double, _ t: Double) -> Double {
        return sin(2.0 * Double.pi * freq * t)
    }

    private func triangle(_ freq: Double, _ t: Double) -> Double {
        let phase = (freq * t).truncatingRemainder(dividingBy: 1.0)
        return phase < 0.5 ? (phase * 4.0 - 1.0) : (3.0 - phase * 4.0)
    }

    private func markerThwop(duration: Double, startHz: Double, endHz: Double, gain: Double) -> AVAudioPCMBuffer? {
        return makeBuffer(duration) { t in
            let u = min(1.0, t / max(0.001, duration))
            let freq = startHz + (endHz - startHz) * u
            let body = self.sine(freq, t) * 0.72 + self.triangle(freq * 0.5, t) * 0.18
            let puff = self.sine(90.0, t) * 0.12 * exp(-t * 18.0)
            let env = self.softEnv(t, attack: 0.006, decay: 16.0)
            return Float((body + puff) * env * gain)
        }
    }

    private func marimba(duration: Double, freqs: [Double], gain: Double) -> AVAudioPCMBuffer? {
        return makeBuffer(duration) { t in
            var mix: Double = 0
            for (i, f) in freqs.enumerated() {
                let weight = 1.0 / Double(i + 1)
                mix += (self.sine(f, t) * 0.72 + self.triangle(f, t) * 0.18) * weight
            }
            let env = self.softEnv(t, attack: 0.004, decay: 9.5)
            return Float(mix * env * gain)
        }
    }

    private func buildBuffers() {
        buffers[.pistolPop] = markerThwop(duration: 0.16, startHz: 175, endHz: 62, gain: 0.52)
        buffers[.smgPop] = markerThwop(duration: 0.11, startHz: 168, endHz: 70, gain: 0.40)
        buffers[.riflePop] = markerThwop(duration: 0.15, startHz: 172, endHz: 64, gain: 0.48)
        buffers[.shotgunPop] = markerThwop(duration: 0.22, startHz: 150, endHz: 54, gain: 0.56)
        buffers[.botPop] = markerThwop(duration: 0.14, startHz: 160, endHz: 68, gain: 0.34)

        buffers[.paintSplat] = makeBuffer(0.18) { t in
            let env = self.softEnv(t, attack: 0.008, decay: 14.0)
            let bloop = self.sine(210.0 - 70.0 * min(1.0, t / 0.16), t) * 0.62
            let body = self.sine(128.0, t) * 0.22
            return Float((bloop + body) * env * 0.42)
        }

        buffers[.ricochet] = makeBuffer(0.16) { t in
            let env = self.softEnv(t, attack: 0.005, decay: 18.0)
            let whip = self.sine(420.0 - 90.0 * min(1.0, t / 0.14), t) * 0.55
            let pop = self.sine(260.0, t) * 0.22
            return Float((whip + pop) * env * 0.38)
        }

        buffers[.hit] = marimba(duration: 0.28, freqs: [523.25, 659.25], gain: 0.40)
        buffers[.bankShot] = marimba(duration: 0.34, freqs: [523.25, 659.25, 783.99], gain: 0.46)
        buffers[.zombiePop] = marimba(duration: 0.30, freqs: [392.00, 523.25, 659.25], gain: 0.44)

        buffers[.playerHit] = makeBuffer(0.24) { t in
            let env = self.softEnv(t, attack: 0.01, decay: 10.0)
            return Float((self.sine(146.0, t) * 0.55 + self.sine(98.0, t) * 0.28) * env * 0.46)
        }

        buffers[.reload] = makeBuffer(0.28) { t in
            func click(_ start: Double, _ freq: Double) -> Double {
                let lt = t - start
                if lt < 0 { return 0 }
                return self.sine(freq, lt) * self.softEnv(lt, attack: 0.003, decay: 38.0)
            }
            return Float((click(0.0, 540.0) + click(0.12, 410.0)) * 0.28)
        }

        buffers[.eliminated] = marimba(duration: 0.42, freqs: [392.00, 329.63], gain: 0.38)

        buffers[.bowTwang] = makeBuffer(0.22) { t in
            let env = self.softEnv(t, attack: 0.004, decay: 14.0)
            let twang = self.sine(196.0 - 40.0 * min(1.0, t / 0.2), t) * 0.55
            let wood = self.triangle(98.0, t) * 0.18
            return Float((twang + wood) * env * 0.46)
        }

        buffers[.arrowThud] = makeBuffer(0.16) { t in
            let env = self.softEnv(t, attack: 0.006, decay: 18.0)
            return Float((self.sine(140.0, t) * 0.5 + self.sine(88.0, t) * 0.28) * env * 0.40)
        }

        buffers[.headshot] = marimba(duration: 0.32, freqs: [659.25, 783.99, 987.77], gain: 0.48)

        buffers[.slingshotSnap] = makeBuffer(0.20) { t in
            let env = self.softEnv(t, attack: 0.004, decay: 16.0)
            let twang = self.sine(220.0 - 50.0 * min(1.0, t / 0.18), t) * 0.48
            let zip = self.sine(310.0 - 80.0 * min(1.0, t / 0.16), t) * 0.16
            let wood = self.triangle(110.0, t) * 0.14
            return Float((twang + zip + wood) * env * 0.42)
        }

        buffers[.quack] = makeBuffer(0.22) { t in
            let env = self.softEnv(t, attack: 0.008, decay: 12.0)
            let wobble = 18.0 * sin(2.0 * Double.pi * 9.0 * t)
            let body = self.sine(268.0 + wobble, t) * 0.52
            let nasal = self.triangle(410.0 + wobble * 0.4, t) * 0.16
            return Float((body + nasal) * env * 0.40)
        }

        buffers[.duckHit] = makeBuffer(0.26) { t in
            let env = self.softEnv(t, attack: 0.005, decay: 11.0)
            let pop = self.sine(180.0 - 40.0 * min(1.0, t / 0.2), t) * 0.40
            let quack = self.sine(300.0 - 70.0 * min(1.0, t / 0.22), t) * 0.28
            return Float((pop + quack) * env * 0.44)
        }

        buffers[.mirageToss] = makeBuffer(0.24) { t in
            let env = self.softEnv(t, attack: 0.01, decay: 10.0)
            let rise = self.sine(240.0 + 180.0 * min(1.0, t / 0.2), t) * 0.42
            let shimmer = self.triangle(520.0, t) * 0.12
            return Float((rise + shimmer) * env * 0.40)
        }

        buffers[.mirageLand] = makeBuffer(0.28) { t in
            let env = self.softEnv(t, attack: 0.006, decay: 9.0)
            let thud = self.sine(92.0, t) * 0.40
            let sparkle = self.sine(620.0 - 180.0 * min(1.0, t / 0.22), t) * 0.22
            return Float((thud + sparkle) * env * 0.42)
        }

        buffers[.mirageRecall] = makeBuffer(0.26) { t in
            let env = self.softEnv(t, attack: 0.008, decay: 11.0)
            let fall = self.sine(420.0 - 180.0 * min(1.0, t / 0.22), t) * 0.38
            let body = self.triangle(180.0, t) * 0.12
            return Float((fall + body) * env * 0.40)
        }
    }
}
