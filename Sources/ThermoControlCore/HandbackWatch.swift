import Foundation

struct HandbackWatch {
    enum Action: Equatable { case wait, check, expired }

    private let deadline: TimeInterval
    private var nextCheck: TimeInterval

    init(now: TimeInterval) {
        deadline = now + 10
        nextCheck = now
    }

    func isExpired(now: TimeInterval) -> Bool { now >= deadline }

    mutating func poll(now: TimeInterval) -> Action {
        if isExpired(now: now) { return .expired }
        guard now >= nextCheck else { return .wait }
        nextCheck = now + 1
        return .check
    }
}
