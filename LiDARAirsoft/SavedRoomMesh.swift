import Foundation
import ARKit
import RealityKit
import simd

/// One captured LiDAR mesh chunk: vertices, normals, triangle indices, and the anchor transform.
struct SavedMeshChunk: Codable {
    var identifier: UUID
    var transform: [Float]
    var positions: [Float]
    var normals: [Float]
    var indices: [UInt32]
    var classifications: [UInt8]

    var vertexCount: Int { positions.count / 3 }
    var triangleCount: Int { indices.count / 3 }

    var matrix: simd_float4x4 {
        guard transform.count == 16 else { return matrix_identity_float4x4 }
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4<Float>(transform[0], transform[1], transform[2], transform[3])
        m.columns.1 = SIMD4<Float>(transform[4], transform[5], transform[6], transform[7])
        m.columns.2 = SIMD4<Float>(transform[8], transform[9], transform[10], transform[11])
        m.columns.3 = SIMD4<Float>(transform[12], transform[13], transform[14], transform[15])
        return m
    }

    static func flatten(_ m: simd_float4x4) -> [Float] {
        return [
            m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
            m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
            m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
            m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w
        ]
    }
}

struct SavedRoomMeshFile: Codable {
    var version: Int
    var savedAt: TimeInterval
    var chunks: [SavedMeshChunk]
    var rawTriangleCount: Int? = nil
    var bakedTriangleCount: Int? = nil
    var baked: Bool? = nil

    var triangleCount: Int {
        chunks.reduce(0) { $0 + $1.triangleCount }
    }
}

struct RoomScanCoverage {
    var triangleCount: Int = 0
    var rawTriangleCount: Int = 0
    var bakedTriangleCount: Int = 0
    var floorPercent: Int = 0
    var wallPercent: Int = 0
    var ceilingPercent: Int = 0
    var overallPercent: Int = 0
    var readinessPercent: Int = 0
    var readyToSave: Bool = false

    var summary: String {
        let raw = rawTriangleCount > 0 ? rawTriangleCount : triangleCount
        let baked = bakedTriangleCount > 0 ? bakedTriangleCount : triangleCount
        if readyToSave {
            return "Ready to save · raw \(raw) · baked \(baked) · floor \(floorPercent)% · walls \(wallPercent)% · room \(overallPercent)%"
        }
        return "Keep scanning · raw \(raw) · baked \(baked) · floor \(floorPercent)% · walls \(wallPercent)% · room \(overallPercent)%"
    }
}

enum SavedRoomMeshStore {
    static let fileName = "saved_room_mesh.json"
    static let currentVersion = 1
    static let bakedVersion = 2

