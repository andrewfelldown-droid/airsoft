import SwiftUI
import RealityKit
import ARKit
import UIKit
import simd

struct ARViewport: UIViewRepresentable {
    let engine: ARAirsoftEngine
    func makeUIView(context: Context) -> ARView {
        engine.viewportDidAttach()
        return engine.arView
    }
    func updateUIView(_ uiView: ARView, context: Context) {
        engine.viewportDidLayout()
    }
}

struct ContentView: View {
    @StateObject private var engine = ARAirsoftEngine()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showStartMenu = false
    @State private var showModMenu = false
    @State private var screenFireHeld = false

    private let accent = Color(red: 0.35, green: 1.0, blue: 0.6)

    var body: some View {
        GeometryReader { geo in
            let portrait = geo.size.height >= geo.size.width
            let insets = geo.safeAreaInsets
            ZStack {
                ARViewport(engine: engine)
                    .ignoresSafeArea()

                if engine.phase == .playing && !engine.mirageActive && !engine.mirageGrenadeInFlight {
                    PlayCombatOverlay(engine: engine, screenFireHeld: $screenFireHeld)
                        .ignoresSafeArea()
                }

                if engine.phase == .mainMenu || engine.phase == .scanRoom {
                    Color.black.opacity(engine.phase == .mainMenu ? 0.48 : 0.28)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                if engine.playerDamagePulse > 0 && engine.phase == .playing {
                    DamageVignette(trigger: engine.playerDamagePulse)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                switch engine.phase {
                case .mainMenu:
                    MainMenuOverlay(engine: engine, portrait: portrait, accent: accent, onOpenStartMenu: { showStartMenu = true }, onOpenLocalCoop: {
                        engine.coop.openLobbyUI()
                    })
                        .padding(.top, max(8, insets.top))
                        .padding(.bottom, max(8, insets.bottom))
                        .padding(.horizontal, portrait ? 14 : 22)
                case .scanRoom:
                    ScanRoomOverlay(engine: engine, portrait: portrait, accent: accent, onOpenStartMenu: { showStartMenu = true })
                        .padding(.top, max(8, insets.top))
                        .padding(.bottom, max(8, insets.bottom))
                        .padding(.horizontal, portrait ? 14 : 22)
                case .playing:
                    playingHUD(portrait: portrait, insets: insets)
                }

                if !AppReleaseFlags.RELEASE_HIDE_MOD && !showStartMenu && !showModMenu {
                    FloatingModOverlay(accent: accent) {
                        showModMenu = true
                    }
                    .padding(.top, insets.top)
                    .padding(.bottom, insets.bottom)
                }

                if showStartMenu {
                    StartMenuOverlay(
                        engine: engine,
                        accent: accent,
                        onClose: { showStartMenu = false },
                        onOpenModMenu: {
                            showStartMenu = false
                            showModMenu = true
                        },
                        onOpenModes: {
                            showStartMenu = false
                            engine.openMainMenu()
                        }
                    )
                }

                if showModMenu {
                    ModMenuOverlay(settings: engine.settings, accent: accent) {
                        showModMenu = false
                    }
                }

                if engine.coop.showLobby {
                    LocalConnectLobbyView(coop: engine.coop, accent: accent) {
                        engine.coop.closeLobbyUI()
                    }
                }

                if engine.coop.showSyncOverlay {
                    LocalConnectSyncOverlay(text: engine.coop.syncText)
                }

                if engine.coop.showScores {
                    LocalConnectScoreOverlay(rows: engine.coop.scoreRows, accent: accent) {
                        engine.coop.leaveLobby()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { engine.start() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                engine.start()
            case .background:
                engine.pause()
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        .onChange(of: showStartMenu) { _, _ in
            engine.setHUDPaused(showStartMenu || showModMenu)
        }
        .onChange(of: showModMenu) { _, _ in
            engine.setHUDPaused(showStartMenu || showModMenu)
        }
    }

    private func playingHUD(portrait: Bool, insets: EdgeInsets) -> some View {
        ZStack {
            if engine.mirageActive {
                MirageControlsOverlay(engine: engine)
                    .ignoresSafeArea()
            }

            VStack(spacing: portrait ? 6 : 8) {
                compactTopBar
                Spacer()
                    .allowsHitTesting(false)
                compactBottomBar(portrait: portrait)
            }
            .padding(.horizontal, portrait ? 10 : 16)
            .padding(.top, max(6, insets.top > 20 ? 4 : 8))
            .padding(.bottom, max(6, insets.bottom > 0 ? 4 : 8))

            if !engine.mirageActive {
                crosshair
                    .allowsHitTesting(false)

                if engine.bowDrawProgress > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(engine.bowDrawProgress))
                        .stroke(engine.bowDrawProgress >= 1 ? Color.yellow : Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 54, height: 54)
                        .rotationEffect(.degrees(-90))
                        .allowsHitTesting(false)
                }
            } else {
                mirageReticle
                    .allowsHitTesting(false)
            }

            mirageStatusPills(portrait: portrait)
                .allowsHitTesting(false)

            if !engine.callout.isEmpty {
                Text(engine.callout)
                    .font(.system(size: portrait ? 20 : 22, weight: .black, design: .rounded))
                    .foregroundStyle(engine.callout.contains("RICOCHET") || engine.callout.contains("BANK") || engine.callout.contains("HEADSHOT") || engine.callout.contains("STREAK") ? Color.yellow : Color.white)
                    .shadow(color: .black.opacity(0.8), radius: 4)
                    .offset(y: portrait ? -70 : -48)
                    .allowsHitTesting(false)
            }
        }
    }

    private var compactTopBar: some View {
        HStack(spacing: 8) {
            statusCluster
            Spacer(minLength: 8)
            Button {
                showStartMenu = true
            } label: {
                Text("MENU")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(.black.opacity(0.55), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            Button {
                showStartMenu = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.55), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel("Start Menu")
        }
    }

    private var statusCluster: some View {
        HStack(spacing: 8) {
            healthPips
            scoreText
            Text(engine.playMode.hudTitle)
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .foregroundStyle(accent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.black.opacity(0.52), in: Capsule())
    }

    private var scoreText: some View {
        Group {
            if engine.playMode.isHuntMode {
                Text("W\(engine.wave)  \(engine.kills)  ×\(engine.duckStreak)")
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
            HStack(spacing: 8) {
                ammoReload
                bowGauge
                if !engine.mirageActive && engine.playMode == .mirage {
                    mirageButtons
                }
                Spacer(minLength: 0)
            }
            if engine.mirageActive {
                Text(portrait ? "Stop to fire · Crosshair aim · Jump / wall-run · Double-tap left recall" : "Stop to fire   ·   Crosshair aim   ·   Jump / wall-run   ·   Double-tap left recall")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.45), in: Capsule())
                    .allowsHitTesting(false)
            } else if engine.selectedMode.supportsMirageGrenade {
                Text(portrait ? "Hold to draw bow · Double-tap left for Mirage Grenade" : "Hold to draw   ·   Double-tap left: Mirage Grenade")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.45), in: Capsule())
                    .allowsHitTesting(false)
            }
        }
    }

    private var mirageButtons: some View {
        Button { engine.throwMirageGrenade() } label: {
            Text(engine.mirageReady ? "THROW MIRAGE" : "COOLDOWN")
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .foregroundStyle(.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(engine.mirageReady ? accent : Color.gray, in: Capsule())
        }
        .disabled(!engine.mirageReady || engine.mirageGrenadeInFlight)
    }

    private func mirageStatusPills(portrait: Bool) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                if engine.mirageActive {
                    Text(engine.settings.mirageDurationIsUnlimited ? "MIRAGE ∞" : "MIRAGE \(max(0, Int(ceil(Double(engine.mirageDurationRemaining)))))s")
                        .font(.system(size: portrait ? 12 : 13, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.cyan, in: Capsule())
                } else if engine.selectedMode.supportsMirageGrenade {
                    Text(engine.mirageReady ? "MIRAGE READY" : "MIRAGE \(max(0, Int(ceil(Double(engine.mirageCooldownRemaining)))))s")
                        .font(.system(size: portrait ? 11 : 12, weight: .black, design: .rounded))
                        .foregroundStyle(engine.mirageReady ? .black : .white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(engine.mirageReady ? accent : Color.black.opacity(0.55), in: Capsule())
                }
            }
            .padding(.trailing, portrait ? 12 : 18)
            .padding(.bottom, portrait ? 92 : 78)
        }
    }

    private var ammoReload: some View {
        Button { engine.reload() } label: {
            HStack(spacing: 6) {
                Text("\(engine.ammo)")
                    .font(.system(size: 20, weight: .black, design: .monospaced))
                    .foregroundStyle(engine.ammo == 0 ? .red : .white)
                Text("/ \(WeaponKind.bow.magazineSize)")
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
            Text("BOW")
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(engine.bowDrawProgress >= 1 ? Color.yellow : accent)
                        .frame(width: geo.size.width * CGFloat(engine.mirageActive ? 1 : engine.bowDrawProgress))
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

    private var mirageReticle: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.92), lineWidth: 1.6)
                .frame(width: 22, height: 22)
            Circle()
                .fill(Color.white)
                .frame(width: 3, height: 3)
            ForEach(0..<4, id: \.self) { i in
                Rectangle()
                    .fill(Color.white.opacity(0.92))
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

struct MainMenuOverlay: View {
    @ObservedObject var engine: ARAirsoftEngine
    let portrait: Bool
    let accent: Color
    var onOpenStartMenu: () -> Void
    var onOpenLocalCoop: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
        VStack(spacing: portrait ? 14 : 10) {
            HStack {
                Text("LIDAR AIRSOFT")
                    .font(.system(size: portrait ? 28 : 24, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onOpenStartMenu) {
                    Text("MENU")
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: Capsule())
                }
            }
            Text(engine.lidarAvailable ? "Scan a room or long hallway, then pick a mode." : "LiDAR unavailable — plane tracking still works.")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
                .multilineTextAlignment(.center)

            let columns = portrait ? [GridItem(.flexible()), GridItem(.flexible())] : [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(PlayMode.allCases) { mode in
                    Button {
                        engine.chooseMode(mode)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: mode.symbol)
                                .font(.system(size: 20, weight: .bold))
                            Text(mode.title.uppercased())
                                .font(.system(size: 13, weight: .black, design: .rounded))
                            Text(mode.blurb)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(portrait ? 3 : 4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: portrait ? 118 : 132, alignment: .topLeading)
                        .padding(12)
                        .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(engine.selectedMode == mode ? accent : Color.white.opacity(0.16), lineWidth: 1.5)
                        )
                    }
                }
            }

            Button {
                engine.openScanRoom()
            } label: {
                Text("MAP AREA  ·  SCAN ROOM")
                    .font(.system(size: 15, weight: .black, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(accent, in: Capsule())
            }

            Button(action: onOpenLocalCoop) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "person.3.fill")
                        .font(.system(size: 20, weight: .bold))
                    Text("LOCAL CO-OP")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                    Text("Same-room PvE. Host a 5-character code or join friends. Duck Hunt and Geckos.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: portrait ? 92 : 100, alignment: .topLeading)
                .padding(12)
                .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(engine.coop.isActive ? accent : Color.white.opacity(0.16), lineWidth: 1.5)
                )
            }

            HStack {
                Text(engine.savedMapAvailable ? (engine.savedMeshAvailable ? "Saved room scan available" : "Saved map available") : "No saved map")
                Spacer()
                Text("Mesh \(engine.meshAnchorCount)")
                Text(engine.trackingText)
            }
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(0.8))
        }
        }
    }
}

struct ScanRoomOverlay: View {
    @ObservedObject var engine: ARAirsoftEngine
    let portrait: Bool
    let accent: Color
    var onOpenStartMenu: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
        VStack(spacing: 12) {
            HStack {
                Button {
                    onOpenStartMenu()
                } label: {
                    Text("MENU")
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: Capsule())
                }
                Spacer()
                Text("SCAN ROOM")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Text(engine.selectedMode.hudTitle)
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: Capsule())
            }

            Spacer()
                .frame(minHeight: 120)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onEnded { value in
                            let moved = hypot(value.translation.width, value.translation.height)
                            if moved < 14 {
                                _ = engine.placeWindowFromScreen(value.location)
                            }
                        }
                )

            VStack(alignment: .leading, spacing: 8) {
                Text("Walk the full room or hallway so LiDAR can map walls, floor, and cover. Keep scanning until Room Scan Coverage reaches about 85–90% and turns green. You can still Save Map anytime. Tap a scanned wall to place a shoot-through window. Range is tuned for 20–25 m halls.")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                statusLine("LiDAR mesh anchors", "\(engine.meshAnchorCount)")
                statusLine("Floor patches", "\(engine.floorCount)")
                statusLine("Mapping", engine.mappingText)
                statusLine("Tracking", engine.relocalizing ? "Relocalizing" : engine.trackingText)
                statusLine("Saved map", engine.savedMapAvailable ? engine.mapStatusText : "No saved map")
                statusLine("Ready", engine.mapReady ? "Yes — PLAY unlocked" : "Keep scanning")

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Room Scan Coverage")
                        Spacer()
                        Text(engine.scanReadyToSave ? "READY TO SAVE" : "\(engine.scanReadinessPercent)%")
                    }
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .foregroundStyle(engine.scanReadyToSave ? Color.black : Color.white)
                    coverageLine("Raw / Baked tris", "\(engine.scanRawTriangleCount) / \(engine.scanBakedTriangleCount)")
                    coverageLine("Floor coverage", "\(engine.scanFloorPercent)%")
                    coverageLine("Wall coverage", "\(engine.scanWallPercent)%")
                    coverageLine("Room coverage", "\(engine.scanOverallPercent)%")
                    Text(engine.scanCoverageText)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(engine.scanReadyToSave ? Color.black.opacity(0.8) : Color.white.opacity(0.82))
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.14))
                            Capsule()
                                .fill(engine.scanReadyToSave ? Color.black.opacity(0.55) : accent)
                                .frame(width: bar.size.width * CGFloat(engine.scanReadinessPercent) / 100)
                        }
                    }
                    .frame(height: 8)
                }
                .padding(10)
                .background(engine.scanReadyToSave ? accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            HStack(spacing: 10) {
                Button { engine.saveWorldMap() } label: {
                    Text("SAVE MAP")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundStyle(engine.scanReadyToSave ? .black : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(engine.scanReadyToSave ? accent : Color.black.opacity(0.62), in: Capsule())
                        .overlay(Capsule().stroke(engine.scanReadyToSave ? accent : Color.white.opacity(0.2), lineWidth: 1))
                }
                Button { engine.loadWorldMap() } label: {
                    Text("LOAD MAP")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(.black.opacity(0.62), in: Capsule())
                        .overlay(Capsule().stroke(engine.savedMapAvailable ? accent : Color.white.opacity(0.2), lineWidth: 1))
                }
            }

            Button {
                engine.startPlaying()
            } label: {
                Text("PLAY")
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundStyle(engine.mapReady ? .black : .white.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(engine.mapReady ? accent : Color.white.opacity(0.12), in: Capsule())
            }
            .disabled(!engine.mapReady)
        }
        }
    }

    private func statusLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.white.opacity(0.7))
            Spacer()
            Text(value)
                .foregroundStyle(.white)
        }
        .font(.system(size: 12, weight: .bold, design: .rounded))
    }

    private func coverageLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(engine.scanReadyToSave ? Color.black.opacity(0.7) : Color.white.opacity(0.7))
            Spacer()
            Text(value)
                .foregroundStyle(engine.scanReadyToSave ? Color.black : Color.white)
        }
        .font(.system(size: 12, weight: .bold, design: .rounded))
    }
}

