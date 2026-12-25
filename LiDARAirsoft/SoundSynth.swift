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
    case playerHit
    case reload
    case eliminated
}

/// Procedurally synthesized low-latency airsoft sounds (no audio files needed).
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
        engine.mainMixerNode.outputVolume = 0.9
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
        case .pistol: mediumImpact.impactOccurred(intensity: 0.8)
        case .smg: lightImpact.impactOccurred(intensity: 0.6)
        case .carbine: mediumImpact.impactOccurred(intensity: 0.7)
        case .shotgun: heavyImpact.impactOccurred(intensity: 1.0)
        }
    }

    func tap() {
        guard hapticsEnabled else { return }
        lightImpact.impactOccurred()
    }

    func hitConfirm() {
        guard hapticsEnabled else { return }
        mediumImpact.impactOccurred(intensity: 1.0)
    }

    func tookHit() {
        guard hapticsEnabled else { return }
        heavyImpact.impactOccurred(intensity: 1.0)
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
        for i in 0..<Int(frames) {
            let t = Double(i) / sampleRate
            var v = sample(t)
            if !v.isFinite { v = 0 }
            ptr[i] = max(-1, min(1, v))
        }
        return buf
    }

    private func buildBuffers() {
        // Airsoft "pop": sharp noise transient + short low thump.
        func pop(duration: Double, tone: Double, noiseAmt: Double, thump: Double, gain: Double) -> AVAudioPCMBuffer? {
            return makeBuffer(duration) { t in
                let env = exp(-t * 90)
                let n = Double.random(in: -1...1) * noiseAmt
                let click = sin(2 * .pi * tone * t) * 0.6
                let low = sin(2 * .pi * thump * t) * exp(-t * 40)
                let attack = min(1, t * 4000)
                return Float((n + click + low * 0.8) * env * attack * gain)
            }
        }
        buffers[.pistolPop] = pop(duration: 0.12, tone: 1800, noiseAmt: 0.9, thump: 160, gain: 0.8)
        buffers[.smgPop] = pop(duration: 0.08, tone: 2200, noiseAmt: 0.9, thump: 190, gain: 0.65)
        buffers[.riflePop] = pop(duration: 0.11, tone: 1500, noiseAmt: 0.95, thump: 130, gain: 0.85)
        buffers[.shotgunPop] = pop(duration: 0.2, tone: 900, noiseAmt: 1.0, thump: 90, gain: 0.95)
        buffers[.botPop] = pop(duration: 0.1, tone: 1300, noiseAmt: 0.8, thump: 150, gain: 0.45)

        // Metallic ricochet ping: descending high sine with slight vibrato.
        buffers[.ricochet] = makeBuffer(0.32) { t in
            let f = 3200 - 1700 * min(1, t / 0.3) + 40 * sin(2 * .pi * 28 * t)
            let env = exp(-t * 12) * min(1, t * 2000)
            return Float((sin(2 * .pi * f * t) * 0.7 + Double.random(in: -1...1) * 0.15 * exp(-t * 80)) * env * 0.55)
        }

        // Hit thwack.
        buffers[.hit] = makeBuffer(0.12) { t in
            let env = exp(-t * 45)
            return Float((Double.random(in: -1...1) * 0.5 + sin(2 * .pi * 220 * t)) * env * 0.8)
        }
        buffers[.playerHit] = makeBuffer(0.22) { t in
            let env = exp(-t * 18)
            return Float((sin(2 * .pi * 110 * t) * 0.8 + Double.random(in: -1...1) * 0.4 * exp(-t * 60)) * env * 0.9)
        }

        // Reload: two mechanical clicks.
        buffers[.reload] = makeBuffer(0.45) { t in
            func click(_ start: Double, _ freq: Double) -> Double {
                let lt = t - start
                if lt < 0 { return 0 }
                return (Double.random(in: -1...1) * 0.6 + sin(2 * .pi * freq * lt) * 0.5) * exp(-lt * 120)
            }
            return Float((click(0.0, 1400) + click(0.28, 900)) * 0.7)
        }

        // Eliminated: short descending two-tone.
        buffers[.eliminated] = makeBuffer(0.5) { t in
            let f = t < 0.22 ? 660.0 : 440.0
            let env = exp(-t * 4)
            return Float(sin(2 * .pi * f * t) * env * 0.45)
        }
    }
}
