import Foundation
import ARKit
import simd

/// Spatial voxel key used for vertex welding and coverage occupancy.
struct ScanVoxelKey: Hashable {
    var x: Int32
    var y: Int32
    var z: Int32

    static func from(_ p: SIMD3<Float>, voxel: Float) -> ScanVoxelKey {
        let inv = 1 / max(voxel, 0.01)
        return ScanVoxelKey(
            x: Int32((p.x * inv).rounded(.down)),
            y: Int32((p.y * inv).rounded(.down)),
            z: Int32((p.z * inv).rounded(.down))
        )
    }
}

struct ScanCellKey: Hashable {
    var x: Int32
    var y: Int32
    var z: Int32
}

/// Chunked LiDAR cache: keep raw ARKit anchors, bake each dirty chunk with voxel welding
/// and degenerate/duplicate triangle rejection so a full room stays lean.
final class RoomScanCache {
    static let weldVoxel: Float = 0.042
    static let coverageVoxel: Float = 0.20
    static let targetMaxTriangles: Int = 80_000
    static let readyCoveragePercent: Int = 85

    private(set) var rawChunks: [UUID: SavedMeshChunk] = [:]
    private(set) var bakedChunks: [UUID: SavedMeshChunk] = [:]
    private var signatures: [UUID: UInt64] = [:]
    private(set) var bakeVoxel: Float = RoomScanCache.weldVoxel

    var rawTriangleCount: Int { rawChunks.values.reduce(0) { $0 + $1.triangleCount } }
    var bakedTriangleCount: Int { bakedChunks.values.reduce(0) { $0 + $1.triangleCount } }
    var isEmpty: Bool { bakedChunks.isEmpty && rawChunks.isEmpty }

    func clear() {
        rawChunks.removeAll()
        bakedChunks.removeAll()
        signatures.removeAll()
        bakeVoxel = Self.weldVoxel
    }

    func remove(id: UUID) {
        rawChunks.removeValue(forKey: id)
        bakedChunks.removeValue(forKey: id)
        signatures.removeValue(forKey: id)
    }

    func hasFreshBake(id: UUID, signature: UInt64) -> Bool {
        signatures[id] == signature && bakedChunks[id] != nil
    }

    func store(raw chunk: SavedMeshChunk, baked: SavedMeshChunk, signature: UInt64) {
        rawChunks[chunk.identifier] = chunk
        bakedChunks[chunk.identifier] = baked
        signatures[chunk.identifier] = signature
    }

    func replaceBaked(_ baked: SavedMeshChunk) {
        bakedChunks[baked.identifier] = baked
    }

    func replaceContents(
        raw: [UUID: SavedMeshChunk],
        baked: [UUID: SavedMeshChunk],
        signatures: [UUID: UInt64],
        voxel: Float
    ) {
        rawChunks = raw
        bakedChunks = baked
        self.signatures = signatures
        bakeVoxel = voxel
    }

    func rawChunkList() -> [SavedMeshChunk] {
        Array(rawChunks.values)
    }

    func nextBakeVoxelIfOverBudget() -> Float? {
        guard bakedTriangleCount > Self.targetMaxTriangles else { return nil }
        let next = min(0.09, bakeVoxel + 0.012)
        guard next > bakeVoxel + 0.001 else { return nil }
        return next
    }

    func applyBakeVoxel(_ voxel: Float) {
        bakeVoxel = voxel
    }

    @discardableResult
    func ingest(_ anchor: ARMeshAnchor) -> Bool {
        let signature = Self.signature(of: anchor)
        if hasFreshBake(id: anchor.identifier, signature: signature) {
            return false
        }
        guard let raw = SavedRoomMeshStore.capture(anchor) else { return false }
        store(raw: raw, baked: RoomScanBaker.bake(raw, voxel: bakeVoxel), signature: signature)
        tightenBudgetIfNeeded()
        return true
    }

    func ingest(raw chunk: SavedMeshChunk) {
        let signature = UInt64(chunk.triangleCount) &+ UInt64(chunk.vertexCount) &* 17
        store(raw: chunk, baked: RoomScanBaker.bake(chunk, voxel: bakeVoxel), signature: signature)
        tightenBudgetIfNeeded()
    }

