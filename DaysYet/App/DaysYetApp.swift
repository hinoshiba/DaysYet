import SwiftUI
import UIKit

#if DEBUG && targetEnvironment(simulator)
/// Hosted unit tests need a connected scene, but starting the regular app
/// would also open the shared profile and widget store.
/// UI tests launch the regular app in a separate process.
@main
@MainActor
enum SimulatorEntry {
    static func main() {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil {
            UnitTestHost.main()
        } else {
            DaysYetApp.main()
        }
    }
}

@MainActor
struct UnitTestHost: App {
    private(set) static var started = false

    init() {
        Self.started = true
    }

    var body: some Scene {
        WindowGroup { Color.clear }
    }
}
#endif

#if !DEBUG || !targetEnvironment(simulator)
@main
#endif
struct DaysYetApp: App {
    @UIApplicationDelegateAdaptor(ProfileSnapshotPrivacy.self) private var privacy
    @StateObject private var store = ProfileStore()

    var body: some Scene {
        WindowGroup {
            Group {
                if store.needsRecovery {
                    ProfileRecoveryView(store: store)
                } else {
                    RootView().environmentObject(store)
                }
            }
            .tint(.accentColor)
        }
    }
}

/// Cover a live app-switcher gesture as well as the background snapshot.
/// A window-level cover includes presented editors without dismissing them.
/// Temporary system interruptions use the same per-scene restoration path.
@MainActor
final class ProfileSnapshotPrivacy: NSObject, UIApplicationDelegate {
    private final class Cover: UILabel {}

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(hideContents),
                           name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(hideContents),
                           name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(didActivate),
                           name: UIScene.didActivateNotification, object: nil)
    }

    @objc private func hideContents(_ note: Notification) {
        guard let scene = note.object as? UIWindowScene else { return }
        Self.cover(scene.windows)
    }

    @objc private func didActivate(_ note: Notification) {
        guard let scene = note.object as? UIWindowScene else { return }
        Self.restore(scene.windows)
    }

    static func cover(_ windows: [UIWindow]) {
        for window in windows where window.windowLevel == .normal && !window.isHidden {
            let cover = (window.subviews.first { $0 is Cover } as? Cover) ?? Cover()
            cover.text = "DaysYet"
            cover.font = .preferredFont(forTextStyle: .headline)
            cover.textAlignment = .center
            cover.textColor = .label
            cover.isUserInteractionEnabled = false
            cover.accessibilityElementsHidden = true
            cover.backgroundColor = .systemBackground
            cover.frame = window.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(cover)
        }
    }

    static func restore(_ windows: [UIWindow]) {
        for window in windows {
            for cover in window.subviews where cover is Cover {
                cover.removeFromSuperview()
            }
        }
    }
}
