import SwiftUI
import OtoniCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Closing the window keeps C3 running in the menu bar so your phone can still connect.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillFinishLaunching(_ notification: Notification) {
        Art.prewarm()
    }
}

/// Decides which window opens at launch.
enum LaunchPlan {
    private static let env = ProcessInfo.processInfo.environment
    private static let completed = UserDefaults.standard.bool(forKey: "onboardingComplete")
    private static let permitted = Permissions.screenRecording && Permissions.accessibility
    /// Same cache AccountStore uses: an approved account within the 14-day offline grace.
    private static let approved: Bool = {
        guard AccountStore.isRequired else { return true }
        guard let at = UserDefaults.standard.object(forKey: "accountApprovedAt") as? Date, at <= Date() else { return false }
        return Date().timeIntervalSince(at) < 14 * 86_400
    }()

    /// Debug: OTONI_ONBOARDING_STEP=<0-2> starts onboarding at that step (implies OTONI_SHOW_ONBOARDING).
    /// When both grants are already present, skip the permissions page.
    static let onboardingStep = Int(env["OTONI_ONBOARDING_STEP"] ?? "") ?? (permitted ? OnboardingStep.connect.rawValue : OnboardingStep.access.rawValue)

    /// Home reports missing permissions after setup. Show onboarding on first launch,
    /// or always with OTONI_SHOW_ONBOARDING=1.
    static let showOnboarding: Bool =
        env["OTONI_SHOW_ONBOARDING"] != nil || env["OTONI_ONBOARDING_STEP"] != nil || !completed || !approved

    /// Debug: OTONI_SHOW_MAIN=1 also opens the main window.
    static let showMain: Bool = !showOnboarding || env["OTONI_SHOW_MAIN"] != nil
}

@main
struct C3HostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var host = HostController()

    var body: some Scene {
        Window("C3 Setup", id: "onboarding") {
            Gated {
                OnboardingView(initialStep: LaunchPlan.onboardingStep)
                    .environmentObject(host)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultWindowPlacement { _, _ in WindowPlacement(.center) }
        .defaultLaunchBehavior(LaunchPlan.showOnboarding ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Window("C3", id: "main") {
            Gated {
                MainView()
                    .environmentObject(host)
            }
        }
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 780, height: 540)
        .defaultWindowPlacement { _, _ in WindowPlacement(.center) }
        .defaultLaunchBehavior(LaunchPlan.showMain ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Window("C3 Account", id: "account") {
            C3AccountView().frame(width: 380, height: 380)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // Standard macOS menu, with the C3 logo as a template icon.
        MenuBarExtra {
            MenuBarMenu().environmentObject(host)
        } label: {
            Image(nsImage: host.connectedDevice == nil ? MenuBarIcon.idle : MenuBarIcon.connected)
        }
        .menuBarExtraStyle(.menu)
    }
}
