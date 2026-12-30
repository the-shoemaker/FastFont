import Foundation

public struct ActivationClaimSet: Codable, Equatable, Sendable {
    private(set) public var claimsByOwner: [String: Set<String>]
    private(set) public var pausedSnapshots: [String: Set<String>]

    public init(claimsByOwner: [String: Set<String>] = [:], pausedSnapshots: [String: Set<String>] = [:]) {
        self.claimsByOwner = claimsByOwner
        self.pausedSnapshots = pausedSnapshots
    }

    public var effectivelyActiveFaceIDs: Set<String> {
        claimsByOwner.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    public mutating func activate(owner: String, faces: Set<String>) {
        claimsByOwner[owner] = faces
        pausedSnapshots.removeValue(forKey: owner)
    }

    public mutating func add(owner: String, faces: Set<String>) {
        claimsByOwner[owner, default: []].formUnion(faces)
        pausedSnapshots.removeValue(forKey: owner)
    }

    public mutating func remove(owner: String) {
        claimsByOwner.removeValue(forKey: owner)
        pausedSnapshots.removeValue(forKey: owner)
    }

    public mutating func subtract(owner: String, faces: Set<String>) {
        claimsByOwner[owner]?.subtract(faces)
        pausedSnapshots[owner]?.subtract(faces)
        if claimsByOwner[owner]?.isEmpty == true { claimsByOwner.removeValue(forKey: owner) }
        if pausedSnapshots[owner]?.isEmpty == true { pausedSnapshots.removeValue(forKey: owner) }
    }

    public func activeFaces(owner: String) -> Set<String>? { claimsByOwner[owner] }
    public func pausedFaces(owner: String) -> Set<String>? { pausedSnapshots[owner] }
    public func owners(claiming face: String) -> [String] {
        claimsByOwner.compactMap { $0.value.contains(face) ? $0.key : nil }.sorted()
    }

    @discardableResult
    public mutating func pause(owner: String) -> Set<String> {
        let snapshot = claimsByOwner.removeValue(forKey: owner) ?? []
        pausedSnapshots[owner] = snapshot
        return snapshot
    }

    @discardableResult
    public mutating func restore(owner: String, validFaces: Set<String>) -> Set<String> {
        let restored = (pausedSnapshots.removeValue(forKey: owner) ?? []).intersection(validFaces)
        claimsByOwner[owner] = restored
        return restored
    }

    public mutating func deactivateEverywhere(faces: Set<String>) {
        for owner in Array(claimsByOwner.keys) {
            claimsByOwner[owner]?.subtract(faces)
            if claimsByOwner[owner]?.isEmpty == true { claimsByOwner.removeValue(forKey: owner) }
        }
        for owner in Array(pausedSnapshots.keys) {
            pausedSnapshots[owner]?.subtract(faces)
            if pausedSnapshots[owner]?.isEmpty == true { pausedSnapshots.removeValue(forKey: owner) }
        }
    }

    /// New files took the place of old ones: whoever had one of them switched on now has the new ones.
    public mutating func replace(_ old: Set<String>, with new: Set<String>) {
        for (owner, faces) in claimsByOwner where !faces.isDisjoint(with: old) {
            claimsByOwner[owner] = nil
            if owner.hasPrefix("face:") { for id in new { claimsByOwner["face:" + id] = [id] } } else { claimsByOwner[owner] = faces.subtracting(old).union(new) }
        }
        for (owner, faces) in pausedSnapshots where !faces.isDisjoint(with: old) { pausedSnapshots[owner] = faces.subtracting(old).union(new) }
    }

    /// Fonts that were moved or renamed go on under their new id.
    public mutating func rename(_ ids: [String: String]) {
        func renamed(_ groups: [String: Set<String>]) -> [String: Set<String>] {
            var result: [String: Set<String>] = [:]
            for (owner, faces) in groups {
                let to = owner.hasPrefix("face:") ? ids[String(owner.dropFirst(5))].map { "face:" + $0 } ?? owner : owner
                result[to, default: []].formUnion(faces.map { ids[$0] ?? $0 })
            }
            return result
        }
        guard !ids.isEmpty else { return }
        claimsByOwner = renamed(claimsByOwner); pausedSnapshots = renamed(pausedSnapshots)
    }
}
