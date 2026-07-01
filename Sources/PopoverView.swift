import ServiceManagement
import SwiftUI

@MainActor
final class PopoverModel: ObservableObject {
    @Published var priority: MediaKeysPriority = Settings.priority
    @Published var pauseState: PauseState = Settings.pauseState
    @Published var hideFromMenuBar: Bool = Settings.hideFromMenuBar
    @Published var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @Published var settingsExpanded = false

    func refreshFromSettings() {
        priority = Settings.priority
        pauseState = Settings.pauseState
        hideFromMenuBar = Settings.hideFromMenuBar
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func setPriority(_ value: MediaKeysPriority) {
        Settings.priority = value
        priority = value
    }

    func setPauseState(_ value: PauseState) {
        // Toggle off if re-selecting the already-active option.
        let next = (pauseState == value) ? .none : value
        Settings.pauseState = next
        pauseState = next
        if next == .paused {
            MediaKeyController.shared.stopEventSession()
        } else {
            MediaKeyController.shared.startEventSession()
        }
    }

    func setHideFromMenuBar(_ value: Bool) {
        Settings.hideFromMenuBar = value
        hideFromMenuBar = value
        if value, !launchAtLogin {
            setLaunchAtLogin(true)
        }
    }

    func setLaunchAtLogin(_ value: Bool) {
        let svc = SMAppService.mainApp
        do {
            if value { try svc.register() } else { try svc.unregister() }
        } catch {
            NSLog("MediaKey: launch-at-login toggle failed: \(error)")
        }
        launchAtLogin = (svc.status == .enabled)
    }
}

// MARK: - Root

struct PopoverView: View {
    @StateObject var model = PopoverModel()
    @StateObject var player = MediaPlayerController.shared

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    NowPlayingCard(nowPlaying: player.nowPlaying)
                    SettingsCogButton(isExpanded: $model.settingsExpanded)
                        .offset(x: 6, y: 6)
                }

                SettingsPanel(model: model)
            }
            .padding(16)
        }
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            model.refreshFromSettings()
            player.startForegroundPolling()
        }
        .onDisappear {
            player.stopForegroundPolling()
        }
    }
}

// MARK: - Now playing

private struct NowPlayingCard: View {
    let nowPlaying: NowPlaying?

    var body: some View {
        Card {
            if let nowPlaying {
                VStack(spacing: 10) {
                    Artwork(image: nowPlaying.artwork)

                    VStack(spacing: 2) {
                        Text(nowPlaying.title.isEmpty ? "Unknown Title" : nowPlaying.title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(subtitle(for: nowPlaying))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    ProgressBar(position: nowPlaying.position, duration: nowPlaying.duration)

                    TransportControls(isPlaying: nowPlaying.isPlaying)
                }
                .padding(14)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("Nothing playing")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func subtitle(for nowPlaying: NowPlaying) -> String {
        [nowPlaying.artist, nowPlaying.album].filter { !$0.isEmpty }.joined(separator: " — ")
    }
}

private struct Artwork: View {
    let image: NSImage?
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 24))
                            .foregroundStyle(.tertiary)
                    }
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(.rect(cornerRadius: 10))
    }
}

private struct ProgressBar: View {
    let position: Double
    let duration: Double

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(.primary.opacity(0.6))
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 4)

            HStack {
                Text(timeString(position))
                Spacer()
                Text(timeString(duration))
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
    }

    private var fraction: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(position / duration, 0), 1))
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct TransportControls: View {
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 28) {
            Button {
                MediaPlayerController.shared.previous()
            } label: {
                Image(systemName: "backward.fill")
            }
            Button {
                MediaPlayerController.shared.playPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20))
            }
            Button {
                MediaPlayerController.shared.next()
            } label: {
                Image(systemName: "forward.fill")
            }
        }
        .font(.system(size: 15))
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .padding(.top, 2)
    }
}

// MARK: - Settings panel

/// The cog that shows/hides `SettingsPanel`, overlaid on `NowPlayingCard`'s
/// corner so it doesn't reserve its own row.
private struct SettingsCogButton: View {
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                isExpanded.toggle()
            }
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 11))
                .foregroundStyle(isExpanded ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .glassEffect(in: .circle)
        }
        .buttonStyle(.plain)
    }
}

/// Groups the prioritize/forwarding/settings sections and the footer,
/// collapsed by default so the popover leads with now-playing.
private struct SettingsPanel: View {
    @ObservedObject var model: PopoverModel

    var body: some View {
        if model.settingsExpanded {
            VStack(spacing: 14) {
                SectionHeader("PRIORITIZE")
                PriorityRows(model: model)

                SectionHeader("FORWARDING")
                PauseRows(model: model)

                SectionHeader("SETTINGS")
                GeneralRows(model: model)

                Footer()
                    .padding(.top, 4)
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

// MARK: - Subviews

private struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}

/// A glass-backed card that groups rows, with dividers between them.
private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .glassEffect(in: .rect(cornerRadius: 12))
    }
}

private struct PriorityRows: View {
    @ObservedObject var model: PopoverModel
    var body: some View {
        Card {
            SelectableRow(
                icon: "shuffle",
                title: "Send events to both players",
                selected: model.priority == .none
            ) { model.setPriority(.none) }

            Divider()
            SelectableRow(
                icon: "music.note",
                title: "Prioritize Apple Music",
                selected: model.priority == .music
            ) { model.setPriority(.music) }

            Divider()
            SelectableRow(
                icon: "music.note.list",
                title: "Prioritize Spotify",
                selected: model.priority == .spotify
            ) { model.setPriority(.spotify) }
        }
    }
}

private struct PauseRows: View {
    @ObservedObject var model: PopoverModel
    var body: some View {
        Card {
            SelectableRow(
                icon: "pause.circle",
                title: "Pause forwarding",
                selected: model.pauseState == .paused
            ) { model.setPauseState(.paused) }

            Divider()
            SelectableRow(
                icon: "pause.circle.fill",
                title: "Pause if no player is running",
                selected: model.pauseState == .automatic
            ) { model.setPauseState(.automatic) }
        }
    }
}

private struct GeneralRows: View {
    @ObservedObject var model: PopoverModel
    var body: some View {
        Card {
            ToggleRow(
                icon: "power",
                title: "Launch at Login",
                isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                )
            )

            Divider()

            ToggleRow(
                icon: "eye.slash",
                title: "Hide from menu bar",
                isOn: Binding(
                    get: { model.hideFromMenuBar },
                    set: { model.setHideFromMenuBar($0) }
                )
            )
        }
    }
}

private struct SelectableRow: View {
    let icon: String
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ToggleRow: View {
    let icon: String
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .frame(width: 18)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
    }
}

private struct Footer: View {
    static let releasesURL = URL(string: "https://github.com/thattomperson/MediaKey/releases")!

    var body: some View {
        HStack {
            Button {
                NSWorkspace.shared.open(Self.releasesURL)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle")
                    Text("Check for Updates")
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            Spacer()

            Text(versionLabel)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)

            Spacer()

            Button {
                NSApp.terminate(nil)
            } label: {
                HStack(spacing: 4) {
                    Text("Quit")
                    Text("⌘Q").foregroundStyle(.tertiary)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private var versionLabel: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "v\(v)"
    }
}
