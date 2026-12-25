# LiDAR Airsoft (iOS 17+)

Real-house LiDAR bow game: scan a room or long hallway, save or load an `ARWorldMap`, then play 1v1 Soldier, 1v1 Sniper, Mirage Test, or Duck Hunt. The player weapon is the paint-tipped bow. The default opponent is a small toy soldier.

## Build on Codemagic
1. Push this folder to a GitHub repo and add it in Codemagic.
2. Start the **LiDARAirsoft unsigned IPA** workflow (`codemagic.yaml`, `mac_mini_m2`, Xcode latest, XcodeGen).
3. Download the artifact `build/LiDARAirsoft-unsigned.ipa` and sideload it with Sideloadly.

`project.yml` intentionally has no `info:` block under the target so XcodeGen does not overwrite `LiDARAirsoft/Info.plist` (which holds the camera and motion usage descriptions).

## How to play
- Start on the Main Menu over the live AR view. Pick **1v1 Soldier**, **1v1 Sniper**, **Mirage Test**, or **Duck Hunt**, or tap **Map Area (Scan Room)** first.
- Walk the room or hallway (about 20–25 m) so LiDAR maps walls, floor, and cover. Use **Save Map** / **Load Map** (`saved_world_map.arworldmap` in Documents). **PLAY** unlocks when the scan or loaded map is ready.
- Portrait and landscape are both supported.
- Hold anywhere on the play view to draw the bow, then release to fire. Headshots show a gold **HEADSHOT!** Real-wall occlusion and line of sight stay on.
- **1v1 Soldier** uses real cover, peeks, and fires only with a clear muzzle line of sight.
- **1v1 Sniper** hides longer, glints, fires once, then ducks or relocates.
- **Mirage Grenade** is live in 1v1 Soldier, 1v1 Sniper, Duck Hunt, and Mirage Test. Double-tap the left side to throw a glowing grenade onto the scanned floor, then fight in 3rd-person as a 6-inch character looking up at the giant LiDAR room.
- While small: left stick moves, right stick looks, double-tap right jumps or wall-jumps with a flip, and double-tap left recalls. Moving, flipping, or wall-running on scanned LiDAR walls blocks fire; stop and settle for a beat to auto-fire toward aim or the nearest Soldier, Sniper, or Duck. Duration and cooldown timers are in Settings / Bot Editor.
- **Duck Hunt** sends flapping ducks through the scanned volume. Score, streak, and waves climb as you hit them.
- Settings still expose bot size, difficulty, mesh, ricochet, sound, and Mirage timers.
