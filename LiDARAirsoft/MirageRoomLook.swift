import Foundation
import UIKit
import RealityKit
import simd

enum MirageSurfaceKind: Int {
    case floorA = 0
    case floorB = 1
    case wallNorth = 2
    case wallEast = 3
    case wallSouth = 4
    case wallWest = 5
    case ceiling = 6
    case cover = 7
}

/// Multi-color Mirage room presentation: classified shaded surfaces plus rainbow LiDAR triangle edges.
enum MirageRoomLook {
    static let hueBucketCount = 12
    static let maxWireEdges = 12_000

    static func rebuild(on root: Entity, chunks: [SavedMeshChunk]) {
        for child in Array(root.children) {
            child.removeFromParent()
        }
        guard !chunks.isEmpty else { return }

        var buckets: [MirageSurfaceKind: MeshAccum] = [:]
        var hueBuckets: [Int: MeshAccum] = [:]
        var edgeCount = 0
        var seenEdges = Set<UInt64>()
        var edgeVisit = 0
        let totalFaces = chunks.reduce(0) { $0 + max(0, $1.triangleCount) }
        let edgeStride = rainbowEdgeStride(totalFaces: totalFaces)
        let surfaceReserve = max(64, totalFaces)
        let edgeReserve = max(32, (Self.maxWireEdges / Self.hueBucketCount) + 8)

        for chunk in chunks {
            appendShaded(chunk, into: &buckets, reserveTriangles: surfaceReserve)
            if edgeCount < Self.maxWireEdges {
                edgeCount += appendRainbowEdges(
                    chunk,
                    into: &hueBuckets,
                    seen: &seenEdges,
                    remaining: Self.maxWireEdges - edgeCount,
                    stride: edgeStride,
                    visit: &edgeVisit,
                    reserveRibbons: edgeReserve
                )
            }
        }

        for kind in [
            MirageSurfaceKind.floorA, .floorB, .wallNorth, .wallEast, .wallSouth, .wallWest, .ceiling, .cover
        ] {
            guard let accum = buckets[kind], let mesh = accum.makeMesh(name: "mirage-surface-\(kind.rawValue)") else { continue }
            let model = ModelEntity(mesh: mesh, materials: [surfaceMaterial(kind)])
            model.name = "saved-mirage-room"
            root.addChild(model)
        }

        for hue in 0..<Self.hueBucketCount {
            guard let accum = hueBuckets[hue], let mesh = accum.makeMesh(name: "mirage-edge-\(hue)") else { continue }
            // UnlitMaterial.faceCulling is iOS 18+. Keep iOS 17 compiling and draw
            // double-sided edge ribbons so rainbow wires stay visible from both sides.
            let mat = UnlitMaterial(color: rainbowColor(hue: Float(hue) / Float(Self.hueBucketCount)))
            let model = ModelEntity(mesh: mesh, materials: [mat])
            model.name = "mirage-room-edge"
            root.addChild(model)
        }
    }