    static func fileURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return docs.appendingPathComponent(Self.fileName)
    }

    static func exists() -> Bool {
        FileManager.default.fileExists(atPath: Self.fileURL().path)
    }

    static func capture(from anchors: [ARMeshAnchor]) -> SavedRoomMeshFile {
        var chunks: [SavedMeshChunk] = []
        chunks.reserveCapacity(anchors.count)
        for anchor in anchors {
            if let chunk = Self.capture(anchor) {
                chunks.append(chunk)
            }
        }
        let rawCount = chunks.reduce(0) { $0 + $1.triangleCount }
        return SavedRoomMeshFile(
            version: Self.currentVersion,
            savedAt: Date().timeIntervalSince1970,
            chunks: chunks,
            rawTriangleCount: rawCount,
            bakedTriangleCount: rawCount,
            baked: false
        )
    }

    static func capture(_ anchor: ARMeshAnchor) -> SavedMeshChunk? {
        let geo = anchor.geometry
        let vCount = geo.vertices.count
        let faceCount = geo.faces.count
        guard vCount > 0, faceCount > 0, geo.faces.indexCountPerPrimitive == 3 else { return nil }

        var positions: [Float] = []
        positions.reserveCapacity(vCount * 3)
        for i in 0..<vCount {
            let v = MeshGeometry.vertex(geo.vertices, at: i)
            positions.append(v.x)
            positions.append(v.y)
            positions.append(v.z)
        }

        var normals: [Float] = []
        if geo.normals.count == vCount {
            normals.reserveCapacity(vCount * 3)
            for i in 0..<vCount {
                let n = MeshGeometry.vertex(geo.normals, at: i)
                normals.append(n.x)
                normals.append(n.y)
                normals.append(n.z)
            }
        }

        var indices: [UInt32] = []
        indices.reserveCapacity(faceCount * 3)
        for f in 0..<faceCount {
            for v in 0..<3 {
                let idx = geo.faces.vertexIndex(ofFace: f, vertex: v)
                if Int(idx) < vCount {
                    indices.append(idx)
                } else {
                    indices.append(0)
                }
            }
        }

        var classifications: [UInt8] = []
        if let source = geo.classification, source.count > 0 {
            let n = min(source.count, faceCount)
            classifications.reserveCapacity(n)
            for i in 0..<n {
                classifications.append(MeshGeometry.classification(source, at: i))
            }
        }

        return SavedMeshChunk(
            identifier: anchor.identifier,
            transform: SavedMeshChunk.flatten(anchor.transform),
            positions: positions,
            normals: normals,
            indices: indices,
            classifications: classifications
        )
    }

    static func save(_ file: SavedRoomMeshFile) throws {
        let data = try JSONEncoder().encode(file)
        try data.write(to: Self.fileURL(), options: [.atomic])
    }

    static func load() throws -> SavedRoomMeshFile {
        let data = try Data(contentsOf: Self.fileURL())
        return try JSONDecoder().decode(SavedRoomMeshFile.self, from: data)
    }

    static func makeMesh(from chunk: SavedMeshChunk) -> MeshResource? {
        let vCount = chunk.vertexCount
        guard vCount > 0, chunk.indices.count >= 3 else { return nil }
        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(vCount)
        var i = 0
        while i + 2 < chunk.positions.count {
            positions.append(SIMD3<Float>(chunk.positions[i], chunk.positions[i + 1], chunk.positions[i + 2]))
            i += 3
        }
        var descriptor = MeshDescriptor(name: "saved-lidar-room")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(chunk.indices)
        if chunk.normals.count == vCount * 3 {
            var normals: [SIMD3<Float>] = []
            normals.reserveCapacity(vCount)
            var n = 0
            while n + 2 < chunk.normals.count {
                normals.append(SIMD3<Float>(chunk.normals[n], chunk.normals[n + 1], chunk.normals[n + 2]))
                n += 3
            }
            descriptor.normals = MeshBuffers.Normals(normals)
        }
        return try? MeshResource.generate(from: [descriptor])
    }

    static func coverage(from chunks: [SavedMeshChunk], mappingMapped: Bool) -> RoomScanCoverage {
        var triangles = 0
        var floorFaces = 0
        var wallFaces = 0
        var ceilingFaces = 0
        var classified = 0
        var upward = 0
        var vertical = 0
        var sampled = 0

        for chunk in chunks {
            let faces = chunk.triangleCount
            triangles += faces
            if chunk.classifications.count >= faces && faces > 0 {
                for cls in chunk.classifications.prefix(faces) {
                    classified += 1
                    // ARMeshClassification: 1 wall, 2 floor, 3 ceiling, 4 table, 5 seat
                    if cls == 2 || cls == 4 || cls == 5 { floorFaces += 1 }
                    else if cls == 1 { wallFaces += 1 }
                    else if cls == 3 { ceilingFaces += 1 }
                }
            } else {
                Self.sampleOrientation(chunk, upward: &upward, vertical: &vertical, sampled: &sampled)
            }
        }

        return Self.finishCoverage(
            triangles: triangles,
            floorFaces: floorFaces,
            wallFaces: wallFaces,
            ceilingFaces: ceilingFaces,
            classified: classified,
            upward: upward,
            vertical: vertical,
            sampled: sampled,
            mappingMapped: mappingMapped
        )
    }

    static func coverage(from anchors: [ARMeshAnchor], mappingMapped: Bool) -> RoomScanCoverage {
        var triangles = 0
        var floorFaces = 0
        var wallFaces = 0
        var ceilingFaces = 0
        var classified = 0
        var upward = 0
        var vertical = 0
        var sampled = 0

        for anchor in anchors {
            let geo = anchor.geometry
            let faceCount = geo.faces.count
            guard faceCount > 0, geo.faces.indexCountPerPrimitive == 3 else { continue }
            triangles += faceCount
            if let source = geo.classification, source.count > 0 {
                let n = min(source.count, faceCount)
                for i in 0..<n {
                    classified += 1
                    let cls = MeshGeometry.classification(source, at: i)
                    if cls == 2 || cls == 4 || cls == 5 { floorFaces += 1 }
                    else if cls == 1 { wallFaces += 1 }
                    else if cls == 3 { ceilingFaces += 1 }
                }
            } else {
                let strideN = max(1, faceCount / 48)
                var f = 0
                while f < faceCount {
                    let i0 = geo.faces.vertexIndex(ofFace: f, vertex: 0)
                    let i1 = geo.faces.vertexIndex(ofFace: f, vertex: 1)
                    let i2 = geo.faces.vertexIndex(ofFace: f, vertex: 2)
                    let a = MeshGeometry.vertex(geo.vertices, at: Int(i0))
                    let b = MeshGeometry.vertex(geo.vertices, at: Int(i1))
                    let c = MeshGeometry.vertex(geo.vertices, at: Int(i2))
                    let n = simd_cross(b - a, c - a)
                    let len = simd_length(n)
                    if len > 1e-5 {
                        sampled += 1
                        let ny = n.y / len
                        if ny > 0.55 { upward += 1 }
                        else if abs(ny) < 0.42 { vertical += 1 }
                    }
                    f += strideN
                }
            }
        }

        return Self.finishCoverage(
            triangles: triangles,
            floorFaces: floorFaces,
            wallFaces: wallFaces,
            ceilingFaces: ceilingFaces,
            classified: classified,
            upward: upward,
            vertical: vertical,
            sampled: sampled,
            mappingMapped: mappingMapped
        )
    }

    private static func finishCoverage(
        triangles: Int,
        floorFaces: Int,
        wallFaces: Int,
        ceilingFaces: Int,
        classified: Int,
        upward: Int,
        vertical: Int,
        sampled: Int,
        mappingMapped: Bool
    ) -> RoomScanCoverage {
        let floorPercent: Int
        let wallPercent: Int
        let ceilingPercent: Int
        if classified > 0 {
            floorPercent = Int((Float(floorFaces) / Float(max(classified, 1)) * 100).rounded())
            wallPercent = Int((Float(wallFaces) / Float(max(classified, 1)) * 100).rounded())
            ceilingPercent = Int((Float(ceilingFaces) / Float(max(classified, 1)) * 100).rounded())
        } else if sampled > 0 {
            floorPercent = Int((Float(upward) / Float(sampled) * 100).rounded())
            wallPercent = Int((Float(vertical) / Float(sampled) * 100).rounded())
            ceilingPercent = 0
        } else {
            floorPercent = 0
            wallPercent = 0
            ceilingPercent = 0
        }

        let floor = min(100, floorPercent)
        let wall = min(100, wallPercent)
        // Build 7–11 readiness: triangle fill plus floor/wall face mix.
        // Floor/wall HUD numbers are classified-face shares, so a finished room
        // typically sits near 18–35% floor and 22–40% walls. Build 12 treated
        // those shares as spatial coverage and required 88%, so a full scan
        // stayed stuck around 20–35% and looked like LiDAR was missing surfaces.
        let triScore = min(1, Float(triangles) / 8000)
        let floorScore = min(1, Float(floor) / 28)
        let wallScore = min(1, Float(wall) / 32)
        var readiness = 0.30 * triScore + 0.38 * floorScore + 0.32 * wallScore
        if mappingMapped { readiness = min(1, readiness + 0.08) }
        let ready = triangles >= 3500 && floor >= 18 && wall >= 22 && readiness >= 0.82
        let readinessPercent = Int((readiness * 100).rounded())
        return RoomScanCoverage(
            triangleCount: triangles,
            rawTriangleCount: triangles,
            bakedTriangleCount: triangles,
            floorPercent: floor,
            wallPercent: wall,
            ceilingPercent: min(100, ceilingPercent),
            overallPercent: readinessPercent,
            readinessPercent: readinessPercent,
            readyToSave: ready
        )
    }

    private static func sampleOrientation(_ chunk: SavedMeshChunk, upward: inout Int, vertical: inout Int, sampled: inout Int) {
        let faces = chunk.triangleCount
        guard faces > 0 else { return }
        let strideN = max(1, faces / 48)
        var f = 0
        let m = chunk.matrix
        while f < faces {
            let i0 = Int(chunk.indices[f * 3])
            let i1 = Int(chunk.indices[f * 3 + 1])
            let i2 = Int(chunk.indices[f * 3 + 2])
            if let a = Self.worldVertex(chunk, index: i0, matrix: m),
               let b = Self.worldVertex(chunk, index: i1, matrix: m),
               let c = Self.worldVertex(chunk, index: i2, matrix: m) {
                let n = simd_cross(b - a, c - a)
                let len = simd_length(n)
                if len > 1e-5 {
                    sampled += 1
                    let ny = abs(n.y) / len
                    if n.y / len > 0.55 { upward += 1 }
                    else if ny < 0.42 { vertical += 1 }
                }
            }
            f += strideN
        }
    }

    static func worldVertex(_ chunk: SavedMeshChunk, index: Int, matrix: simd_float4x4) -> SIMD3<Float>? {
        let base = index * 3
        guard index >= 0, base + 2 < chunk.positions.count else { return nil }
        let local = SIMD4<Float>(chunk.positions[base], chunk.positions[base + 1], chunk.positions[base + 2], 1)
        let w = matrix * local
        let p = SIMD3<Float>(w.x, w.y, w.z)
        return GameMath.isFinite(p) ? p : nil
    }
}

