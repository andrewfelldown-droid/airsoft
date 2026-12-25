import SwiftUI
import RealityKit
import ARKit

struct ARViewport: UIViewRepresentable {
    let engine: ARAirsoftEngine
    func makeUIView(context: Context) -> ARView { engine.arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var engine = ARAirsoftEngine()
    @State private var showSettings = false
    @State private var screenFireHeld = false

    private let accent = Color(red: 0.35, green: 1.0, blue: 0.6)

    var body: some View {
        GeometryReader { geo in
            let portrait = geo.size.height >= geo.size.width
            ZStack {
                ARViewport(engine: engine)
                    .ignoresSafeArea()

                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                if !screenFireHeld {
                                    screenFireHeld = true
                                    engine.triggerPressed()
                                }
                            }
                            .onEnded { _ in
                                screenFireHeld = false
                                engine.triggerReleased()
                            }
                    )

                if engine.playerDamagePulse > 0 {
                    DamageVignette(trigger: engine.playerDamagePulse)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                VStack(spacing: portrait ? 6 : 8) {
                    compactTopBar
                    Spacer()
                        .allowsHitTesting(false)
                    compactBottomBar(portrait: portrait)
                }
                .padding(.horizontal, portrait ? 10 : 16)
                .padding(.vertical, portrait ? 8 : 10)

                crosshair
                    .allowsHitTesting(false)

                if engine.playerWeapon.isBow && engine.bowDrawProgress > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(engine.bowDrawProgress))
                        .stroke(engine.bowDrawProgress >= 1 ? Color.yellow : Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 54, height: 54)
                        .rotationEffect(.degrees(-90))
                        .allowsHitTesting(false)
                }

                if !engine.callout.isEmpty {
                    Text(engine.callout)
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(engine.callout.contains("RICOCHET") || engine.callout.contains("BANK") || engine.callout.contains("HEADSHOT") ? Color.yellow : Color.white)
                        .shadow(color: .black.opacity(0.8), radius: 4)
                        .offset(y: -70)
                        .allowsHitTesting(false)
                }

                if engine.awaitingPortalPlacement {
                    VStack {
                        Spacer()
                        Text("TAP A WALL OR WINDOW TO PLACE PORTAL")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(.bottom, 92)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { engine.start() }
        .onDisappear { engine.pause() }
        .sheet(isPresented: $showSettings, onDismiss: {
            engine.setHUDPaused(false)
        }) {
            PlaySettingsSheet(engine: engine, onPlacePortal: {
                showSettings = false
                engine.beginPortalPlacement()
            })
            .presentationDetents([.medium, .large])
        }
        .onChange(of: showSettings) { _, open in
            engine.setHUDPaused(open)
        }
    }

    private var compactTopBar: some View {
        HStack(spacing: 8) {
            statusCluster
            Spacer(minLength: 8)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.55), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel("Settings")
        }
    }

    private var statusCluster: some View {
        HStack(spacing: 8) {
            healthPips
            scoreText
            Text(engine.playMode.title)
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .foregroundStyle(accent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.black.opacity(0.52), in: Capsule())
    }

    private var scoreText: some View {
        Group {
            if engine.playMode == .zombies {
                Text("W\(engine.wave)  \(engine.kills)K")
            } else {
                Text("\(engine.playerScore)–\(engine.botScore)")
            }
        }
        .font(.system(size: 13, weight: .heavy, design: .monospaced))
        .foregroundStyle(.white)
    }

    private var healthPips: some View {
        let total = engine.settings.rules.hitsToEliminate
        return HStack(spacing: 3) {
            ForEach(0..<max(1, total), id: \.self) { i in
                Circle()
                    .fill(i < total - engine.playerHits ? accent : Color.red.opacity(0.7))
                    .frame(width: 7, height: 7)
            }
        }
    }

    private func compactBottomBar(portrait: Bool) -> some View {
        VStack(spacing: 6) {
            weaponSwitcher(portrait: portrait)
            HStack(spacing: 8) {
                ammoReload
                if engine.playerWeapon.isBow {
                    bowGauge
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func weaponSwitcher(portrait: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(WeaponKind.allCases) { w in
                Button { engine.selectWeapon(w) } label: {
                    Text(portrait ? w.shortTitle : w.title.uppercased())
                        .font(.system(size: portrait ? 10 : 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(engine.playerWeapon == w ? .black : .white)
                        .padding(.horizontal, portrait ? 7 : 9)
                        .padding(.vertical, 6)
                        .background(engine.playerWeapon == w ? accent : Color.white.opacity(0.08), in: Capsule())
                }
            }
        }
        .padding(4)
        .background(.black.opacity(0.55), in: Capsule())
    }

    private var ammoReload: some View {
        Button { engine.reload() } label: {
            HStack(spacing: 6) {
                Text("\(engine.ammo)")
                    .font(.system(size: 20, weight: .black, design: .monospaced))
                    .foregroundStyle(engine.ammo == 0 ? .red : .white)
                Text("/ \(engine.playerWeapon.magazineSize)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(engine.isReloading ? "…" : "RELOAD")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(alignment: .bottom) {
                if engine.isReloading {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(accent)
                            .frame(width: geo.size.width * CGFloat(engine.reloadProgress), height: 3)
                    }
                    .frame(height: 3)
                }
            }
        }
    }

    private var bowGauge: some View {
        HStack(spacing: 6) {
            Text("DRAW")
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(engine.bowDrawProgress >= 1 ? Color.yellow : accent)
                        .frame(width: geo.size.width * CGFloat(engine.bowDrawProgress))
                }
            }
            .frame(width: 72, height: 8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.black.opacity(0.5), in: Capsule())
        .allowsHitTesting(false)
    }

    private var crosshair: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                .frame(width: 22, height: 22)
            Circle()
                .fill(Color.white)
                .frame(width: 3, height: 3)
            ForEach(0..<4, id: \.self) { i in
                Rectangle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 1.5, height: 8)
                    .offset(y: -18)
                    .rotationEffect(.degrees(Double(i) * 90))
            }
            if engine.hitmarker != .none {
                let c: Color = engine.hitmarker == .ricochet ? .yellow : .white
                ForEach(0..<4, id: \.self) { i in
                    Rectangle()
                        .fill(c)
                        .frame(width: 3, height: 12)
                        .offset(y: -13)
                        .rotationEffect(.degrees(45 + Double(i) * 90))
                }
                .shadow(color: c.opacity(0.8), radius: 3)
            }
        }
    }
}

struct PlaySettingsSheet: View {
    @ObservedObject var engine: ARAirsoftEngine
    @ObservedObject var settings: GameSettings
    var onPlacePortal: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false

    private let accent = Color(red: 0.35, green: 1.0, blue: 0.6)

    init(engine: ARAirsoftEngine, onPlacePortal: @escaping () -> Void) {
        self.engine = engine
        self.settings = engine.settings
        self.onPlacePortal = onPlacePortal
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Game Mode") {
                    Picker("Mode", selection: Binding(
                        get: { engine.playMode },
                        set: { engine.setPlayMode($0) }
                    )) {
                        ForEach(PlayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if engine.playMode == .zombies {
                        Picker("Enemy Type", selection: $settings.swarmTheme) {
                            ForEach(SwarmTheme.allCases) { theme in
                                Text(theme.title).tag(theme)
                            }
                        }
                        .pickerStyle(.segmented)

                        Button("Place Portal") {
                            onPlacePortal()
                        }
                        Button(engine.playMode == .zombies ? "Spawn Wave" : "Place Bot") {
                            _ = engine.placeBotAtReticle()
                            dismiss()
                        }
                    } else {
                        Button(engine.botPlaced ? "Move Bot Here" : "Place Bot Here") {
                            _ = engine.placeBotAtReticle()
                            dismiss()
                        }
                    }
                }

                Section("Bot Size") {
                    HStack {
                        Text("Size")
                        Spacer()
                        Text(String(format: "%.2f m", Double(settings.botHeight)))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.botHeight,
                           in: GameSettings.minBotHeight...GameSettings.maxBotHeight)
                        .tint(accent)
                    HStack {
                        Text("Mob Speed")
                        Spacer()
                        Text(String(format: "%.1fx", Double(settings.mobSpeedMultiplier)))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.mobSpeedMultiplier,
                           in: GameSettings.minMobSpeed...GameSettings.maxMobSpeed)
                        .tint(accent)
                    Button("Open Bot Editor") { showEditor = true }
                }

                Section("Match") {
                    Toggle("LiDAR Mesh Visibility", isOn: Binding(
                        get: { engine.meshMode != .off },
                        set: { engine.setMeshVisible($0) }
                    ))
                    Toggle("Ricochet / Bounces", isOn: Binding(
                        get: { settings.maxBounces > 0 },
                        set: { settings.maxBounces = $0 ? max(1, settings.maxBounces) : 0 }
                    ))
                    Toggle("Sound", isOn: $settings.soundOn)
                    Button("Reset / Respawn") {
                        engine.resetMatch()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showEditor) {
                BotEditorSheet(settings: settings)
                    .presentationDetents([.medium, .large])
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct DamageVignette: View {
    let trigger: Int
    @State private var opacity: Double = 0

    var body: some View {
        RadialGradient(colors: [.clear, .red.opacity(0.75)], center: .center, startRadius: 120, endRadius: 520)
            .opacity(opacity)
            .onChange(of: trigger) { _, _ in
                opacity = 1
                withAnimation(.easeOut(duration: 0.45)) { opacity = 0 }
            }
    }
}
