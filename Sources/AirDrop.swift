import AppKit

/// Sends files with macOS's own AirDrop window.
final class AirDrop: NSObject, ObservableObject, NSSharingServiceDelegate {
    /// A short message when AirDrop can't be used, cleared after a few seconds.
    @Published private(set) var problem: String?

    private var service: NSSharingService?
    private var previousApp: NSRunningApplication?

    func send(_ urls: [URL]) {
        guard let new = NSSharingService(named: .sendViaAirDrop), new.canPerform(withItems: urls) else {
            problem = "AirDrop isn't available"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.problem = nil }
            return
        }
        // macOS brings NeoIsland to the front to show the AirDrop window. Remember who to hand back to.
        let front = NSWorkspace.shared.frontmostApplication
        if front != .current { previousApp = front }
        service = new
        new.delegate = self
        new.perform(withItems: urls)
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { finish() }
    /// Also called when the user cancels.
    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) { finish() }

    private func finish() {
        service = nil
        if NSApp.isActive, let previousApp {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate(from: .current)
        }
        previousApp = nil
    }
}
