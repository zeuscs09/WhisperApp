import Foundation

/// Fixed-size ring of the most recent microphone levels, oldest → newest.
///
/// The Swift counterpart of Android's `LevelHistory` (brief 06), kept as a plain struct
/// so the waveform can be rendered from a value and the rules are easy to reason about:
///
/// - a fresh history is empty;
/// - once full, each push overwrites the oldest level, so the bars scroll left;
/// - `resize` (the view calls it when the width changes) keeps the **newest** levels.
struct LevelHistory: Equatable {
    private(set) var capacity: Int
    private var storage: [Float]
    private var next = 0
    /// How many levels have been written; saturates at `capacity`. Needed because
    /// `next` alone cannot tell "empty" from "exactly full".
    private var filled = 0

    init(capacity: Int = 32) {
        self.capacity = max(1, capacity)
        self.storage = Array(repeating: 0, count: self.capacity)
    }

    /// How many levels are held (never more than `capacity`).
    var count: Int {
        min(filled, capacity)
    }

    /// Oldest → newest, length `count`.
    var values: [Float] {
        guard count > 0 else { return [] }
        let start = filled < capacity ? 0 : next
        return (0..<count).map { storage[(start + $0) % capacity] }
    }

    mutating func push(_ level: Float) {
        let clamped = level.isFinite ? min(max(level, 0), 1) : 0
        storage[next] = clamped
        next = (next + 1) % capacity
        if filled < capacity {
            filled += 1
        }
    }

    /// Changes the capacity, keeping the newest levels. A no-op when unchanged.
    mutating func resize(newCapacity: Int) {
        let target = max(1, newCapacity)
        guard target != capacity else { return }

        let kept = values.suffix(target)
        storage = Array(repeating: 0, count: target)
        capacity = target
        for (index, level) in kept.enumerated() {
            storage[index] = level
        }
        filled = kept.count
        next = filled == capacity ? 0 : filled
    }

    mutating func clear() {
        storage = Array(repeating: 0, count: capacity)
        next = 0
        filled = 0
    }
}