    func bakedFile() -> SavedRoomMeshFile {
        let chunks = Array(bakedChunks.values)
        return SavedRoomMeshFile(
            version: SavedRoomMeshStore.bakedVersion,
            savedAt: Date().timeIntervalSince1970,
            chunks: chunks,
            rawTriangleCount: rawTriangleCount,
            bakedTriangleCount: bakedTriangleCount,
            baked: true
        )
    }

    func bakedChunkList() -> [SavedMeshChunk] {
        Array(bakedChunks.values)
    }

    private func tightenBudgetIfNeeded() {
        guard bakedTriangleCount > Self.targetMaxTriangles else { return }
        let next = min(0.09, bakeVoxel + 0.012)
        guard next > bakeVoxel + 0.001 else { return }
        bakeVoxel = next
        for (id, raw) in rawChunks {
            bakedChunks[id] = RoomScanBaker.bake(raw, voxel: bakeVoxel)
        }
    }

    static func signature(of anchor: ARMeshAnchor) -> UInt64 {
        let geo = anchor.geometry
        var hash = UInt64(geo.vertices.count) &* 1_000_003
        hash ^= UInt64(geo.faces.count) &* 9_176
        hash ^= UInt64(anchor.identifier.uuid.0) << 8
        if geo.vertices.count > 0 {
            let first = MeshGeometry.vertex(geo.vertices, at: 0)
            let last = MeshGeometry.vertex(geo.vertices, at: geo.vertices.count - 1)
            hash ^= UInt64(first.x.bitPattern)
            hash ^= UInt64(last.z.bitPattern) << 1
        }
        let t = anchor.transform.columns.3
        hash ^= UInt64(t.x.bitPattern) &* 13
        hash ^= UInt64(t.z.bitPattern) &* 29
        return hash
    }
}

enum RoomScanBaker {
    static func bake(_ chunk: SavedMeshChunk, voxel: Float) -> SavedMeshChunk {
        let faces = chunk.triangleCount
        guard faces > 0, chunk.vertexCount > 0 else {
            return emptyChunk(like: chunk)
        }

        let matrix = chunk.matrix
        var weldIndex: [ScanVoxelKey: UInt32] = [:]
        var positions: [Float] = []
        var normals: [Float] = []
        var indices: [UInt32] = []
        var classifications: [UInt8] = []
        var seenTriangles = Set<UInt64>()

        positions.reserveCapacity(min(chunk.positions.count, faces * 3))
        indices.reserveCapacity(faces * 3)
        classifications.reserveCapacity(faces)

        var f = 0
        while f < faces {
            let i0 = Int(chunk.indices[f * 3])
            let i1 = Int(chunk.indices[f * 3 + 1])
            let i2 = Int(chunk.indices[f * 3 + 2])
            defer { f += 1 }
            guard i0 != i1, i1 != i2, i0 != i2 else { continue }
            guard let a = SavedRoomMeshStore.worldVertex(chunk, index: i0, matrix: matrix),
                  let b = SavedRoomMeshStore.worldVertex(chunk, index: i1, matrix: matrix),
                  let c = SavedRoomMeshStore.worldVertex(chunk, index: i2, matrix: matrix) else { continue }

            let cross = simd_cross(b - a, c - a)
            let area2 = simd_length(cross)
            if !area2.isFinite || area2 < 1.2e-5 { continue }

            let w0 = weld(a, voxel: voxel, weldIndex: &weldIndex, positions: &positions)
            let w1 = weld(b, voxel: voxel, weldIndex: &weldIndex, positions: &positions)
            let w2 = weld(c, voxel: voxel, weldIndex: &weldIndex, positions: &positions)
            if w0 == w1 || w1 == w2 || w0 == w2 { continue }

            let triKey = triangleKey(w0, w1, w2)
            if seenTriangles.contains(triKey) { continue }
            seenTriangles.insert(triKey)

            indices.append(w0)
            indices.append(w1)
            indices.append(w2)
            if f < chunk.classifications.count {
                classifications.append(chunk.classifications[f])
            } else {
                classifications.append(Self.classifyByNormal(cross / max(area2, 1e-5)))
            }
        }

        rebuildNormals(positions: positions, indices: indices, normals: &normals)

        return SavedMeshChunk(
            identifier: chunk.identifier,
            transform: SavedMeshChunk.flatten(matrix_identity_float4x4),
            positions: positions,
            normals: normals,
            indices: indices,
            classifications: classifications
        )
    }

