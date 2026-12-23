import Foundation

/// A repeating main-thread timer that lets macOS group its wake-ups with others.
@MainActor final class Heartbeat {
    private var timer: (any DispatchSourceTimer)?

    func start(every interval: TimeInterval, leeway: TimeInterval, _ beat: @escaping @MainActor () -> Void) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(Int(leeway * 1000)))
        timer.setEventHandler { MainActor.assumeIsolated(beat) }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }
}