/// CPU triangle raycast against a restored room mesh so Mirage can walk / wall-run before live LiDAR refill.
final class SavedRoomMeshCollider {
    private(set) var chunks: [SavedMeshChunk] = []
    private var bounds: [(min: SIMD3<Float>, max: SIMD3<Float>)] = []

    var isEmpty: Bool { chunks.isEmpty }
    var triangleCount: Int { chunks.reduce(0) { $0 + $1.triangleCount } }

    func replace(with file: SavedRoomMeshFile) {
        chunks = file.chunks
        rebuildBounds()
    }

    func clear() {
        chunks.removeAll()
        bounds.removeAll()
    }

    var shouldPassThroughHit: ((SIMD3<Float>) -> Bool)?

    func nearestHit(origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>, distance: Float)? {
        guard GameMath.isFinite(origin), length > 0, !chunks.isEmpty else { return nil }
        let dir = GameMath.safeNormalize(direction)
        var cursor = origin
        var remaining = length
        var traveled: Float = 0
        for _ in 0..<6 {
            guard remaining > 0.01 else { return nil }
            var bestT = remaining
            var bestPoint: SIMD3<Float>? = nil
            var bestNormal = -dir

            for (index, chunk) in chunks.enumerated() {
                if index < bounds.count, !Self.rayHitsAABB(origin: cursor, dir: dir, length: bestT, minB: bounds[index].min, maxB: bounds[index].max) {
                    continue
                }
                let matrix = chunk.matrix
                let faces = chunk.triangleCount
                var f = 0
                while f < faces {
                    let i0 = Int(chunk.indices[f * 3])
                    let i1 = Int(chunk.indices[f * 3 + 1])
                    let i2 = Int(chunk.indices[f * 3 + 2])
                    if let a = SavedRoomMeshStore.worldVertex(chunk, index: i0, matrix: matrix),
                       let b = SavedRoomMeshStore.worldVertex(chunk, index: i1, matrix: matrix),
                       let c = SavedRoomMeshStore.worldVertex(chunk, index: i2, matrix: matrix),
                       let hit = Self.rayTriangle(origin: cursor, dir: dir, a: a, b: b, c: c),
                       hit.t >= 0.002, hit.t < bestT {
                        bestT = hit.t
                        bestPoint = cursor + dir * hit.t
                        var n = hit.normal
                        if simd_dot(n, dir) > 0 { n = -n }
                        bestNormal = n
                    }
                    f += 1
                }
            }

            guard let point = bestPoint else { return nil }
            if shouldPassThroughHit?(point) == true {
                let advance = bestT + 0.035
                traveled += advance
                remaining -= advance
                cursor = point + dir * 0.035
                continue
            }
            return (point, bestNormal, traveled + bestT)
        }
        return nil
    }

