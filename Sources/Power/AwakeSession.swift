import Foundation

struct AwakeSession: Equatable {
    let duration: AwakeDuration
    let startTime: TimeInterval

    var deadline: TimeInterval? {
        guard let seconds = duration.seconds else { return nil }
        return startTime + seconds
    }

    func isActive(at time: TimeInterval) -> Bool {
        !isExpired(at: time)
    }

    func isExpired(at time: TimeInterval) -> Bool {
        guard let deadline else { return false }
        return time >= deadline
    }

    func remainingTime(at time: TimeInterval) -> TimeInterval? {
        guard let deadline else { return nil }
        return max(0, deadline - time)
    }

    func remainingLabel(at time: TimeInterval) -> String {
        guard let remaining = remainingTime(at: time) else {
            return "Indefinitely"
        }

        if remaining <= 0 {
            return "Expired"
        }

        let totalSeconds = Int(ceil(remaining))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60

        if hours > 0, minutes > 0 {
            return "\(hours)h \(minutes)m remaining"
        }
        if hours > 0 {
            return "\(hours)h remaining"
        }
        if totalSeconds >= 60 {
            let roundedMinutes = Int(ceil(Double(totalSeconds) / 60.0))
            return "\(max(1, roundedMinutes))m remaining"
        }
        return "\(totalSeconds)s remaining"
    }
}
