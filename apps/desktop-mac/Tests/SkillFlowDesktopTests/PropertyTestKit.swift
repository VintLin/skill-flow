import Foundation

/// Deterministic SplitMix64 PRNG for fast, zero-dependency Swift property-based tests.
struct PropertyRNG {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(nextUInt64() % span)
    }

    mutating func nextBool() -> Bool {
        (nextUInt64() & 1) == 1
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[Int(nextUInt64() % UInt64(items.count))]
    }

    mutating func string(length range: ClosedRange<Int>, alphabet: [Character]) -> String {
        let len = nextInt(in: range)
        var out = ""
        out.reserveCapacity(len)
        for _ in 0..<len {
            out.append(pick(alphabet))
        }
        return out
    }
}