    func surfaceBelow(_ p: SIMD3<Float>, up: Float, depth: Float) -> SIMD3<Float>? {
        let origin = p + SIMD3<Float>(0, up, 0)
        return nearestHit(origin: origin, direction: SIMD3<Float>(0, -1, 0), length: up + depth)?.point
    }

    /// Cheap strided wall samples for gecko cling points. Not used every frame.
    func sampleWallSpots(limit: Int = 36) -> [(point: SIMD3<Float>, normal: SIMD3<Float>)] {
        var spots: [(point: SIMD3<Float>, normal: SIMD3<Float>)] = []
        spots.reserveCapacity(limit)
        guard !chunks.isEmpty, limit > 0 else { return spots }
        for chunk in chunks {
            let faces = chunk.triangleCount
            guard faces > 0 else { continue }
            let strideN = max(1, faces / 28)
            let matrix = chunk.matrix
            var f = 0
            while f < faces && spots.count < limit {
                let base = f * 3
                guard base + 2 < chunk.indices.count else { break }
                let classifiedWall = chunk.classifications.count > f && chunk.classifications[f] == 1
                let i0 = Int(chunk.indices[base])
                let i1 = Int(chunk.indices[base + 1])
                let i2 = Int(chunk.indices[base + 2])
                if let a = SavedRoomMeshStore.worldVertex(chunk, index: i0, matrix: matrix),
                   let b = SavedRoomMeshStore.worldVertex(chunk, index: i1, matrix: matrix),
                   let c = SavedRoomMeshStore.worldVertex(chunk, index: i2, matrix: matrix) {
                    let nRaw = simd_cross(b - a, c - a)
                    let len = simd_length(nRaw)
                    if len > 1e-5 {
                        let n = nRaw / len
                        if classifiedWall || abs(n.y) < 0.42 {
                            let p = (a + b + c) / 3
                            if GameMath.isFinite(p) {
                                spots.append((p, n.y > 0.15 ? n : SIMD3<Float>(n.x, 0, n.z)))
                            }
                        }
                    }
                }
                f += strideN
            }
            if spots.count >= limit { break }
        }
        return spots
    }

