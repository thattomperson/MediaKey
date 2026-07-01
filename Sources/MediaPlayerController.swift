//
//  MediaPlayerController.swift
//  MediaKey
//
//  Polls Apple Music and Spotify over Scripting Bridge for now-playing state
//  (track, artist, album, artwork, position) and exposes the currently active
//  player's state for the popover UI. Also issues transport commands, so the
//  popover's play/pause/next/prev buttons use the same Scripting Bridge path
//  as the hardware media keys.
//

import AppKit
import Combine
import ScriptingBridge

enum ActivePlayer {
    case music
    case spotify
}

struct NowPlaying: Equatable {
    var player: ActivePlayer
    var isPlaying: Bool
    var title: String
    var artist: String
    var album: String
    var position: Double
    var duration: Double
    var artwork: NSImage?

    static func == (lhs: NowPlaying, rhs: NowPlaying) -> Bool {
        // Excludes `artwork` (NSImage isn't reliably Equatable) — position
        // ticking every poll already forces a comparison miss during playback,
        // and artwork only changes together with title/artist/album anyway.
        lhs.player == rhs.player && lhs.isPlaying == rhs.isPlaying && lhs.title == rhs.title
            && lhs.artist == rhs.artist && lhs.album == rhs.album && lhs.position == rhs.position
            && lhs.duration == rhs.duration
    }
}

@MainActor
final class MediaPlayerController: ObservableObject {
    static let shared = MediaPlayerController()

    @Published private(set) var nowPlaying: NowPlaying?

    private var pollTimer: Timer?
    private var lastArtworkKey: String?

    private init() {}

    // MARK: Polling lifecycle

    /// Polls continuously at a slow cadence so the menu bar icon reflects
    /// play/pause state, even while the popover is closed. Call once at launch.
    func startBackgroundPolling() {
        setPollInterval(4.0)
    }

    /// Switches to a faster cadence for the now-playing card's live progress
    /// bar. Call when the popover appears.
    func startForegroundPolling() {
        setPollInterval(1.0)
    }

    /// Drops back to the slow background cadence. Call when the popover closes.
    func stopForegroundPolling() {
        setPollInterval(4.0)
    }

    private func setPollInterval(_ interval: TimeInterval) {
        refresh()
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) {
            [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: Transport

    func playPause() { withActiveApp { $0?.playpause?() } spotify: { $0?.playpause?() } }
    func next() { withActiveApp { $0?.nextTrack?() } spotify: { $0?.nextTrack?() } }
    func previous() { withActiveApp { $0?.backTrack?() } spotify: { $0?.previousTrack?() } }

    /// Runs the Music action when Music is the active/preferred player, else the
    /// Spotify action. Refreshes now-playing state right after, so the popover
    /// updates immediately instead of waiting for the next poll tick.
    private func withActiveApp(
        music musicAction: (iTunesApplication?) -> Void,
        spotify spotifyAction: (SpotifyApplication?) -> Void
    ) {
        guard let player = nowPlaying?.player ?? preferredRunningPlayer() else { return }
        switch player {
        case .music:
            musicAction(SBApplication(bundleIdentifier: musicBundleIdentifier))
        case .spotify:
            spotifyAction(SBApplication(bundleIdentifier: spotifyBundleIdentifier))
        }
        refresh()
    }

    // MARK: State refresh

    private func refresh() {
        guard let player = preferredRunningPlayer() else {
            nowPlaying = nil
            return
        }
        switch player {
        case .music:
            nowPlaying = readMusicState()
        case .spotify:
            nowPlaying = readSpotifyState()
        }
    }

    /// Which player to read/control: the prioritized app if it's running and
    /// playing or set as a fixed priority, else whichever running app is
    /// currently playing, else whichever is simply running.
    private func preferredRunningPlayer() -> ActivePlayer? {
        let musicApp = SBApplication(bundleIdentifier: musicBundleIdentifier)
        let spotifyApp = SBApplication(bundleIdentifier: spotifyBundleIdentifier)
        let music: iTunesApplication? = musicApp
        let spotify: SpotifyApplication? = spotifyApp

        let musicRunning = musicApp?.isRunning ?? false
        let spotifyRunning = spotifyApp?.isRunning ?? false

        switch Settings.priority {
        case .music where musicRunning: return .music
        case .spotify where spotifyRunning: return .spotify
        default: break
        }

        let musicPlaying = musicRunning && music?.playerState == .playing
        let spotifyPlaying = spotifyRunning && spotify?.playerState == .playing
        if musicPlaying { return .music }
        if spotifyPlaying { return .spotify }
        if musicRunning { return .music }
        if spotifyRunning { return .spotify }
        return nil
    }

    private func readMusicState() -> NowPlaying? {
        guard let app: iTunesApplication = SBApplication(bundleIdentifier: musicBundleIdentifier),
            let track = app.currentTrack
        else { return nil }

        let artworkKey = "\(track.name ?? "")|\(track.artist ?? "")"
        var artwork: NSImage?
        if artworkKey == lastArtworkKey {
            artwork = nowPlaying?.artwork
        } else {
            artwork = (track.artworks?.firstObject as? MusicArtwork)?.data
            lastArtworkKey = artworkKey
        }

        return NowPlaying(
            player: .music,
            isPlaying: app.playerState == .playing,
            title: track.name ?? "",
            artist: track.artist ?? "",
            album: track.album ?? "",
            position: app.playerPosition ?? 0,
            duration: track.duration ?? 0,
            artwork: artwork
        )
    }

    private func readSpotifyState() -> NowPlaying? {
        guard let app: SpotifyApplication = SBApplication(bundleIdentifier: spotifyBundleIdentifier),
            let track = app.currentTrack
        else { return nil }

        let artworkKey = track.artworkUrl ?? ""
        var artwork: NSImage?
        if artworkKey == lastArtworkKey {
            artwork = nowPlaying?.artwork
        } else if let urlString = track.artworkUrl, let url = URL(string: urlString) {
            lastArtworkKey = artworkKey
            // Spotify only gives us a URL, not raw bytes, so fetch it. Local
            // artwork art hosted by Spotify itself, so this is a same-process
            // trusted fetch, not arbitrary user-supplied content.
            fetchArtwork(from: url, forKey: artworkKey)
        }

        return NowPlaying(
            player: .spotify,
            isPlaying: app.playerState == .playing,
            title: track.name ?? "",
            artist: track.artist ?? "",
            album: track.album ?? "",
            position: app.playerPosition ?? 0,
            duration: Double(track.duration ?? 0) / 1000.0,
            artwork: artwork
        )
    }

    private func fetchArtwork(from url: URL, forKey key: String) {
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                let image = NSImage(data: data)
            else { return }
            await MainActor.run {
                guard self.lastArtworkKey == key else { return }
                self.nowPlaying?.artwork = image
            }
        }
    }
}
