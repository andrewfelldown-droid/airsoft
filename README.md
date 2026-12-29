# LiDAR Airsoft (iOS 17+)

Real-house LiDAR bow game: scan a room or long hallway, save or load an `ARWorldMap`, then play 1v1 Soldier, 1v1 Sniper, Mirage Test, Duck Hunt, or Geckos. The player weapon is the paint-tipped bow. The default opponent is a small toy soldier.

## Build on Codemagic
1. Push this folder to a GitHub repo and add it in Codemagic.
2. Start the **LiDARAirsoft unsigned IPA** workflow (`codemagic.yaml`, `mac_mini_m2`, Xcode latest, XcodeGen).
3. Download the artifact `build/LiDARAirsoft-unsigned.ipa` and sideload it with Sideloadly.

`project.yml` intentionally has no `info:` block under the target so XcodeGen does not overwrite `LiDARAirsoft/Info.plist` (which holds the camera and motion usage descriptions).

## How to play
- Start on the Main Menu over the live AR view. Pick **1v1 Soldier**, **1v1 Sniper**, **Mirage Test**, **Duck Hunt**, or **Geckos**, or tap **Map Area (Scan Room)** first. Tap **MENU** for the Start Menu.
- Walk the room or hallway (about 20–25 m) so LiDAR maps walls, floor, and cover. **Room Scan Coverage** tracks floor/wall progress. **Save Map** stays available anytime and writes both the `ARWorldMap` and the room mesh (`saved_world_map.arworldmap` + `saved_room_mesh.json`). **Load Map** restores tracking and the saved room immediately. **PLAY** unlocks when the scan or loaded map is ready.
- Portrait and landscape are both supported.
- Hold anywhere on the play view to draw the bow, then release to fire. Headshots show a gold **HEADSHOT!** Real-wall occlusion and line of sight stay on.
- **1v1 Soldier** uses real cover, peeks, and fires only with a clear muzzle line of sight.
- **1v1 Sniper** hides longer, glints, fires once, then ducks or relocates.
- **Mirage Grenade** is live in 1v1 Soldier, 1v1 Sniper, Duck Hunt, and Mirage Test. Double-tap the left side to throw a glowing grenade onto the scanned floor, then fight in 3rd-person as a 6-inch character looking up at the giant LiDAR room.
- While small: left stick moves, right stick looks (drag right to look right, drag up to look up), double-tap right jumps / flips / wall-runs / wall-jumps on scanned LiDAR walls, and double-tap left recalls. Jump, flip, and wall-run feel come from the locked `RuinedControlsCartridge`. Moving forward + jump flips forward, moving back + jump backflips, and left/right + jump rolls that way. Moving, flipping, or wall-running blocks fire; stop and settle for a beat to fire along the center crosshair with no aim assist. Duration, cooldown, Invert Right Stick, Duck Size, and FOV are in Settings / Bot Editor.
- The 3rd-person Mirage room uses the original LiDAR mesh visuals plus Apple's hardware scene-understanding wireframe so depth and cover read clearly at 6-inch scale.
- **Duck Hunt** sends smaller, detailed mallard / hen / golden ducks on wandering loops around the scanned room. Ducks steer off scanned walls, floor, and ceiling and keep circling until every duck is shot. Score, streak, and waves climb as you hit them. The Mod Menu **Duck Size** slider (0.30x–1.50x, default 0.60x) scales ducks and geckos live, including ones already in the room.
- **Geckos** is its own mode next to Duck Hunt. Starting it spawns geckos that cling to scanned vertical walls and jump in arcs wall to wall. Shot geckos fall, and the round clears when all are down. If wall detection finds too few spots, geckos still spawn on the room bounds or saved mesh.
- Tap **MENU** on the HUD, Main Menu, or Scan Room screen to open the **Start Menu**. Permanent player settings live there. **MOD MENU** sits at the bottom of the Start Menu and holds collapsible slider tabs for Duck Size, FOV, Range Feel, Mirage timers, and the other tunables, plus **COPY SETTINGS** and **RESET DEFAULTS**. A floating **MOD** overlay can open the same Mod Menu; `RELEASE_HIDE_MOD` hides that overlay without moving HUD buttons.
- Settings still expose bot size, difficulty, mesh, ricochet, sound, and Mirage timers. The Mod Menu **FOV** slider (45°–105°, default 75°) updates the 3rd-person Mirage camera immediately. In AR / Duck Hunt it does not change AR tracking; it tunes distant duck size and spawn distance instead.
- The Mod Menu **Range Feel** slider defaults to **100 m**. **Real** remains the minimum and keeps today's room-scale bow ballistics. From 100 m–1000 m the arrow stays at full speed. The shot feels long-range by world scaling: the arrow shrinks as it flies, and drop/arc are computed at the virtual distance with Apollo's Arc numbers (245 m/s, 30 m/s², 3.0x flight fast-forward) then mapped back into the scanned room. Aim stays on the crosshair with no assist. **Copy Settings** copies the current values; **Reset Defaults** restores the defaults, including Range Feel 100 m.
- **Room Scan Coverage** is a weighted combo of the real floor and wall coverage and never reads higher than those surfaces support. READY / green requires that true number to reach about 88%. Save Map / Load Map / mesh baking are unchanged.
