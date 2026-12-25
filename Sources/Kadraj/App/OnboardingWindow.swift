import AppKit
import KadrajCore
import SwiftUI

@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: OnboardingView())
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "Welcome to Kadraj")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        // Accessory uygulamalarda activate() macOS 14+ tarafından görmezden gelinebilir;
        // pencerenin diğer uygulamaların önüne gelmesini garanti et.
        NSApp.activate()
        window?.orderFrontRegardless()
        window?.makeKey()
    }
}

private struct OnboardingView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Screen Recording permission required", systemImage: "viewfinder")
                .font(.title2.bold())
            Text("Kadraj needs the Screen Recording permission to take screenshots. If it is blocked on a company Mac, contact your IT team.")
                .fixedSize(horizontal: false, vertical: true)
            Text("After granting the permission, restart Kadraj.")
                .foregroundStyle(.secondary)
                .font(.callout)
            HStack {
                Button("Grant Permission") { ScreenCapturePermission.request() }
                    .keyboardShortcut(.defaultAction)
                Button("Open System Settings") {
                    NSWorkspace.shared.open(SystemSettingsLink.screenRecording)
                }
                Spacer()
                Button("Restart Kadraj") { Relauncher.relaunch() }
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}

@MainActor
enum Relauncher {
    /// Quits and starts the app again only after this process has exited: two instances would
    /// compete for the exclusive global shortcuts. `onCancel` runs if the user cancels quitting.
    static func relaunch(onCancel: @escaping @MainActor () -> Void = {}) {
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                            Bundle.main.bundleURL.path]
        do { try waiter.run() } catch {
            NSLog("Kadraj: relaunch failed: \(error.localizedDescription)")
            return onCancel()
        }
        // Not from a main-queue job (such as a Task): while quitting waits for a video to be
        // finished it runs a nested run loop, in which the busy main queue would never advance.
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated {
                NSApp.terminate(nil)
                // Only reached if quitting was cancelled; don't reopen the app at some later quit.
                kill(waiter.processIdentifier, SIGKILL)
                onCancel()
            }
        }
    }
}
