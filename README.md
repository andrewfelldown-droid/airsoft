# LiDAR Paintball (iOS 17+)

Real-house LiDAR paintball sim: scan your rooms, shoot neon paintballs or a paint-tipped bow, and fight a tactical bot or a swarm of window-crawling gnomes and zombies. Includes a live Bot Editor (size 0.15 m to 1.85 m, difficulty, weapon, playstyle, match rules, ricochet bounces, swarm theme, health regen).

## Build on Codemagic
1. Push this folder to a GitHub repo and add it in Codemagic.
2. Start the **LiDARAirsoft unsigned IPA** workflow (`codemagic.yaml`, `mac_mini_m2`, Xcode latest, XcodeGen).
3. Download the artifact `build/LiDARAirsoft-unsigned.ipa` and sideload it with Sideloadly.

`project.yml` intentionally has no `info:` block under the target so XcodeGen does not overwrite `LiDARAirsoft/Info.plist` (which holds the camera and motion usage descriptions).

## How to play
- Walk around slowly for 5-10 seconds so LiDAR maps your walls, floor, windows and furniture.
- Switch **BOT DUEL** or **ZOMBIES** in the top HUD. In swarm mode, cycle Gnomes / Mixed / Zombies.
- The mesh button cycles Wireframe, Subtle, Mesh Off. Real-wall occlusion stays on in every mode.
- In Bot Duel, the bot sprints to real cover for the first 3 seconds, then peeks and fires only with a clear muzzle line of sight. Headshots show a gold **HEADSHOT!**
- In Zombies, tap **Spawn Wave**, or **Place Portal** on a wall/window so enemies crawl out of the breach.
- Select **BOW**, hold to draw (arc around the crosshair), release to fire. A quick tap lobs a high arc; a full draw is faster and hits harder.
- Tap anywhere on the AR view, or use the FIRE button. Reload refills the magazine or quiver.
- Bank a paintball off a wall into the bot or a zombie for a gold **RICOCHET HIT!**
