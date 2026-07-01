//
//  MediaApplications.swift
//  MediaKey
//
//  Scripting Bridge interfaces for the players we control: Apple Music and
//  Spotify. These mirror the subset of each app's generated scripting headers
//  that MediaKey uses — transport commands plus now-playing state.
//
//  Declaring the commands and properties as `@objc optional` lets Scripting
//  Bridge forward them to the target application at runtime; if a given app
//  does not implement a member the optional call/read simply returns nil/no-ops.
//

import AppKit
import ScriptingBridge

// MARK: - Player state

/// Apple Music's and Spotify's `player state` properties both use these
/// AppleScript OSType constants, packed as `Int` the way Scripting Bridge
/// returns them. Declaration-order raw values (0, 1, 2...) do NOT match what
/// the bridge actually sends for enum properties — it sends the real OSType.
@objc enum MediaPlayerState: Int {
    case stopped = 0x6B_50_53_53  // 'kPSS'
    case playing = 0x6B_50_53_50  // 'kPSP'
    case paused = 0x6B_50_53_70  // 'kPSp'
    case fastForwarding = 0x6B_50_53_46  // 'kPSF'
    case rewinding = 0x6B_50_53_52  // 'kPSR'
}

// MARK: - Apple Music (formerly iTunes)

@objc protocol MusicTrack {
    @objc optional var name: String { get }
    @objc optional var artist: String { get }
    @objc optional var album: String { get }
    @objc optional var duration: Double { get }
    // Raw artwork image data for the current track's primary artwork, when present.
    @objc optional var artworks: SBElementArray { get }
}

@objc protocol MusicArtwork {
    @objc optional var data: NSImage { get }
}

@objc protocol iTunesApplication {
    @objc optional func playpause()
    @objc optional func nextTrack()
    @objc optional func backTrack()
    @objc optional func fastForward()
    @objc optional func rewind()
    @objc optional func resume()

    @objc optional var playerState: MediaPlayerState { get }
    @objc optional var playerPosition: Double { get set }
    @objc optional var currentTrack: MusicTrack { get }
}

// MARK: - Spotify

@objc protocol SpotifyTrack {
    @objc optional var name: String { get }
    @objc optional var artist: String { get }
    @objc optional var album: String { get }
    @objc optional var duration: Int { get }
    // A URL string pointing at the track's artwork; Spotify doesn't expose raw
    // artwork bytes over Scripting Bridge, unlike Music.
    @objc optional var artworkUrl: String { get }
}

@objc protocol SpotifyApplication {
    @objc optional func playpause()
    @objc optional func nextTrack()
    @objc optional func previousTrack()

    @objc optional var playerState: MediaPlayerState { get }
    @objc optional var playerPosition: Double { get set }
    @objc optional var currentTrack: SpotifyTrack { get }
}

// Scripting Bridge dynamically forwards these selectors, so an empty
// conformance is all that is required. `isRunning` is provided by SBApplication.
extension SBApplication: iTunesApplication, SpotifyApplication {}
extension SBObject: MusicTrack, MusicArtwork, SpotifyTrack {}
