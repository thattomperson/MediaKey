//
//  MediaKeyController.swift
//  MediaKey
//
//  Intercepts the system-defined media key events with a CGEventTap and
//  forwards them to Apple Music and/or Spotify over Scripting Bridge.
//
//  Ported from quentinlesceller/macmediakeyforwarder's AppDelegate.swift, with
//  the event-tap/permission logic split out from the (here SwiftUI-driven) menu.
//

@preconcurrency import ApplicationServices
@preconcurrency import Cocoa
import ScriptingBridge

extension Notification.Name {
    static let mediaKeyForwarded = Notification.Name("mediaKeyForwarded")
}

enum KeyHoldState {
    case none
    case waiting
    case holding
}

// MARK: - Media key constants

// Media key codes from <IOKit/hidsystem/ev_keymap.h>.
private let NX_KEYTYPE_PLAY = 16
private let NX_KEYTYPE_NEXT = 17
private let NX_KEYTYPE_PREVIOUS = 18
private let NX_KEYTYPE_FAST = 19
private let NX_KEYTYPE_REWIND = 20

// NX_SYSDEFINED system-defined event type. It has no named CGEventType case,
// so we compare against the raw value (14) directly.
private let kSystemDefinedEventTypeRawValue: UInt32 = 14

// CGEventTapCallBack must be a C function pointer and therefore cannot capture
// context; the MediaKeyController instance is threaded through `refcon`. The
// tap's run loop source is only ever added to the main run loop (see
// startEventSession), so this always actually runs on the main thread —
// `assumeIsolated` documents and enforces that rather than making the whole
// signature `@MainActor`, which a C function pointer can't be.
private func tapEventCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let refconValue = UInt(bitPattern: refcon)
    return MainActor.assumeIsolated {
        let pointer = UnsafeMutableRawPointer(bitPattern: refconValue)!
        let controller = Unmanaged<MediaKeyController>.fromOpaque(pointer).takeUnretainedValue()
        return controller.handle(type: type, event: event)
    }
}

/// The bundle identifier for the local "iTunes" player (Music on 10.15+).
let musicBundleIdentifier = "com.apple.music"
let spotifyBundleIdentifier = "com.spotify.client"

@MainActor
final class MediaKeyController {
    static let shared = MediaKeyController()

    private var keyHoldState: KeyHoldState = .none
    private var eventPort: CFMachPort?
    private var eventPortSource: CFRunLoopSource?
    private var accessibilityPollTimer: Timer?

    private init() {}

    // MARK: Public

    /// Starts the event tap, requesting Accessibility permission first if needed.
    func start() {
        if !startEventTap() {
            requestAccessibilityPermission()
        }
    }

    var isAccessibilityGranted: Bool {
        eventPort != nil
    }

    // MARK: - Event tap & permissions

    /// Creates the media-key event tap and starts the session. Returns false if
    /// the tap could not be created, which normally means Accessibility access
    /// has not been granted yet.
    @discardableResult
    private func startEventTap() -> Bool {
        let mask = CGEventMask(1) << CGEventMask(kSystemDefinedEventTypeRawValue)
        eventPort = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: tapEventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let eventPort else { return false }
        eventPortSource = CFMachPortCreateRunLoopSource(kCFAllocatorSystemDefault, eventPort, 0)
        startEventSession()
        return true
    }