    private func rebuildBounds() {
        bounds = chunks.map { chunk in
            let matrix = chunk.matrix
            var minB = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
            var maxB = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
            let count = chunk.vertexCount
            var i = 0
            while i < count {
                if let p = SavedRoomMeshStore.worldVertex(chunk, index: i, matrix: matrix) {
                    minB = simd_min(minB, p)
                    maxB = simd_max(maxB, p)
                }
                i += 1
            }
            if minB.x > maxB.x {
                minB = .zero
                maxB = .zero
            }
            return (minB, maxB)
        }
    }

    private static func rayHitsAABB(origin: SIMD3<Float>, dir: SIMD3<Float>, length: Float, minB: SIMD3<Float>, maxB: SIMD3<Float>) -> Bool {
        var tmin: Float = 0
        var tmax: Float = length
        for axis in 0..<3 {
            let o = origin[axis]
            let d = dir[axis]
            let mn = minB[axis] - 0.04
            let mx = maxB[axis] + 0.04
            if abs(d) < 1e-8 {
                if o < mn || o > mx { return false }
                continue
            }
            var t1 = (mn - o) / d
            var t2 = (mx - o) / d
            if t1 > t2 { swap(&t1, &t2) }
            tmin = max(tmin, t1)
            tmax = min(tmax, t2)
            if tmin > tmax { return false }
        }
        return true
    }

    private static func rayTriangle(origin: SIMD3<Float>, dir: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>) -> (t: Float, normal: SIMD3<Float>)? {
        let eps: Float = 1e-7
        let e1 = b - a
        let e2 = c - a
        let pvec = simd_cross(dir, e2)
        let det = simd_dot(e1, pvec)
        if abs(det) < eps { return nil }
        let inv = 1 / det
        let tvec = origin - a
        let u = simd_dot(tvec, pvec) * inv
        if u < 0 || u > 1 { return nil }
        let qvec = simd_cross(tvec, e1)
        let v = simd_dot(dir, qvec) * inv
        if v < 0 || u + v > 1 { return nil }
        let t = simd_dot(e2, qvec) * inv
        guard t.isFinite else { return nil }
        let n = GameMath.safeNormalize(simd_cross(e1, e2), fallback: SIMD3<Float>(0, 1, 0))
        return (t, n)
    }
}
