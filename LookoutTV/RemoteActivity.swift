import SwiftUI
import UIKit

extension EnvironmentValues {
    /// The remote has been idle: the settings button and the ring around the
    /// focused camera are faded out. Both keep focus, so the next press still
    /// has somewhere to land.
    @Entry var controlsHidden = false
}

/// Fades the board's controls once the remote has been left alone, and brings
/// them back on the next press.
@Observable
final class RemoteActivity {
    private(set) var controlsHidden = false
    /// Changes with every use of the remote; the countdown restarts with it.
    private(set) var lastUse = Date.now
    /// The press under way is the one that brought the controls back, so it
    /// must not also open whatever has focus.
    private(set) var pressOnlyWoke = false
    @ObservationIgnored private var touchWokeAt: Date?

    /// A thumb touches the remote just before it clicks. A click this soon
    /// after a touch brought the controls back is part of the same gesture.
    private static let touchLead: TimeInterval = 0.5

    /// `-LookoutDemoIdleDelay 3` shortens the minute, to try this in demo mode.
    private static let idleDelay: Double = {
        let args = CommandLine.arguments
        if LookoutStore.isDemo, let i = args.firstIndex(of: "-LookoutDemoIdleDelay"), i + 1 < args.count,
           let delay = Double(args[i + 1]), delay > 0 {
            return delay
        }
        return 60
    }()

    func pressBegan() {
        let wokeByTouch = touchWokeAt.map { Date.now.timeIntervalSince($0) < Self.touchLead } ?? false
        pressOnlyWoke = controlsHidden || wokeByTouch
        touchWokeAt = nil
        wake()
    }

    func touchBegan() {
        if controlsHidden { touchWokeAt = .now }
        wake()
    }

    func wake() {
        controlsHidden = false
        lastUse = .now
    }

    /// The board was covered or came back on top: start afresh, so nothing
    /// carries over from Settings, a camera or sleep. Not part of `wake()`,
    /// because `pressBegan()` sets `pressOnlyWoke` just before calling it.
    func reset() {
        controlsHidden = false
        pressOnlyWoke = false
        touchWokeAt = nil
        lastUse = .now
    }

    func hideWhenIdle() async {
        try? await Task.sleep(for: .seconds(Self.idleDelay))
        guard !Task.isCancelled else { return }
        controlsHidden = true
    }
}

/// Watches every press and touch of the remote in the window without taking
/// part in them: focus and buttons work as if it were not there.
struct RemoteActivityObserver: UIViewRepresentable {
    let activity: RemoteActivity

    func makeUIView(context: Context) -> WindowView { WindowView(activity: activity) }
    func updateUIView(_ view: WindowView, context: Context) {}

    final class WindowView: UIView {
        private let recognizer: Recognizer

        init(activity: RemoteActivity) {
            recognizer = Recognizer(activity: activity)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            recognizer.view?.removeGestureRecognizer(recognizer)
            newWindow?.addGestureRecognizer(recognizer)
        }
    }

    /// Fails as soon as it has seen a press, which leaves the press to
    /// everyone else.
    final class Recognizer: UIGestureRecognizer {
        private let activity: RemoteActivity

        init(activity: RemoteActivity) {
            self.activity = activity
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            allowedPressTypes = [UIPress.PressType.upArrow, .downArrow, .leftArrow, .rightArrow,
                                 .select, .menu, .playPause].map { NSNumber(value: $0.rawValue) }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            activity.pressBegan()
            state = .failed
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            activity.touchBegan()
            state = .failed
        }
    }
}