    /// Triggers the standard macOS Accessibility prompt (which offers an "Open
    /// System Settings" button) and then polls until the permission is granted,
    /// starting the event tap as soon as it succeeds. No relaunch required.
    private func requestAccessibilityPermission() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)

        accessibilityPollTimer?.invalidate()
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) {
            [weak self] timer in
            // Timer's block runs on the run loop it was scheduled on, which is
            // always the main run loop here, so this is safe to hop synchronously.
            // Only `self` (Sendable-checked via `assumeIsolated`) is touched
            // inside; `timer` is only ever invalidated from this nonisolated
            // scope, which the Timer API is documented as safe to call from.
            guard let self else {
                timer.invalidate()
                return
            }
            let granted = MainActor.assumeIsolated { self.startEventTap() }
            if granted {
                timer.invalidate()
                MainActor.assumeIsolated { self.accessibilityPollTimer = nil }
            }
        }
    }

    // MARK: - Event session

    func startEventSession() {
        guard let eventPortSource else { return }
        // Add the tap source to the AppKit main run loop; there is no separate
        // CFRunLoopRun() to call since SwiftUI's App already runs one.
        if Settings.pauseState != .paused
            && !CFRunLoopContainsSource(CFRunLoopGetCurrent(), eventPortSource, .commonModes)
        {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), eventPortSource, .commonModes)
        }
    }

    func stopEventSession() {
        guard let eventPortSource else { return }
        if CFRunLoopContainsSource(CFRunLoopGetCurrent(), eventPortSource, .commonModes) {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), eventPortSource, .commonModes)
        }
    }

    // MARK: - Event handling

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout {
            if let eventPort { CGEvent.tapEnable(tap: eventPort, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if type == .tapDisabledByUserInput {
            return Unmanaged.passUnretained(event)
        }

        if type.rawValue != kSystemDefinedEventTypeRawValue {
            return Unmanaged.passUnretained(event)
        }

        guard let nsEvent = NSEvent(cgEvent: event) else {
            return Unmanaged.passUnretained(event)
        }

        if nsEvent.subtype.rawValue != 8 {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = Int((nsEvent.data1 & 0xFFFF0000) >> 16)

        guard
            keyCode == NX_KEYTYPE_PLAY || keyCode == NX_KEYTYPE_FAST
                || keyCode == NX_KEYTYPE_REWIND || keyCode == NX_KEYTYPE_PREVIOUS
                || keyCode == NX_KEYTYPE_NEXT
        else {
            return Unmanaged.passUnretained(event)
        }

        if Settings.pauseState == .paused {
            return Unmanaged.passUnretained(event)
        }

        let musicApp = SBApplication(bundleIdentifier: musicBundleIdentifier)
        let spotifyApp = SBApplication(bundleIdentifier: spotifyBundleIdentifier)
        let music: iTunesApplication? = musicApp
        let spotify: SpotifyApplication? = spotifyApp

        let musicRunning = musicApp?.isRunning ?? false
        let spotifyRunning = spotifyApp?.isRunning ?? false

        if Settings.pauseState == .automatic, !spotifyRunning, !musicRunning {
            return Unmanaged.passUnretained(event)
        }

        let keyFlags = nsEvent.data1 & 0x0000_FFFF
        let keyIsPressed = ((keyFlags & 0xFF00) >> 8) == 0xA

        if keyIsPressed {
            handleKeyDown(keyCode: keyCode, music: music, spotify: spotify, musicRunning: musicRunning, spotifyRunning: spotifyRunning)
        } else {
            handleKeyUp(keyCode: keyCode, music: music)
        }

        NotificationCenter.default.post(name: .mediaKeyForwarded, object: nil)

        // Stop propagation.
        return nil
    }

    private func handleKeyDown(
        keyCode: Int, music: iTunesApplication?, spotify: SpotifyApplication?,
        musicRunning: Bool, spotifyRunning: Bool
    ) {
        switch Settings.priority {
        case .music:
            switch keyCode {
            case NX_KEYTYPE_PLAY:
                music?.playpause?()
            default:
                if keyHoldState == .none {
                    keyHoldState = .waiting
                } else if keyHoldState == .waiting {
                    keyHoldState = .holding
                    switch keyCode {
                    case NX_KEYTYPE_NEXT, NX_KEYTYPE_FAST:
                        music?.fastForward?()
                    case NX_KEYTYPE_PREVIOUS, NX_KEYTYPE_REWIND:
                        music?.rewind?()
                    default:
                        break
                    }
                }
            }
        case .spotify:
            switch keyCode {
            case NX_KEYTYPE_PLAY:
                spotify?.playpause?()
            case NX_KEYTYPE_NEXT, NX_KEYTYPE_FAST:
                spotify?.nextTrack?()
            case NX_KEYTYPE_PREVIOUS, NX_KEYTYPE_REWIND:
                spotify?.previousTrack?()
            default:
                break
            }
        case .none:
            switch keyCode {
            case NX_KEYTYPE_PLAY:
                if spotifyRunning { spotify?.playpause?() }
                if musicRunning { music?.playpause?() }
            case NX_KEYTYPE_NEXT, NX_KEYTYPE_FAST:
                if spotifyRunning { spotify?.nextTrack?() }
                if musicRunning { music?.nextTrack?() }
            case NX_KEYTYPE_PREVIOUS, NX_KEYTYPE_REWIND:
                if spotifyRunning { spotify?.previousTrack?() }
                if musicRunning { music?.backTrack?() }
            default:
                break
            }
        }
    }

    private func handleKeyUp(keyCode: Int, music: iTunesApplication?) {
        switch keyHoldState {
        case .waiting:
            if Settings.priority == .music {
                switch keyCode {
                case NX_KEYTYPE_NEXT, NX_KEYTYPE_FAST:
                    music?.nextTrack?()
                case NX_KEYTYPE_PREVIOUS, NX_KEYTYPE_REWIND:
                    music?.backTrack?()
                default:
                    break
                }
            }
        case .holding:
            // Stop fast forwarding / rewinding.
            if Settings.priority == .music {
                music?.resume?()
            }
        case .none:
            break
        }
        keyHoldState = .none
    }
}
