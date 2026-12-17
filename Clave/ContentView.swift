import SwiftUI

struct ContentView: View {
    @State private var appState = AppState()

    var body: some View {
        Group {
            if appState.isKeyImported {
                MainTabView()
            } else {
                OnboardingView()
            }
        }
        .environment(appState)
        // Night Vault is a dark look throughout.
        .preferredColorScheme(.dark)
        .tint(NV.periwinkle)
        .onAppear {
            appState.loadState()
            #if DEBUG
            FipsTestHooks.run(appState)
            if let still = ProcessInfo.processInfo.environment["MESHIGN_STILL"] {
                appState.selectedTab = still.hasPrefix("connect") ? .connect
                    : still.hasPrefix("mesh") ? .mesh
                    : still.hasPrefix("home") || still.hasPrefix("account") ? .home : .settings
                // `account…` stills open the current account's page from Home.
                if still.hasPrefix("account") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        appState.pendingDetailPubkey = appState.currentAccount?.pubkeyHex
                    }
                }
            }
            #endif
        }
    }
}