    static func bake(file: SavedRoomMeshFile) -> SavedRoomMeshFile {
        if file.baked == true, file.version >= SavedRoomMeshStore.bakedVersion {
            return file
        }
        var cache = RoomScanCache()
        for chunk in file.chunks {
            cache.ingest(raw: chunk)
        }
        var baked = cache.bakedFile()
        baked.rawTriangleCount = file.rawTriangleCount ?? file.triangleCount
        return baked
    }

    static func coverage(
        baked chunks: [SavedMeshChunk],
        rawTriangles: Int,
        mappingMapped: Bool,
        walkPathLength: Float,
        walkMin: SIMD3<Float>?,
        walkMax: SIMD3<Float>?,
        restoredComplete: Bool
    ) -> RoomScanCoverage {
        var floorCells = Set<ScanCellKey>()
        var wallCells = Set<ScanCellKey>()
        var ceilingCells = Set<ScanCellKey>()
        var meshMin = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var meshMax = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
        var bakedTriangles = 0

        for chunk in chunks {
            bakedTriangles += chunk.triangleCount
            let matrix = chunk.matrix
            let faces = chunk.triangleCount
            let strideN = faces > 12_000 ? 2 : 1
            var f = 0
            while f < faces {
                let i0 = Int(chunk.indices[f * 3])
                let i1 = Int(chunk.indices[f * 3 + 1])
                let i2 = Int(chunk.indices[f * 3 + 2])
                if let a = SavedRoomMeshStore.worldVertex(chunk, index: i0, matrix: matrix),
                   let b = SavedRoomMeshStore.worldVertex(chunk, index: i1, matrix: matrix),
                   let c = SavedRoomMeshStore.worldVertex(chunk, index: i2, matrix: matrix) {
                    meshMin = simd_min(meshMin, simd_min(a, simd_min(b, c)))
                    meshMax = simd_max(meshMax, simd_max(a, simd_max(b, c)))
                    let centroid = (a + b + c) / 3
                    let n = GameMath.safeNormalize(simd_cross(b - a, c - a), fallback: SIMD3<Float>(0, 1, 0))
                    let cls = f < chunk.classifications.count ? chunk.classifications[f] : classifyByNormal(n)
                    let cell = coverageCell(centroid)
                    if cls == 2 || cls == 4 || cls == 5 || n.y > 0.55 {
                        floorCells.insert(ScanCellKey(x: cell.x, y: 0, z: cell.z))
                    } else if cls == 3 || n.y < -0.55 {
                        ceilingCells.insert(cell)
                    } else if cls == 1 || abs(n.y) < 0.45 {
                        wallCells.insert(cell)
                    } else {
                        wallCells.insert(cell)
                    }
                }
                f += strideN
            }
        }

        if restoredComplete {
            let overall = bakedTriangles > 0 ? 100 : 0
            return RoomScanCoverage(
                triangleCount: bakedTriangles,
                rawTriangleCount: max(rawTriangles, bakedTriangles),
                bakedTriangleCount: bakedTriangles,
                floorPercent: overall,
                wallPercent: overall,
                ceilingPercent: overall,
                overallPercent: overall,
                readinessPercent: overall,
                readyToSave: bakedTriangles >= 1200
            )
        }

        let cell = Self.coverageVoxelSafe
        let exploredMin: SIMD3<Float>
        let exploredMax: SIMD3<Float>
        if let walkMin, let walkMax, walkMin.x <= walkMax.x {
            exploredMin = SIMD3<Float>(walkMin.x - 1.6, walkMin.y - 0.4, walkMin.z - 1.6)
            exploredMax = SIMD3<Float>(walkMax.x + 1.6, walkMax.y + 1.8, walkMax.z + 1.6)
        } else if meshMin.x <= meshMax.x {
            exploredMin = meshMin
            exploredMax = meshMax
        } else {
            exploredMin = .zero
            exploredMax = .zero
        }

        let width = max(cell, exploredMax.x - exploredMin.x)
        let depth = max(cell, exploredMax.z - exploredMin.z)
        let height = max(1.8, exploredMax.y - exploredMin.y)
        let expectedFloor = max(8, Int(((width * depth) / (cell * cell)).rounded()))
        let expectedWall = max(12, Int((((width + depth) * 2 * height) / (cell * cell)).rounded()))
        let expectedCeiling = max(6, expectedFloor / 2)

        let floorPercent = min(100, Int((Float(floorCells.count) / Float(expectedFloor) * 100).rounded()))
        let wallPercent = min(100, Int((Float(wallCells.count) / Float(expectedWall) * 100).rounded()))
        let ceilingPercent = min(100, Int((Float(ceilingCells.count) / Float(expectedCeiling) * 100).rounded()))

        let walkScore = min(1, walkPathLength / 14)
        let floorScore = min(1, Float(floorPercent) / 88)
        let wallScore = min(1, Float(wallPercent) / 86)
        var overall = 0.40 * floorScore + 0.40 * wallScore + 0.20 * walkScore
        if mappingMapped { overall = min(1, overall + 0.04) }
        let overallPercent = Int((overall * 100).rounded())
        let ready = overallPercent >= Self.readyCoverage
            && floorPercent >= 78
            && wallPercent >= 74
            && walkPathLength >= 9
            && bakedTriangles >= 1800

        return RoomScanCoverage(
            triangleCount: bakedTriangles,
            rawTriangleCount: rawTriangles,
            bakedTriangleCount: bakedTriangles,
            floorPercent: floorPercent,
            wallPercent: wallPercent,
            ceilingPercent: ceilingPercent,
            overallPercent: overallPercent,
            readinessPercent: overallPercent,
            readyToSave: ready
        )
    }

