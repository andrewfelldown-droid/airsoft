import SwiftUI

/// Room-code lobby styled after Ruined: Fight / SESH Night City:
/// Host shows a 5-character code, friends type it, list marks the host, Start is host-only.
struct LocalConnectLobbyView: View {
    @ObservedObject var coop: LocalCoopController
    let accent: Color
    var onClose: () -> Void

    @State private var joinCode = ""
    @FocusState private var codeFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { codeFocused = false }

            VStack(spacing: 14) {
                HStack {
                    Text("LOCAL CO-OP")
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

                Text(coop.statusText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(maxWidth: .infinity, alignment: .leading)

                if coop.phase == .idle {
                    idleChooser
                } else {
                    lobbyBody
                }
            }
            .padding(16)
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

    private var idleChooser: some View {
        VStack(spacing: 12) {
            Text("Same room, no internet. Host gets a 5-character code. Friends tap Join and type it.")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                coop.hostLobby()
            } label: {
                Text("HOST")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(accent, in: Capsule())
            }

            HStack(spacing: 8) {
                TextField("CODE", text: $joinCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($codeFocused)
                    .font(.system(size: 20, weight: .black, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onChange(of: joinCode) { _, value in
                        joinCode = LocalConnect.normalizeCode(value)
                    }
                Button {
                    coop.joinLobby(code: joinCode)
                } label: {
                    Text("JOIN")
                        .font(.system(size: 15, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                .disabled(!LocalConnect.isValidCode(joinCode))
            }
        }
    }

    private var lobbyBody: some View {
        VStack(spacing: 12) {
            Text(coop.roomCode.isEmpty ? "-----" : coop.roomCode)
                .font(.system(size: 36, weight: .black, design: .monospaced))
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity)

            VStack(spacing: 8) {
                ForEach(coop.players) { player in
                    HStack {
                        Circle()
                            .fill(player.synced ? accent : Color.white.opacity(0.28))
                            .frame(width: 8, height: 8)
                        Text(player.name + (player.isLocal ? " (YOU)" : ""))
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(player.isHost ? "HOST" : (player.synced ? "SYNCED" : "READY"))
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .foregroundStyle(player.isHost ? accent : .white.opacity(0.7))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            if coop.isHost {
                HStack(spacing: 8) {
                    modeChip("DUCK HUNT", selected: coop.selectedHunt == .duckHunt) {
                        coop.selectedHunt = .duckHunt
                    }
                    modeChip("GECKOS", selected: coop.selectedHunt == .geckos) {
                        coop.selectedHunt = .geckos
                    }
                }
                Button {
                    coop.hostStartMatch()
                } label: {
                    Text("START")
                        .font(.system(size: 16, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(accent, in: Capsule())
                }
            } else {
                Text("WAITING FOR THE HOST TO START")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }

            Button {
                coop.leaveLobby()
                onClose()
            } label: {
                Text("LEAVE")
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.12), in: Capsule())
            }
        }
    }

    private func modeChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .black, design: .rounded))
                .foregroundStyle(selected ? .black : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(selected ? accent : Color.white.opacity(0.10), in: Capsule())
        }
    }
}

struct LocalConnectSyncOverlay: View {
    let text: String

    var body: some View {
        VStack {
            Text(text)
                .font(.system(size: 16, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.black.opacity(0.62), in: Capsule())
            Spacer()
        }
        .padding(.top, 72)
        .allowsHitTesting(false)
    }
}

struct LocalConnectScoreOverlay: View {
    let rows: [(name: String, hits: Int)]
    let accent: Color
    var onLeave: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("ROUND CLEAR")
                .font(.system(size: 20, weight: .black, design: .rounded))
                .foregroundStyle(accent)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack {
                    Text(row.name)
                    Spacer()
                    Text("\(row.hits)")
                        .font(.system(size: 16, weight: .black, design: .monospaced))
                }
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            }
            Button("LEAVE", action: onLeave)
                .font(.system(size: 13, weight: .black, design: .rounded))
                .foregroundStyle(.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(accent, in: Capsule())
        }
        .padding(18)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 28)
    }
}
