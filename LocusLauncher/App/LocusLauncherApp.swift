import SwiftUI

@main
struct LocusLauncherApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var isMenuBarIconInserted = true

    var body: some Scene {
        // Without an isInserted binding, SwiftUI quits a menu-bar-only app when the user Cmd-drags
        // its icon out of the menu bar. The launcher is used through its hot key, so it should
        // keep running.
        MenuBarExtra(isInserted: $isMenuBarIconInserted) {
            MenuBarMenu(
                launcherPanel: appDelegate.launcherPanel,
                settings: appDelegate.settings,
                appShortcutsWindow: appDelegate.appShortcutsWindow,
                hiddenAppsWindow: appDelegate.hiddenAppsWindow,
                firstRunWindow: appDelegate.firstRunWindow,
                updates: appDelegate.updates
            )
        } label: {
            Image(nsImage: MenuBarIcon.image(badged: appDelegate.updates.waitingUpdateVersion != nil))
        }
    }
}