    private static var coverageVoxelSafe: Float { RoomScanCache.coverageVoxel }
    private static var readyCoverage: Int { RoomScanCache.readyCoveragePercent }

    private static func coverageCell(_ p: SIMD3<Float>) -> ScanCellKey {
        let v = Self.coverageVoxelSafe
        return ScanCellKey(
            x: Int32((p.x / v).rounded(.down)),
            y: Int32((p.y / v).rounded(.down)),
            z: Int32((p.z / v).rounded(.down))
        )
    }

    private static func classifyByNormal(_ n: SIMD3<Float>) -> UInt8 {
        if n.y > 0.55 { return 2 }
        if n.y < -0.55 { return 3 }
        if abs(n.y) < 0.45 { return 1 }
        return 0
    }

    private static func weld(
        _ p: SIMD3<Float>,
        voxel: Float,
        weldIndex: inout [ScanVoxelKey: UInt32],
        positions: inout [Float]
    ) -> UInt32 {
        let key = ScanVoxelKey.from(p, voxel: voxel)
        if let existing = weldIndex[key] { return existing }
        let idx = UInt32(positions.count / 3)
        positions.append(p.x)
        positions.append(p.y)
        positions.append(p.z)
        weldIndex[key] = idx
        return idx
    }

    private static func triangleKey(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt64 {
        let x = min(a, min(b, c))
        let z = max(a, max(b, c))
        let y = a &+ b &+ c &- x &- z
        return (UInt64(x) << 42) | (UInt64(y) << 21) | UInt64(z)
    }

    private static func rebuildNormals(positions: [Float], indices: [UInt32], normals: inout [Float]) {
        let vCount = positions.count / 3
        var acc = [SIMD3<Float>](repeating: .zero, count: vCount)
        var f = 0
        let faces = indices.count / 3
        while f < faces {
            let i0 = Int(indices[f * 3])
            let i1 = Int(indices[f * 3 + 1])
            let i2 = Int(indices[f * 3 + 2])
            if i0 < vCount, i1 < vCount, i2 < vCount {
                let a = SIMD3<Float>(positions[i0 * 3], positions[i0 * 3 + 1], positions[i0 * 3 + 2])
                let b = SIMD3<Float>(positions[i1 * 3], positions[i1 * 3 + 1], positions[i1 * 3 + 2])
                let c = SIMD3<Float>(positions[i2 * 3], positions[i2 * 3 + 1], positions[i2 * 3 + 2])
                let n = simd_cross(b - a, c - a)
                acc[i0] += n
                acc[i1] += n
                acc[i2] += n
            }
            f += 1
        }
        normals.removeAll(keepingCapacity: true)
        normals.reserveCapacity(vCount * 3)
        for n in acc {
            let u = GameMath.safeNormalize(n, fallback: SIMD3<Float>(0, 1, 0))
            normals.append(u.x)
            normals.append(u.y)
            normals.append(u.z)
        }
    }

    private static func emptyChunk(like chunk: SavedMeshChunk) -> SavedMeshChunk {
        SavedMeshChunk(
            identifier: chunk.identifier,
            transform: SavedMeshChunk.flatten(matrix_identity_float4x4),
            positions: [],
            normals: [],
            indices: [],
            classifications: []
        )
    }
}