struct PlayCombatOverlay: View {
    @ObservedObject var engine: ARAirsoftEngine
    @Binding var screenFireHeld: Bool
    @State private var touchBegan: Date? = nil
    @State private var touchStart: CGPoint = .zero
    @State private var leftTaps = RuinedTapTracker()

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if touchBegan == nil {
                                touchBegan = Date()
                                touchStart = value.startLocation
                                if RuinedControlsCartridge.isLeftHalf(x: value.startLocation.x, width: geo.size.width) {
                                    leftTaps.begin(now: Date().timeIntervalSince1970)
                                }
                            }
                            let held = Date().timeIntervalSince(touchBegan ?? Date())
                            let moved = hypot(value.translation.width, value.translation.height)
                            let leftSide = touchStart.x < geo.size.width * 0.5
                            if leftSide && held < 0.24 && moved < 16 {
                                return
                            }
                            if !screenFireHeld {
                                screenFireHeld = true
                                engine.triggerPressed()
                            }
                        }
                        .onEnded { value in
                            let held = Date().timeIntervalSince(touchBegan ?? Date())
                            let moved = hypot(value.translation.width, value.translation.height)
                            let leftSide = touchStart.x < geo.size.width * 0.5
                            if screenFireHeld {
                                screenFireHeld = false
                                engine.triggerReleased()
                            } else if leftSide && held < RuinedControlsCartridge.tapMaxHold && moved < RuinedControlsCartridge.tapMoveSlop {
                                leftTaps.noteMove(moved)
                                if leftTaps.end(now: Date().timeIntervalSince1970) {
                                    engine.cancelBowDraw()
                                    engine.throwMirageGrenade()
                                }
                            } else if leftSide {
                                leftTaps.lastTap = 0
                            } else if !leftSide && held < 0.22 && moved < 16 {
                                if engine.settings.windowsEnabled && engine.placeWindowFromScreen(value.location) {
                                    engine.cancelBowDraw()
                                } else {
                                    engine.triggerPressed()
                                    engine.triggerReleased()
                                }
                            }
                            touchBegan = nil
                        }
                )
        }
    }
}

