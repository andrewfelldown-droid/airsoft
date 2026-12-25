# LiDAR Paintball (iOS 17+)

Real-house LiDAR paintball sim: scan your rooms, shoot neon paintballs that ricochet once off your real walls and furniture, and fight a tactical bot or a swarm of mini-zombies. Includes a live Bot Editor (size 0.15 m to 1.85 m, difficulty, weapon, playstyle, match rules, ricochet bounces, health regen).

## Build on Codemagic
1. Push this folder to a GitHub repo and add it in Codemagic.
2. Start the **LiDARAirsoft unsigned IPA** workflow (`codemagic.yaml`, `mac_mini_m2`, Xcode latest, XcodeGen).
3. Download the artifact `build/LiDARAirsoft-unsigned.ipa` and sideload it with Sideloadly.

`project.yml` intentionally has no `info:` block under the target so XcodeGen does not overwrite `LiDARAirsoft/Info.plist` (which holds the camera and motion usage descriptions).

## How to play
- Walk around slowly for 5-10 seconds so LiDAR maps your walls, floor and furniture.
- Switch **BOT DUEL** or **ZOMBIES** in the top HUD.
- The mesh button cycles Wireframe, Subtle, Mesh Off. Real-wall occlusion stays on in every mode.
- In Bot Duel, the bot sprints to real cover for the first 3 seconds, then peeks and fires.
- In Zombies, tap **Spawn Wave** or wait for the swarm to appear on scanned floors.
- Tap anywhere on the AR view, or use the FIRE button (tap for semi, hold for full-auto). Reload refills the magazine.
- Bank a paintball off a wall into the bot or a zombie for a gold **RICOCHET HIT!**
