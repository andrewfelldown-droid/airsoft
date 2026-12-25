# LiDAR Paintball (iOS 17+)

Real-house LiDAR paintball sim: scan your rooms, shoot neon paintballs or a paint-tipped bow, and fight a tactical bot or a swarm of window-crawling gnomes and zombies. Includes a live Bot Editor (size 0.15 m to 1.85 m, difficulty, weapon, playstyle, match rules, ricochet bounces, swarm theme, health regen).

## Build on Codemagic
1. Push this folder to a GitHub repo and add it in Codemagic.
2. Start the **LiDARAirsoft unsigned IPA** workflow (`codemagic.yaml`, `mac_mini_m2`, Xcode latest, XcodeGen).
3. Download the artifact `build/LiDARAirsoft-unsigned.ipa` and sideload it with Sideloadly.

`project.yml` intentionally has no `info:` block under the target so XcodeGen does not overwrite `LiDARAirsoft/Info.plist` (which holds the camera and motion usage descriptions).

## How to play
- Walk around slowly for 5-10 seconds so LiDAR maps your walls, floor, windows and furniture.
- Open the top-right **Settings** gear for mode, enemy type, portal placement, bot size, mesh, ricochet, sound, and reset.
- The live HUD stays minimal in portrait and landscape: HP, score or wave, weapon switcher, ammo/reload, and the crosshair.
- Real-wall occlusion stays on in every mesh mode.
- In Bot Duel, the bot sprints to real cover for the first 3 seconds, then peeks and fires only with a clear muzzle line of sight. Headshots show a gold **HEADSHOT!**
- In Zombies, use Settings to **Spawn Wave** or **Place Portal**, then tap a wall/window so enemies crawl out of the breach. Gnomes scurry to LiDAR cover, peek, and fire arcing slingshots; zombies still rush. Mob Speed scales both.

- Select **BOW**, hold to draw (arc around the crosshair), release to fire. A quick tap lobs a high arc; a full draw is faster and hits harder.
- Tap anywhere on the open camera view to fire. Reload refills the magazine or quiver.
- Bank a paintball off a wall into the bot or a zombie for a gold **RICOCHET HIT!**