struct MirageControlsOverlay: View {
    @ObservedObject var engine: ARAirsoftEngine
    @State private var leftOrigin: CGPoint? = nil
    @State private var rightOrigin: CGPoint? = nil
    @State private var leftTaps = RuinedTapTracker()
    @State private var rightTaps = RuinedTapTracker()

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                stickPad(isLeft: true, size: geo.size)
                stickPad(isLeft: false, size: geo.size)
            }
        }
    }

    private func stickPad(isLeft: Bool, size: CGSize) -> some View {
        let origin = isLeft ? leftOrigin : rightOrigin
        return ZStack {
            Color.white.opacity(0.001)
            if let origin {
                Circle()
                    .stroke(Color.white.opacity(0.28), lineWidth: 2)
                    .frame(width: 92, height: 92)
                    .position(origin)
                Circle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 36, height: 36)
                    .position(RuinedControlsCartridge.knobPosition(origin: origin, stick: isLeft ? engine.moveStick : engine.lookStick))
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if isLeft {
                        if leftOrigin == nil {
                            leftOrigin = value.startLocation
                            leftTaps.begin(now: Date().timeIntervalSince1970)
                        }
                        leftTaps.noteMove(hypot(value.translation.width, value.translation.height))
                        engine.moveStick = RuinedControlsCartridge.stickVector(from: leftOrigin ?? value.startLocation, to: value.location)
                    } else {
                        if rightOrigin == nil {
                            rightOrigin = value.startLocation
                            rightTaps.begin(now: Date().timeIntervalSince1970)
                        }
                        rightTaps.noteMove(hypot(value.translation.width, value.translation.height))
                        engine.lookStick = RuinedControlsCartridge.stickVector(from: rightOrigin ?? value.startLocation, to: value.location)
                    }
                }
                .onEnded { _ in
                    if isLeft {
                        if leftTaps.end(now: Date().timeIntervalSince1970) {
                            engine.recallMirage()
                        }
                        leftOrigin = nil
                        engine.moveStick = .zero
                    } else {
                        if rightTaps.end(now: Date().timeIntervalSince1970) {
                            engine.mirageJump()
                        }
                        rightOrigin = nil
                        engine.lookStick = .zero
                    }
                }
        )
        .frame(width: size.width * 0.5, height: size.height)
    }
}