    static func surfaceMaterial(_ kind: MirageSurfaceKind) -> PhysicallyBasedMaterial {
        var lit = PhysicallyBasedMaterial()
        lit.faceCulling = .none
        switch kind {
        case .floorA:
            lit.baseColor = .init(tint: UIColor(red: 0.10, green: 0.12, blue: 0.28, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.72)
            lit.metallic = .init(floatLiteral: 0.08)
            lit.emissiveColor = .init(color: UIColor(red: 0.08, green: 0.10, blue: 0.26, alpha: 1))
            lit.emissiveIntensity = 0.22
        case .floorB:
            lit.baseColor = .init(tint: UIColor(red: 0.16, green: 0.18, blue: 0.38, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.64)
            lit.metallic = .init(floatLiteral: 0.10)
            lit.emissiveColor = .init(color: UIColor(red: 0.12, green: 0.16, blue: 0.34, alpha: 1))
            lit.emissiveIntensity = 0.28
        case .wallNorth:
            lit.baseColor = .init(tint: UIColor(red: 0.18, green: 0.62, blue: 0.78, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.48)
            lit.metallic = .init(floatLiteral: 0.06)
            lit.emissiveColor = .init(color: UIColor(red: 0.08, green: 0.28, blue: 0.40, alpha: 1))
            lit.emissiveIntensity = 0.35
        case .wallEast:
            lit.baseColor = .init(tint: UIColor(red: 0.62, green: 0.28, blue: 0.86, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.46)
            lit.metallic = .init(floatLiteral: 0.06)
            lit.emissiveColor = .init(color: UIColor(red: 0.28, green: 0.10, blue: 0.42, alpha: 1))
            lit.emissiveIntensity = 0.34
        case .wallSouth:
            lit.baseColor = .init(tint: UIColor(red: 0.92, green: 0.42, blue: 0.38, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.50)
            lit.metallic = .init(floatLiteral: 0.05)
            lit.emissiveColor = .init(color: UIColor(red: 0.42, green: 0.14, blue: 0.12, alpha: 1))
            lit.emissiveIntensity = 0.32
        case .wallWest:
            lit.baseColor = .init(tint: UIColor(red: 0.22, green: 0.48, blue: 0.96, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.47)
            lit.metallic = .init(floatLiteral: 0.06)
            lit.emissiveColor = .init(color: UIColor(red: 0.08, green: 0.18, blue: 0.46, alpha: 1))
            lit.emissiveIntensity = 0.34
        case .ceiling:
            lit.baseColor = .init(tint: UIColor(red: 0.22, green: 0.26, blue: 0.40, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.80)
            lit.metallic = .init(floatLiteral: 0.02)
            lit.emissiveColor = .init(color: UIColor(red: 0.10, green: 0.12, blue: 0.22, alpha: 1))
            lit.emissiveIntensity = 0.18
        case .cover:
            lit.baseColor = .init(tint: UIColor(red: 0.96, green: 0.62, blue: 0.18, alpha: 1))
            lit.roughness = .init(floatLiteral: 0.42)
            lit.metallic = .init(floatLiteral: 0.12)
            lit.emissiveColor = .init(color: UIColor(red: 0.55, green: 0.28, blue: 0.06, alpha: 1))
            lit.emissiveIntensity = 0.40
        }
        return lit
    }

    private static func accum(
        for kind: MirageSurfaceKind,
        in buckets: inout [MirageSurfaceKind: MeshAccum],
        reserveTriangles: Int
    ) -> MeshAccum {
        if let existing = buckets[kind] { return existing }
        let created = MeshAccum()
        created.reserve(triangles: reserveTriangles)
        buckets[kind] = created
        return created
    }

    private static func hueAccum(
        for bucket: Int,
        in buckets: inout [Int: MeshAccum],
        reserveRibbons: Int
    ) -> MeshAccum {
        if let existing = buckets[bucket] { return existing }
        let created = MeshAccum()
        created.reserveEdgeRibbons(reserveRibbons)
        buckets[bucket] = created
        return created
    }

    private static func appendShaded(
        _ chunk: SavedMeshChunk,
        into buckets: inout [MirageSurfaceKind: MeshAccum],
        reserveTriangles: Int
    ) {
        let matrix = chunk.matrix
        let faces = chunk.triangleCount
        var f = 0
        while f < faces {
            let i0 = Int(chunk.indices[f * 3])
            let i1 = Int(chunk.indices[f * 3 + 1])
            let i2 = Int(chunk.indices[f * 3 + 2])
            if let a = SavedRoomMeshStore.worldVertex(chunk, index: i0, matrix: matrix),
               let b = SavedRoomMeshStore.worldVertex(chunk, index: i1, matrix: matrix),
               let c = SavedRoomMeshStore.worldVertex(chunk, index: i2, matrix: matrix) {
                let n = GameMath.safeNormalize(simd_cross(b - a, c - a), fallback: SIMD3<Float>(0, 1, 0))
                let cls = f < chunk.classifications.count ? chunk.classifications[f] : 0
                let kind = classify(normal: n, classification: cls, centroid: (a + b + c) / 3)
                let accum = accum(for: kind, in: &buckets, reserveTriangles: reserveTriangles)
                accum.appendTriangle(a, b, c, normal: n)
            }
            f += 1
        }
    }

    private static func appendRainbowEdges(
        _ chunk: SavedMeshChunk,
        into buckets: inout [Int: MeshAccum],
        seen: inout Set<UInt64>,
        remaining: Int,
        stride: Int,
        visit: inout Int,
        reserveRibbons: Int
    ) -> Int {
        let matrix = chunk.matrix
        let faces = chunk.triangleCount
        var added = 0
        var f = 0
        while f < faces && added < remaining {
            let i0 = Int(chunk.indices[f * 3])
            let i1 = Int(chunk.indices[f * 3 + 1])
            let i2 = Int(chunk.indices[f * 3 + 2])
            if let a = SavedRoomMeshStore.worldVertex(chunk, index: i0, matrix: matrix),
               let b = SavedRoomMeshStore.worldVertex(chunk, index: i1, matrix: matrix),
               let c = SavedRoomMeshStore.worldVertex(chunk, index: i2, matrix: matrix) {
                let n = GameMath.safeNormalize(simd_cross(b - a, c - a), fallback: SIMD3<Float>(0, 1, 0))
                let cls = f < chunk.classifications.count ? chunk.classifications[f] : 0
                added += addEdge(a, b, normal: n, classification: cls, into: &buckets, seen: &seen, remaining: remaining - added, stride: stride, visit: &visit, reserveRibbons: reserveRibbons)
                added += addEdge(b, c, normal: n, classification: cls, into: &buckets, seen: &seen, remaining: remaining - added, stride: stride, visit: &visit, reserveRibbons: reserveRibbons)
                added += addEdge(c, a, normal: n, classification: cls, into: &buckets, seen: &seen, remaining: remaining - added, stride: stride, visit: &visit, reserveRibbons: reserveRibbons)
            }
            f += 1
        }
        return added
    }

    private static func addEdge(
        _ a: SIMD3<Float>,
        _ b: SIMD3<Float>,
        normal: SIMD3<Float>,
        classification: UInt8,
        into buckets: inout [Int: MeshAccum],
        seen: inout Set<UInt64>,
        remaining: Int,
        stride: Int,
        visit: inout Int,
        reserveRibbons: Int
    ) -> Int {
        guard remaining > 0 else { return 0 }
        let key = edgeKey(a, b)
        if seen.contains(key) { return 0 }
        seen.insert(key)
        visit += 1
        if stride > 1 && ((visit - 1) % stride) != 0 { return 0 }
        let mid = (a + b) * 0.5
        let hue = rainbowHue(normal: normal, position: mid, classification: classification)
        let bucket = min(Self.hueBucketCount - 1, max(0, Int(hue * Float(Self.hueBucketCount))))
        let accum = hueAccum(for: bucket, in: &buckets, reserveRibbons: reserveRibbons)
        accum.appendEdgeRibbon(a, b, width: 0.009)
        return 1
    }

    /// Spread rainbow ribbons across the whole room when a scan has more edges than the cap.
    private static func rainbowEdgeStride(totalFaces: Int) -> Int {
        let estimatedUniqueEdges = max(1, totalFaces + totalFaces / 2)
        if estimatedUniqueEdges <= Self.maxWireEdges { return 1 }
        return max(1, (estimatedUniqueEdges + Self.maxWireEdges - 1) / Self.maxWireEdges)
    }

    static func classify(normal: SIMD3<Float>, classification: UInt8, centroid: SIMD3<Float>) -> MirageSurfaceKind {
        if classification == 4 || classification == 5 { return .cover }
        if classification == 2 || normal.y > 0.58 {
            let gx = Int((centroid.x / 0.28).rounded(.down))
            let gz = Int((centroid.z / 0.28).rounded(.down))
            return ((gx + gz) & 1) == 0 ? .floorA : .floorB
        }
        if classification == 3 || normal.y < -0.58 { return .ceiling }
        if classification == 1 || abs(normal.y) < 0.48 {
            if abs(normal.x) > abs(normal.z) {
                return normal.x >= 0 ? .wallEast : .wallWest
            }
            return normal.z >= 0 ? .wallSouth : .wallNorth
        }
        return .cover
    }

    static func rainbowHue(normal: SIMD3<Float>, position: SIMD3<Float>, classification: UInt8) -> Float {
        let n = GameMath.safeNormalize(normal, fallback: SIMD3<Float>(0, 1, 0))
        var hue = 0.50 + 0.28 * n.x + 0.18 * n.y + 0.22 * n.z
        hue += position.x * 0.045 + position.z * 0.038 + position.y * 0.06
        hue += Float(classification) * 0.07
        hue = hue - hue.rounded(.down)
        if hue < 0 { hue += 1 }
        return hue
    }

    static func rainbowColor(hue: Float) -> UIColor {
        var wrapped = hue - hue.rounded(.down)
        if wrapped < 0 { wrapped += 1 }
        return UIColor(hue: CGFloat(wrapped), saturation: 0.92, brightness: 1.0, alpha: 1)
    }

    private static func edgeKey(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> UInt64 {
        let ka = quantize(a)
        let kb = quantize(b)
        let lo = min(ka, kb)
        let hi = max(ka, kb)
        return lo &* 1_000_003 &+ hi
    }

    private static func quantize(_ p: SIMD3<Float>) -> UInt64 {
        let x = UInt64(UInt16(bitPattern: Int16(clamping: Int((p.x * 80).rounded()))))
        let y = UInt64(UInt16(bitPattern: Int16(clamping: Int((p.y * 80).rounded()))))
        let z = UInt64(UInt16(bitPattern: Int16(clamping: Int((p.z * 80).rounded()))))
        return (x << 32) | (y << 16) | z
    }
}

/// Reference-type mesh builder so dictionary storage does not trigger Copy-On-Write
/// of the vertex arrays on every triangle or edge ribbon.
private final class MeshAccum {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var indices: [UInt32] = []

    func reserve(triangles: Int) {
        let verts = max(0, triangles) * 3
        positions.reserveCapacity(verts)
        normals.reserveCapacity(verts)
        indices.reserveCapacity(verts)
    }

    func reserveEdgeRibbons(_ count: Int) {
        let ribbons = max(0, count)
        positions.reserveCapacity(ribbons * 4)
        normals.reserveCapacity(ribbons * 4)
        indices.reserveCapacity(ribbons * 12)
    }

    func appendTriangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, normal: SIMD3<Float>) {
        let base = UInt32(positions.count)
        positions.append(a)
        positions.append(b)
        positions.append(c)
        normals.append(normal)
        normals.append(normal)
        normals.append(normal)
        indices.append(base)
        indices.append(base + 1)
        indices.append(base + 2)
    }

    func appendEdgeRibbon(_ a: SIMD3<Float>, _ b: SIMD3<Float>, width: Float) {
        let dir = b - a
        let len = simd_length(dir)
        guard len.isFinite, len > 1e-4 else { return }
        let nd = dir / len
        let helper = abs(nd.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        var side = simd_cross(nd, helper)
        side = GameMath.safeNormalize(side, fallback: SIMD3<Float>(1, 0, 0)) * (width * 0.5)
        let n = GameMath.safeNormalize(simd_cross(nd, side), fallback: SIMD3<Float>(0, 1, 0))
        let p0 = a - side
        let p1 = a + side
        let p2 = b + side
        let p3 = b - side
        let base = UInt32(positions.count)
        positions.append(p0)
        positions.append(p1)
        positions.append(p2)
        positions.append(p3)
        normals.append(n)
        normals.append(n)
        normals.append(n)
        normals.append(n)
        // Front
        indices.append(base)
        indices.append(base + 1)
        indices.append(base + 2)
        indices.append(base)
        indices.append(base + 2)
        indices.append(base + 3)
        // Back
        indices.append(base)
        indices.append(base + 2)
        indices.append(base + 1)
        indices.append(base)
        indices.append(base + 3)
        indices.append(base + 2)
    }

    func makeMesh(name: String) -> MeshResource? {
        guard positions.count >= 3, indices.count >= 3 else { return nil }
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}
