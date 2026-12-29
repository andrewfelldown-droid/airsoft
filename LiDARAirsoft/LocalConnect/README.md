# LocalConnect cartridge

Drop-in same-room networking for AR apps. No internet.

## What it does
- MultipeerConnectivity over Wi-Fi / Bluetooth (`lidar-coop`)
- 5-character room codes (`ABCDEFGHJKLMNPQRSTUVWXYZ23456789`)
- Star lobby, max 5 players, host Start / Leave
- NearbyInteraction discovery tokens exchanged on the same session
- Host can ship an `ARWorldMap` + optional mesh as MPC resources

## Host app requirements
Info.plist:
- `NSLocalNetworkUsageDescription`
- `NSBonjourServices`: `_lidar-coop._tcp`, `_lidar-coop._udp`
- `NSBluetoothAlwaysUsageDescription`
- `NSNearbyInteractionUsageDescription`

Keep Multipeer / NearbyInteraction work off the main thread. This cartridge uses dedicated queues and only publishes UI on main.

## LiDAR Airsoft wiring
`LocalCoopController` owns the session, UWB tracker, lobby UI, and Duck Hunt / Geckos sync. Solo play never starts the cartridge.
