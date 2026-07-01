import SwiftUI

@main
struct MediaKeyApp: App {
    @StateObject private var menuState = MenuBarState()
    @StateObject private var player = MediaPlayerController.shared

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
        } label: {
            Image(systemName: menuBarIconName)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIconName: String {
        guard let nowPlaying = player.nowPlaying else { return "playpause.fill" }
        return nowPlaying.isPlaying ? "pause.fill" : "play.fill"
    }
}

/// Starts the media key event tap and background now-playing polling on
/// launch. Replaces the old AppDelegate's launch wiring.
@MainActor
final class MenuBarState: ObservableObject {
    init() {
        // MenuBarExtra apps are accessory by default, but set it explicitly so
        // there's no Dock icon regardless of how the bundle is launched.
        NSApp.setActivationPolicy(.accessory)

        MediaKeyController.shared.start()
        MediaPlayerController.shared.startBackgroundPolling()
    }
}
