import Foundation

enum MediaKeysPriority: Int {
    /// No priority — forward to Music and Spotify if both are open.
    case none = 0
    case music = 1
    case spotify = 2
}

extension MediaKeysPriority: RawRepresentable {}

enum PauseState: Int {
    case none = 0
    case paused = 1
    /// Pause forwarding automatically when neither Music nor Spotify is running.
    case automatic = 2
}

extension PauseState: RawRepresentable {}

/// Backing store for app preferences.
///
/// `@AppStorage` and these accessors both read/write `UserDefaults.standard`
/// under the same keys, so SwiftUI views can use `@AppStorage` for live,
/// auto-persisting bindings while non-View code (e.g. `MediaKeyController`)
/// reads the same values synchronously here.
enum Settings {
    enum Key {
        static let priority = "mediaKeysPriority"
        static let pauseState = "pauseState"
        static let hideFromMenuBar = "hideFromMenuBar"
    }

    static var priority: MediaKeysPriority {
        get {
            MediaKeysPriority(rawValue: UserDefaults.standard.integer(forKey: Key.priority)) ?? .none
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Key.priority) }
    }

    static var pauseState: PauseState {
        get { PauseState(rawValue: UserDefaults.standard.integer(forKey: Key.pauseState)) ?? .none }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Key.pauseState) }
    }

    static var hideFromMenuBar: Bool {
        get { UserDefaults.standard.bool(forKey: Key.hideFromMenuBar) }
        set { UserDefaults.standard.set(newValue, forKey: Key.hideFromMenuBar) }
    }
}
