import Foundation
import UserNotifications

struct HubTimer: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let totalSeconds: Int
    let endDate: Date

    var remainingSeconds: Int {
        max(0, Int(ceil(endDate.timeIntervalSinceNow)))
    }

    var formattedRemaining: String {
        let rem = remainingSeconds
        let hours = rem / 3600
        let mins = (rem % 3600) / 60
        let secs = rem % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}

@MainActor
final class TimerManager: ObservableObject {
    @Published private(set) var activeTimers: [HubTimer] = []
    @Published private(set) var tick: Int = 0

    private var ticker: Timer?
    var onTimerFired: ((HubTimer) -> Void)?

    init() {
        startTicker()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func addTimer(seconds: Int, label: String) -> HubTimer {
        let clamped = max(1, seconds)
        let title = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Timer" : label
        let timer = HubTimer(
            label: title,
            totalSeconds: clamped,
            endDate: Date().addingTimeInterval(TimeInterval(clamped))
        )
        activeTimers.append(timer)
        scheduleNotification(for: timer)
        return timer
    }

    func cancelTimer(id: UUID) {
        activeTimers.removeAll { $0.id == id }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }

    func cancelAllTimers() -> Int {
        let count = activeTimers.count
        let ids = activeTimers.map { $0.id.uuidString }
        activeTimers.removeAll()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        return count
    }

    private func startTicker() {
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.tick &+= 1
                let finished = self.activeTimers.filter { $0.remainingSeconds <= 0 }
                if !finished.isEmpty {
                    self.activeTimers.removeAll { $0.remainingSeconds <= 0 }
                    for timer in finished {
                        self.onTimerFired?(timer)
                    }
                }
            }
        }
    }

    private func scheduleNotification(for timer: HubTimer) {
        let content = UNMutableNotificationContent()
        content.title = "JBL Smart Hub"
        content.body = "Tempo esgotado: \(timer.label)"
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: TimeInterval(timer.totalSeconds),
            repeats: false
        )
        let request = UNNotificationRequest(identifier: timer.id.uuidString, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }
}
