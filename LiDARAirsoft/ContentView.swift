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
    @State private var showEditor = false

    private let accent = Color(red: 0.35, green: 1.0, blue: 0.6)

    var body: some View {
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

            // Damage vignette
            if engine.playerDamagePulse > 0 {
                DamageVignette(trigger: engine.playerDamagePulse)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 8) {
                topBar
                Spacer()
                    .allowsHitTesting(false)
                bottomBar
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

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
        }
        .preferredColorScheme(.dark)
        .onAppear { engine.start() }
        .onDisappear { engine.pause() }
        .sheet(isPresented: $showEditor) {
            BotEditorSheet(settings: engine.settings)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            topBarRow
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    scorePill
                    healthPips
                    Spacer(minLength: 4)
                    statusPill
                }
                HStack(spacing: 8) {
                    modeSwitcher
                    Spacer(minLength: 0)
                    topButton(engine.meshMode.title, icon: "grid") { engine.cycleMeshMode() }
                    if engine.playMode == .zombies {
                        topButton(engine.swarmTheme.title.uppercased(), icon: "person.3.fill") { engine.cycleSwarmTheme() }
                    }
                    topButton("BOT EDITOR", icon: "slider.horizontal.3") { showEditor = true }
                    topButton("Reset", icon: "arrow.counterclockwise") { engine.resetMatch() }
                }
            }
        }
    }

    private var topBarRow: some View {
        HStack(spacing: 8) {
            scorePill

            healthPips

            modeSwitcher

            Spacer(minLength: 4)

            statusPill

            topButton(engine.meshMode.title, icon: "grid") { engine.cycleMeshMode() }
            if engine.playMode == .zombies {
                topButton(engine.swarmTheme.title.uppercased(), icon: "person.3.fill") { engine.cycleSwarmTheme() }
            }
            topButton("BOT EDITOR", icon: "slider.horizontal.3") { showEditor = true }
            topButton("Reset", icon: "arrow.counterclockwise") { engine.resetMatch() }
        }
    }

    private var modeSwitcher: some View {
        HStack(spacing: 0) {
            ForEach(PlayMode.allCases) { mode in
                Button {
                    engine.setPlayMode(mode)
                } label: {
                    Text(mode.title)
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundStyle(engine.playMode == mode ? .black : .white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(engine.playMode == mode ? accent : Color.clear, in: Capsule())
                }
            }
        }
        .padding(3)
        .background(.black.opacity(0.55), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
    }

    private var scorePill: some View {
        HStack(spacing: 6) {
            if engine.playMode == .zombies {
                Text("WAVE")
                    .foregroundStyle(accent)
                Text("\(engine.wave)")
                Text("KILLS")
                    .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.85))
                Text("\(engine.kills)")
            } else {
                Text("YOU")
                    .foregroundStyle(accent)
                Text("\(engine.playerScore)")
                Text("—")
                    .foregroundStyle(.secondary)
                Text("\(engine.botScore)")
                Text("BOT")
                    .foregroundStyle(Color(red: 1, green: 0.35, blue: 0.3))
            }
        }
        .font(.system(size: 14, weight: .heavy, design: .monospaced))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.black.opacity(0.55), in: Capsule())
    }

    private var statusPill: some View {
        Text(engine.statusText)
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.black.opacity(0.5), in: Capsule())
    }

    private var healthPips: some View {
        let total = engine.settings.rules.hitsToEliminate
        return HStack(spacing: 3) {
            ForEach(0..<max(1, total), id: \.self) { i in
                Circle()
                    .fill(i < total - engine.playerHits ? accent : Color.red.opacity(0.7))
                    .frame(width: 8, height: 8)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(.black.opacity(0.45), in: Capsule())
    }

    private func topButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
        }
    }

    // MARK: - Crosshair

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

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                weaponSelector
                HStack(spacing: 8) {
                    ammoView
                    Button { engine.reload() } label: {
                        Text(engine.isReloading ? "RELOADING" : "RELOAD")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(.black.opacity(0.55), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                    }
                }
            }

            Spacer()

            VStack(spacing: 6) {
                if engine.playMode == .zombies {
                    Button { engine.placePortalAtReticle() } label: {
                        Text("PLACE PORTAL")
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                }
                Button { engine.placeBotAtReticle() } label: {
                    VStack(spacing: 2) {
                        Image(systemName: engine.playMode == .zombies ? "burst.fill" : "figure.stand")
                        Text(placeButtonTitle)
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(0.6), lineWidth: 1))
                }
            }

            fireButton
        }
    }

    private var weaponSelector: some View {
        HStack(spacing: 4) {
            ForEach(WeaponKind.allCases) { w in
                Button { engine.selectWeapon(w) } label: {
                    Text(w.title.uppercased())
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(engine.playerWeapon == w ? .black : .white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(engine.playerWeapon == w ? accent : Color.white.opacity(0.08), in: Capsule())
                }
            }
        }
        .padding(4)
        .background(.black.opacity(0.55), in: Capsule())
    }

    private var ammoView: some View {
        HStack(spacing: 4) {
            Text("\(engine.ammo)")
                .font(.system(size: 22, weight: .black, design: .monospaced))
                .foregroundStyle(engine.ammo == 0 ? .red : .white)
            Text("/ \(engine.playerWeapon.magazineSize)")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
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

    private var fireButton: some View {
        ZStack {
            Circle()
                .fill(Color.red.opacity(0.75))
                .frame(width: 84, height: 84)
            Circle()
                .stroke(Color.white.opacity(0.6), lineWidth: 2)
                .frame(width: 84, height: 84)
            Text("FIRE")
                .font(.system(size: 18, weight: .black, design: .rounded))
                .foregroundStyle(.white)
        }
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !fireHeld {
                        fireHeld = true
                        engine.triggerPressed()
                    }
                }
                .onEnded { _ in
                    fireHeld = false
                    engine.triggerReleased()
                }
        )
    }

    @State private var fireHeld = false
    @State private var screenFireHeld = false

    private var placeButtonTitle: String {
        if engine.playMode == .zombies { return "SPAWN WAVE" }
        return engine.botPlaced ? "MOVE BOT HERE" : "PLACE BOT HERE"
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
