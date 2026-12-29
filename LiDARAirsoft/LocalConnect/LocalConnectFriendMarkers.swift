import Foundation
import RealityKit
import UIKit
import simd

/// Small AR markers for friends. Cheap unlit spheres; no per-frame mesh rebuilds.
final class LocalConnectFriendMarkers {
    let root = AnchorEntity(world: SIMD3<Float>(repeating: 0))
    private var markers: [String: ModelEntity] = [:]
    private let mesh = MeshResource.generateSphere(radius: 0.045)
    private let colors: [UIColor] = [
        UIColor(red: 0.35, green: 0.90, blue: 1.0, alpha: 1),
        UIColor(red: 1.0, green: 0.35, blue: 0.82, alpha: 1),
        UIColor(red: 1.0, green: 0.72, blue: 0.18, alpha: 1),
        UIColor(red: 0.45, green: 1.0, blue: 0.55, alpha: 1)
    ]

    init() {
        root.name = "localconnect-friends"
    }

    func update(poses: [LocalConnectFriendPose], fallback: [String: SIMD3<Float>]) {
        var seen = Set<String>()
        var index = 0
        for pose in poses {
            let point = pose.worldPosition ?? fallback[pose.id]
            guard let p = point, p.x.isFinite, p.y.isFinite, p.z.isFinite else { continue }
            seen.insert(pose.id)
            let marker = markers[pose.id] ?? makeMarker(id: pose.id, color: colors[index % colors.count])
            markers[pose.id] = marker
            marker.setPosition(p, relativeTo: nil)
            marker.isEnabled = true
            index += 1
        }
        for (id, extra) in fallback where !seen.contains(id) {
            guard extra.x.isFinite else { continue }
            seen.insert(id)
            let marker = markers[id] ?? makeMarker(id: id, color: colors[index % colors.count])
            markers[id] = marker
            marker.setPosition(extra, relativeTo: nil)
            marker.isEnabled = true
            index += 1
        }
        for (id, marker) in markers where !seen.contains(id) {
            marker.isEnabled = false
        }
    }

    func clear() {
        for (_, marker) in markers { marker.removeFromParent() }
        markers.removeAll()
    }

    private func makeMarker(id: String, color: UIColor) -> ModelEntity {
        let marker = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
        marker.name = "friend-\(id)"
        root.addChild(marker)
        return marker
    }
}
