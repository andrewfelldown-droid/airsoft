import SwiftUI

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
                    HStack(spacing: 8) {
                        presetButton("Tabletop 6\"", 0.15)
                        presetButton("Mini 2ft", 0.61)
                        presetButton("Human 6ft", 1.83)
                    }
                } header: {
                    Text("Size")
                } footer: {
                    Text("Scales the bot, its hitbox, eye and muzzle height, and its movement speed. In Zombies mode the same slider gently scales mini-zombies between 0.28 m and 0.42 m.")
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

                Section("Swarm Theme") {
                    Picker("Theme", selection: $settings.swarmTheme) {
                        ForEach(SwarmTheme.allCases) { t in Text(t.title).tag(t) }
                    }
                    .pickerStyle(.segmented)
                    Text("Gnomes, zombies, or a mixed swarm. Archetypes crawl, hop, brute-stomp, or flank.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