struct PlaySettingsSheet: View {
    @ObservedObject var engine: ARAirsoftEngine
    @ObservedObject var settings: GameSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false

    private let accent = Color(red: 0.35, green: 1.0, blue: 0.6)

    init(engine: ARAirsoftEngine) {
        self.engine = engine
        self.settings = engine.settings
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Game Mode") {
                    Picker("Mode", selection: Binding(
                        get: { engine.selectedMode },
                        set: { engine.setPlayMode($0) }
                    )) {
                        ForEach(PlayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    if engine.selectedMode.usesBot {
                        Button(engine.botPlaced ? "Move Bot Here" : "Place Bot Here") {
                            _ = engine.placeBotAtReticle()
                            dismiss()
                        }
                    }
                    if engine.selectedMode.supportsMirageGrenade {
                        Button("Throw Mirage Grenade") {
                            engine.throwMirageGrenade()
                            dismiss()
                        }
                    }
                }

                Section("Mirage") {
                    HStack {
                        Text("Mirage Cooldown")
                        Spacer()
                        Text(String(format: "%.0fs", Double(settings.mirageCooldown)))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.mirageCooldown,
                           in: GameSettings.minMirageCooldown...GameSettings.maxMirageCooldown,
                           step: 1)
                        .tint(accent)
                    HStack {
                        Text("Mirage Duration")
                        Spacer()
                        Text(settings.mirageDurationIsUnlimited ? "Unlimited" : String(format: "%.0fs", Double(settings.mirageDuration)))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.mirageDuration,
                           in: GameSettings.minMirageDuration...GameSettings.mirageDurationUnlimited,
                           step: 1)
                        .tint(accent)
                    Toggle("Invert Right Stick", isOn: $settings.invertRightStick)
                }

                Section {
                    HStack {
                        Text("Duck Size")
                        Spacer()
                        Text(String(format: "%.2fx", Double(settings.duckScale)))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.duckScale,
                           in: GameSettings.minDuckScale...GameSettings.maxDuckScale,
                           step: 0.05)
                        .tint(accent)
                    HStack {
                        Text("FOV")
                        Spacer()
                        Text(String(format: "%.0f°", Double(settings.fieldOfView)))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.fieldOfView,
                           in: GameSettings.minFOV...GameSettings.maxFOV,
                           step: 1)
                        .tint(accent)
                    HStack {
                        Text("Range Feel")
                        Spacer()
                        Text(settings.rangeFeelLabel)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: Binding(
                        get: { settings.rangeFeel },
                        set: { settings.rangeFeel = GameSettings.snappedRangeFeel($0) }
                    ), in: GameSettings.minRangeFeel...GameSettings.maxRangeFeel, step: GameSettings.rangeFeelStep)
                        .tint(accent)
                    Button("Copy Settings") {
                        UIPasteboard.general.string = settings.copyModMenuSettings()
                    }
                    Button("Reset Defaults") {
                        settings.resetModMenuDefaults()
                    }
                } header: {
                    Text("Mod Menu")
                } footer: {
                    Text("Open MENU on the HUD for the Start Menu, then MOD MENU at the bottom. Duck Size scales flying ducks and wall geckos live. FOV changes the 3rd-person Mirage camera immediately. Range Feel defaults to 100 m; Real keeps today's room-scale arrow. 100 m–1000 m keeps full arrow speed and scales the room to a long-range shot. Aim stays on the crosshair with no assist.")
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
                        if engine.phase == .playing {
                            engine.startPlaying()
                        }
                        dismiss()
                    }
                    Button("Return to Menu") {
                        engine.openMainMenu()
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
