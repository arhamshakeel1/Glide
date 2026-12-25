import AppKit
import GlideCore

/// The only place that can make the trackpad tap, through Apple's documented feedback manager. macOS chooses the device,
/// follows the owner's own settings, and offers neither a strength nor a way to ask whether it is supported.
public final class HapticOutput: TickOutput, @unchecked Sendable {
    private let lock = NSLock(); private var round = 0
    static let echo = 0.045
    public init() {}
    private func now(_ mine: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return mine == round }
    public func play(_ t: Tick, _ l: HapticLevel) {
        guard l != .off else { return }
        lock.lock(); let mine = round; lock.unlock()
        for delay in l == .strong ? [0, Self.echo] : [0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.now(mine) else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(t == .end || l == .light ? .alignment : .levelChange, performanceTime: .now)
            }
        }
    }
    public func cancel() { lock.lock(); round &+= 1; lock.unlock() }
}
