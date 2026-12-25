# LiDAR Airsoft (iOS 17+)

Real-house LiDAR airsoft sim: scan your rooms, shoot BBs that ricochet off your real walls and furniture, and fight a tactical bot that uses your real cover. Includes a live Bot Editor (size 0.15 m to 1.85 m, difficulty, weapon, playstyle, match rules, ricochet bounces, health regen).

## Build on Codemagic
1. Push this folder to a GitHub repo and add it in Codemagic.
2. Start the **LiDARAirsoft unsigned IPA** workflow (`codemagic.yaml`, `mac_mini_m2`, Xcode latest, XcodeGen).
3. Download the artifact `build/LiDARAirsoft-unsigned.ipa` and sideload it with Sideloadly.

`project.yml` intentionally has no `info:` block under the target so XcodeGen does not overwrite `LiDARAirsoft/Info.plist` (which holds the camera and motion usage descriptions).

## How to play
- Walk around slowly for 5-10 seconds so LiDAR maps your walls, floor and furniture.
- The mesh button cycles Wireframe, Subtle, Mesh Off. Real-wall occlusion stays on in every mode.
- The bot deploys on a scanned floor by itself, or aim the reticle at a floor/table and tap **Place Bot Here**.
- Tap FIRE for semi-auto weapons, hold for full-auto. Reload refills the magazine.
- Bank a BB off a wall into the bot for a gold **RICOCHET HIT!**
