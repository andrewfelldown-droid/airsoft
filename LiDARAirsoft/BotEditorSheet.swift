import SwiftUI
import UIKit

struct BotEditorSheet: View {
    @ObservedObject var settings: GameSettings
    @Environment(\.dismiss) private var dismiss

    private let accent = Color(red: 0.35, green: 1.0, blue: 0.6)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Bot Size")
                        Spacer()
                        Text(sizeLabel)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.botHeight,
                           in: GameSettings.minBotHeight...GameSettings.maxBotHeight)
                        .tint(accent)
                    HStack(spacing: 8) {
                        presetButton("Toy 6\"", GameSettings.defaultToyHeight)
                        presetButton("Mini 2ft", 0.61)
                        presetButton("Human 6ft", 1.83)
                    }
                } header: {
                    Text("Size")
                } footer: {
                    Text("Default is a small toy soldier around 6 inches. The slider still scales the bot, hitbox, eye and muzzle height, and movement speed.")
                }

                Section("Difficulty") {
                    Picker("Difficulty", selection: $settings.difficulty) {
                        ForEach(Difficulty.allCases) { d in Text(d.title).tag(d) }
                    }
                    .pickerStyle(.segmented)
                    Text(difficultyDetail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Bot Weapon") {
                    Picker("Weapon", selection: $settings.botWeapon) {
                        ForEach(WeaponKind.botCases) { w in Text(w.botTitle).tag(w) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Playstyle") {
                    Picker("Playstyle", selection: $settings.playstyle) {
                        ForEach(Playstyle.allCases) { p in Text(p.title).tag(p) }
                    }
                    .pickerStyle(.menu)
                    Text(playstyleDetail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Match Rules") {
                    Picker("Rules", selection: $settings.rules) {
                        ForEach(MatchRules.allCases) { r in Text(r.title).tag(r) }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Text("Ricochet Bounces")
                        Spacer()
                        Text("\(settings.maxBounces)")
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    Slider(value: Binding(
                        get: { Double(settings.maxBounces) },
                        set: { settings.maxBounces = Int($0.rounded()) }
                    ), in: 0...4, step: 1)
                    .tint(accent)
                    Toggle("Player Health Regen", isOn: $settings.healthRegen)
                }

                Section {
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
                } header: {
                    Text("Mirage")
                } footer: {
                    Text("Cooldown starts after recall or expire. Duration 61 is Unlimited. While small, stop moving to fire along the center crosshair. Double-tap left throws a Mirage Grenade in Soldier, Sniper, Duck Hunt, and Mirage Test. Right stick look is standard: drag right to look right, drag up to look up.")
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
                    Text("Duck Size scales current ducks and geckos. FOV updates the Mirage 3rd-person camera live. AR passthrough keeps the real camera FOV; in Duck Hunt the same slider changes distant target size and flight distance. Range Feel defaults to 100 m. Real is the minimum. Raise it to 100 m–1000 m to stretch arrow time-of-flight, arc, and drop as if the shot were that far, mapped back into the room. Crosshair aim stays true.")
                }

                Section("Feedback") {
                    Toggle("Sound", isOn: $settings.soundOn)
                    Toggle("Haptics", isOn: $settings.hapticsOn)
                }
            }
            .navigationTitle("Bot Editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var sizeLabel: String {
        let inches = settings.botHeight * 39.3701
        if inches < 24 {
            return String(format: "%.2f m · %.0f in", Double(settings.botHeight), Double(inches))
        }
        let feet = Int(inches / 12)
        let rem = Int((inches - Float(feet) * 12).rounded())
        return String(format: "%.2f m · %d'%d\"", Double(settings.botHeight), feet, rem)
    }

    private func presetButton(_ title: String, _ value: Float) -> some View {
        Button {
            settings.botHeight = value
        } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .tint(abs(settings.botHeight - value) < 0.02 ? accent : .gray)
    }

    private var difficultyDetail: String {
        switch settings.difficulty {
        case .rookie: return "Slow reactions, wide spread, short bursts."
        case .tactical: return "Balanced reactions, accuracy and bursts."
        case .veteran: return "Quick reactions, tight aim, longer bursts."
        case .milsimPro: return "Fast reactions, precise aim, aggressive bursts."
        }
    }

    private var playstyleDetail: String {
        switch settings.playstyle {
        case .coverCamper: return "Holds real cover for long beats and peeks carefully."
        case .balanced: return "Mixes cover, peeks and occasional flanks."
        case .flanker: return "Moves sideways around your furniture to hit you from the side."
        case .rusher: return "Pushes toward you using cover gaps, fast and aggressive."
        }
    }
}
