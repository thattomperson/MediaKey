# MediaKey

A tiny native macOS menu-bar app that forwards your keyboard's media keys
(play/pause, next, previous) to Apple Music and Spotify, with a popover
showing what's currently playing.

## Features

- **Global media key forwarding** — intercepts the hardware play/pause, next,
  and previous keys via a `CGEventTap` and sends the matching command to Apple
  Music and/or Spotify over Scripting Bridge
- **Now-playing popover** — album art, track/artist/album, playback progress,
  and prev/play-pause/next transport buttons
- **Prioritize a player** — send events to both players, or pin them to just
  Apple Music or just Spotify
- **Pause forwarding** manually, or automatically when neither player is running
- **Launch at login**, and an option to **hide from the menu bar**

## Requirements

- macOS 26 or later (the UI uses Liquid Glass / `glassEffect`)
- [Nix](https://nixos.org) with flakes enabled — only to **build** from source

## Installation

Download `MediaKey.app.zip` from the
[**nightly** release](https://github.com/thattomperson/MediaKey/releases/tag/nightly),
unzip it, and move `MediaKey.app` to `/Applications`.

The app is **ad-hoc signed but not notarized**, so Gatekeeper will refuse to
open it until you remove the download quarantine flag:

```sh
xattr -dr com.apple.quarantine /Applications/MediaKey.app
```

Then launch it from `/Applications` (or `open /Applications/MediaKey.app`). A
play/pause icon appears in the menu bar — there's no Dock icon or window.

### Permissions

MediaKey needs two permissions to work:

- **Accessibility**, so it can listen for the media keys on your keyboard. The
  app prompts for this on first launch with an **Open System Settings** button;
  no relaunch needed once granted.
- **Automation**, so it can tell Apple Music and Spotify to play, pause, or
  skip. This is requested the first time you press a media key — allow
  **MediaKey** to control **Music** and **Spotify** when prompted.

## Build & run

This is a SwiftPM project built through a Nix flake.

```sh
# Build → ./result/bin/MediaKey
nix build

# Build and run
nix run .
```

For faster local iteration, use the dev shell (or `direnv`, see below) and
SwiftPM directly:

```sh
nix develop
swift build
swift run MediaKey
```

> **Editor / LSP note:** the build SDK comes from the flake via `direnv`
> (`.envrc` → `use flake`). After changing `flake.nix` (e.g. the SDK), run
> `direnv reload` and restart your editor so sourcekit-lsp picks up the new
> `SDKROOT` — otherwise you'll see stale errors like
> `Value of type 'some View' has no member 'glassEffect'`.

## How it works

`MediaKeyController` installs a `CGEventTap` on `NX_SYSDEFINED` events and
filters for the play/fast-forward/rewind/previous/next key codes. On a match it
calls the matching transport command on Apple Music and/or Spotify via
Scripting Bridge (`MediaApplications.swift`), then swallows the event so it
doesn't also reach the currently-focused app. `MediaPlayerController` polls the
same two apps for now-playing state (track, artist, album, artwork, position)
while the popover is open, and issues the popover's own transport commands.

| File | Responsibility |
| --- | --- |
| `MediaKeyApp.swift` | App entry point; `MenuBarExtra` + menu-bar icon. |
| `PopoverView.swift` | Liquid Glass popover: now-playing card, priority/pause/settings rows. |
| `MediaKeyController.swift` | `CGEventTap` for hardware media keys, Accessibility permission flow. |
| `MediaPlayerController.swift` | Polls Music/Spotify now-playing state; popover transport controls. |
| `MediaApplications.swift` | Scripting Bridge protocols for Apple Music and Spotify. |
| `Settings.swift` | `UserDefaults`-backed prefs, shared with `@AppStorage`. |
