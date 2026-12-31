import SwiftUI
import UIKit

struct StartMenuOverlay: View {
    @ObservedObject var engine: ARAirsoftEngine
    @ObservedObject var settings: GameSettings
    let accent: Color
    var onClose: () -> Void
    var onOpenModMenu: () -> Void
    var onOpenModes: () -> Void

    init(engine: ARAirsoftEngine, accent: Color, onClose: @escaping () -> Void, onOpenModMenu: @escaping () -> Void, onOpenModes: @escaping () -> Void) {
        self.engine = engine
        self.settings = engine.settings
        self.accent = accent
        self.onClose = onClose
        self.onOpenModMenu = onOpenModMenu
        self.onOpenModes = onOpenModes
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 0) {
                HStack {
                    Text("START MENU")
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("CLOSE") { onClose() }
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.12), in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 10)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Player settings stay here between matches.")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))

                        Toggle("Sound", isOn: $settings.soundOn)
                        Toggle("Haptics", isOn: $settings.hapticsOn)
                        Toggle("Invert Right Stick", isOn: $settings.invertRightStick)
                        Toggle("LiDAR Mesh Visibility", isOn: Binding(
                            get: { engine.meshMode != .off },
                            set: { engine.setMeshVisible($0) }
                        ))
                        Toggle("Player Health Regen", isOn: $settings.healthRegen)

                        Button {
                            onOpenModes()
                        } label: {
                            Text("MODE SELECT")
                                .font(.system(size: 14, weight: .black, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(.white.opacity(0.12), in: Capsule())
                        }

                        if engine.phase == .playing {
                            Button {
                                engine.resetMatch()
                                engine.startPlaying()
                                onClose()
                            } label: {
                                Text("RESET / RESPAWN")
                                    .font(.system(size: 14, weight: .black, design: .rounded))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(.white.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .tint(accent)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }

                Button {
                    onOpenModMenu()
                } label: {
                    Text("MOD MENU")
                        .font(.system(size: 16, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(accent, in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .padding(.top, 8)
            }
            .frame(maxWidth: 520)
            .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 28)
        }
    }
}

struct ModMenuOverlay: View {
    @ObservedObject var settings: GameSettings
    let accent: Color
    var onClose: () -> Void

    @State private var duckHuntOpen = true
    @State private var cameraOpen = true
    @State private var bowOpen = true
    @State private var windowsOpen = true
    @State private var mirageOpen = false
    @State private var botOpen = false
    @State private var copied = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 0) {
                HStack {
                    Text("MOD MENU")
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("CLOSE") { onClose() }
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.12), in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 10)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        collapsibleTab("Duck Hunt", isOpen: $duckHuntOpen) {
                            labeledSlider("Duck Size", valueText: String(format: "%.2fx", Double(settings.duckScale))) {
                                Slider(value: $settings.duckScale,
                                       in: GameSettings.minDuckScale...GameSettings.maxDuckScale,
                                       step: 0.05)
                            }
                            Text("Scales live ducks and geckos, including ones already in the room.")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.7))
                        }

                        collapsibleTab("Camera", isOpen: $cameraOpen) {
                            labeledSlider("FOV", valueText: String(format: "%.0f°", Double(settings.fieldOfView))) {
                                Slider(value: $settings.fieldOfView,
                                       in: GameSettings.minFOV...GameSettings.maxFOV,
                                       step: 1)
                            }
                            Text("Updates the 3rd-person Mirage camera immediately. AR passthrough keeps the real camera FOV.")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.7))
                        }

                        collapsibleTab("Bow", isOpen: $bowOpen) {
                            labeledSlider("Range Feel", valueText: settings.rangeFeelLabel) {
                                Slider(value: Binding(
                                    get: { settings.rangeFeel },
                                    set: { settings.rangeFeel = GameSettings.snappedRangeFeel($0) }
                                ), in: GameSettings.minRangeFeel...GameSettings.maxRangeFeel, step: GameSettings.rangeFeelStep)
                            }
                            Text("Stops: Real → 100 m default → 1000 m. Real keeps today's room-scale arrow. Above Real the arrow stays fast; the room is scaled to read as a long-range shot. Aim stays on the crosshair.")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.7))
                        }

                        collapsibleTab("Windows", isOpen: $windowsOpen) {
                            Toggle("Windows", isOn: $settings.windowsEnabled)
                            labeledSlider("Window Count", valueText: "\(settings.windowCount)") {
                                Slider(value: Binding(
                                    get: { Double(settings.windowCount) },
                                    set: { settings.windowCount = Int($0.rounded()) }
                                ), in: Double(GameSettings.minWindowCount)...Double(GameSettings.maxWindowCount), step: 1)
                            }
                            Text("Spawns glowing framed openings on scanned walls. Shots pass through the opening so you can hit ducks, geckos, or enemies on the other side. Walls still block everywhere else. Tap a wall to place another window.")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.7))
                        }

                        collapsibleTab("Mirage", isOpen: $mirageOpen) {
                            labeledSlider("Cooldown", valueText: String(format: "%.0fs", Double(settings.mirageCooldown))) {
                                Slider(value: $settings.mirageCooldown,
                                       in: GameSettings.minMirageCooldown...GameSettings.maxMirageCooldown,
                                       step: 1)
                            }
                            labeledSlider("Duration", valueText: settings.mirageDurationIsUnlimited ? "Unlimited" : String(format: "%.0fs", Double(settings.mirageDuration))) {
                                Slider(value: $settings.mirageDuration,
                                       in: GameSettings.minMirageDuration...GameSettings.mirageDurationUnlimited,
                                       step: 1)
                            }
                            Toggle("Invert Right Stick", isOn: $settings.invertRightStick)
                        }

                        collapsibleTab("Bot", isOpen: $botOpen) {
                            labeledSlider("Size", valueText: String(format: "%.2f m", Double(settings.botHeight))) {
                                Slider(value: $settings.botHeight,
                                       in: GameSettings.minBotHeight...GameSettings.maxBotHeight)
                            }
                            Picker("Difficulty", selection: $settings.difficulty) {
                                ForEach(Difficulty.allCases) { d in Text(d.title).tag(d) }
                            }
                            .pickerStyle(.menu)
                            Picker("Weapon", selection: $settings.botWeapon) {
                                ForEach(WeaponKind.botCases) { w in Text(w.botTitle).tag(w) }
                            }
                            .pickerStyle(.menu)
                            Picker("Playstyle", selection: $settings.playstyle) {
                                ForEach(Playstyle.allCases) { p in Text(p.title).tag(p) }
                            }
                            .pickerStyle(.menu)
                            Picker("Rules", selection: $settings.rules) {
                                ForEach(MatchRules.allCases) { r in Text(r.title).tag(r) }
                            }
                            .pickerStyle(.segmented)
                            labeledSlider("Ricochet", valueText: "\(settings.maxBounces)") {
                                Slider(value: Binding(
                                    get: { Double(settings.maxBounces) },
                                    set: { settings.maxBounces = Int($0.rounded()) }
                                ), in: 0...4, step: 1)
                            }
                        }

                        Button {
                            UIPasteboard.general.string = settings.copyAllSettings()
                            copied = true
                        } label: {
                            Text(copied ? "COPIED" : "COPY SETTINGS")
                                .font(.system(size: 15, weight: .black, design: .rounded))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(accent, in: Capsule())
                        }

                        Button {
                            settings.resetModMenuDefaults()
                            copied = false
                        } label: {
                            Text("RESET DEFAULTS")
                                .font(.system(size: 15, weight: .black, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                    }
                    .tint(accent)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 18)
                }
            }
            .frame(maxWidth: 520)
            .background(.black.opacity(0.90), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 28)
        }
    }

    private func collapsibleTab<Content: View>(_ title: String, isOpen: Binding<Bool>, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isOpen.wrappedValue.toggle()
            } label: {
                HStack {
                    Text(title.uppercased())
                        .font(.system(size: 13, weight: .black, design: .rounded))
                    Spacer()
                    Image(systemName: isOpen.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if isOpen.wrappedValue {
                VStack(alignment: .leading, spacing: 10) {
                    content()
                }
                .padding(.horizontal, 6)
            }
        }
    }

    private func labeledSlider<Content: View>(_ title: String, valueText: String, @ViewBuilder slider: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                Text(valueText)
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundStyle(accent)
            }
            slider()
        }
    }
}

struct FloatingModOverlay: View {
    let accent: Color
    var onOpen: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button(action: onOpen) {
                    Text("MOD")
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(accent, in: Capsule())
                        .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                }
                .padding(.trailing, 14)
                .padding(.bottom, 18)
            }
        }
        .allowsHitTesting(true)
    }
}
