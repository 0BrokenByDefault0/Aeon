import SwiftUI
import UIKit

struct PlayerPresentation {
    let track: CatalogTrack
    let album: CatalogAlbum
    let artist: String
    let artwork: Image?
    let duration: TimeInterval

    static func resolve(
        snapshot: PlaybackSnapshot?,
        catalog: CatalogRepository,
        artworkStore: ArtworkStore
    ) -> PlayerPresentation? {
        guard let snapshot, let trackID = snapshot.trackID,
              let track = try? catalog.track(id: trackID),
              let album = try? catalog.album(id: track.albumID) else { return nil }
        let image: Image?
        if let key = album.artworkKey,
           let url = try? artworkStore.url(forKey: key),
           let value = UIImage(contentsOfFile: url.path) {
            image = Image(uiImage: value)
        } else {
            image = nil
        }
        let duration = snapshot.sourceFormat?.duration ?? track.duration ?? 0
        return PlayerPresentation(
            track: track,
            album: album,
            artist: track.artist.isEmpty ? album.artist : track.artist,
            artwork: image,
            duration: duration.isFinite ? max(0, duration) : 0
        )
    }
}

struct PlayerBar: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var visibility: PlayerBarPresentation
    var layerID: UUID? = nil
    let catalog: CatalogRepository
    let artworkStore: ArtworkStore
    let open: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.aeonPlayerBarNarrow) private var narrow
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        if visibility.isActive(layerID), let presentation = PlayerPresentation.resolve(
            snapshot: playback.snapshot,
            catalog: catalog,
            artworkStore: artworkStore
        ), let snapshot = playback.snapshot {
            if narrow, verticalSizeClass == .compact {
                // A large iPhone held sideways: the sidebar is both narrow and short. One row
                // with the cover, the title and play/pause fits; skipping lives in the full
                // player, one tap away. Text stops growing here so the row cannot push the
                // tabs off the top of a 440-point screen.
                HStack(spacing: AeonTheme.Space.small) {
                    openButton(presentation)
                    toggleButton(snapshot)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, AeonTheme.Space.medium)
                .padding(.vertical, AeonTheme.Space.small)
                .overlay(alignment: .bottomLeading) { progressRule(presentation, snapshot, inset: AeonTheme.Space.medium, lift: 0) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("aeon.player.bar")
            } else if narrow {
                // The iPad sidebar is narrower than three transport buttons beside a title.
                // Laid out in one row there, the bar ran off the leading screen edge and
                // dragged the wordmark and tabs with it. Two rows fit; the sidebar is
                // already a surface, so this variant draws no capsule of its own.
                VStack(alignment: .leading, spacing: AeonTheme.Space.xSmall) {
                    openButton(presentation)
                    HStack(spacing: 0) {
                        previousButton.frame(maxWidth: .infinity)
                        toggleButton(snapshot).frame(maxWidth: .infinity)
                        nextButton.frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, AeonTheme.Space.medium)
                .padding(.vertical, AeonTheme.Space.small)
                .overlay(alignment: .bottomLeading) { progressRule(presentation, snapshot, inset: AeonTheme.Space.medium, lift: 0) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("aeon.player.bar")
            } else {
                HStack(spacing: AeonTheme.Space.small) {
                    openButton(presentation)
                    previousButton
                    toggleButton(snapshot)
                    nextButton
                }
                .padding(.horizontal, AeonTheme.Space.medium)
                .frame(minHeight: 56)
                .modifier(PlayerBarSurface(opaque: reduceTransparency || AeonTestOverrides.reduceTransparency
                    || contrast == .increased || AeonTestOverrides.increasedContrast))
                .overlay(alignment: .bottomLeading) { progressRule(presentation, snapshot, inset: 22, lift: 4) }
                .padding(.horizontal, AeonTheme.Space.medium)
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("aeon.player.bar")
            }
        } else if playback.snapshot?.trackID != nil {
            // Preserve viewport geometry without retaining covered controls in UIKit's
            // accessibility tree (opacity alone leaves duplicate sheet/root buttons).
            Color.clear.frame(height: 68).accessibilityHidden(true)
        }
    }

    private func openButton(_ presentation: PlayerPresentation) -> some View {
        Button(action: open) {
            HStack(spacing: 10) {
                miniArtwork(presentation.artwork)
                VStack(alignment: .leading, spacing: 2) {
                    Text(presentation.track.title)
                        .font(AeonTheme.FontToken.ui(.subheadline, weight: .semibold))
                        .foregroundStyle(AeonTheme.ColorToken.bone)
                        .lineLimit(1)
                    Text(presentation.artist)
                        .font(AeonTheme.FontToken.ui(.caption))
                        .foregroundStyle(AeonTheme.ColorToken.boneSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open Now Playing for \(presentation.track.title)")
        .accessibilityIdentifier("aeon.player.open")
    }

    private var previousButton: some View {
        transportButton(.previous, label: "Previous track", identifier: "aeon.player.previous", action: playback.previous)
    }

    private func toggleButton(_ snapshot: PlaybackSnapshot) -> some View {
        transportButton(
            snapshot.intent == .playing ? .pause : .play,
            label: snapshot.intent == .playing ? "Pause" : "Play",
            identifier: "aeon.player.toggle",
            action: playback.toggle
        )
    }

    private var nextButton: some View {
        transportButton(.next, label: "Next track", identifier: "aeon.player.next", action: playback.next)
    }

    private func progressRule(_ presentation: PlayerPresentation, _ snapshot: PlaybackSnapshot,
                              inset: CGFloat, lift: CGFloat) -> some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(AeonTheme.ColorToken.ivorySecondary)
                .frame(
                    width: geometry.size.width * progress(snapshot: snapshot, duration: presentation.duration),
                    height: 1.5
                )
        }
        .frame(height: 1.5)
        .padding(.horizontal, inset)
        .padding(.bottom, lift)
        .accessibilityHidden(true)
    }

    // Square, hairline-bordered, exactly like every other cover in the app. The rounded
    // corner here was the last survivor of the pre-square geometry.
    private func miniArtwork(_ image: Image?) -> some View {
        AeonArtwork(image: image, size: 40)
    }

    private func transportButton(
        _ glyph: AeonGlyphKind,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            AeonFeedback.transport()
            action()
        } label: {
            AeonGlyph(kind: glyph)
                .frame(width: AeonTheme.Space.minimumTarget, height: AeonTheme.Space.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(AeonTheme.ColorToken.bone)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private func progress(snapshot: PlaybackSnapshot, duration: TimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, snapshot.position / duration)))
    }
}

/// Presentation ownership only; all layers still use the one playback controller.
/// Covered bars keep their layout reservation without remaining touch/VoiceOver targets.
final class PlayerBarPresentation: ObservableObject {
    @Published private var layers: [UUID] = []

    func isActive(_ id: UUID?) -> Bool { layers.last == id }
    func present(_ id: UUID) {
        if !layers.contains(id) { layers.append(id) }
    }
    func dismiss(_ id: UUID) { layers.removeAll { $0 == id } }
}

/// Modal screens borrow the same playback controller. Nested sheets compose dismiss
/// actions so opening the player returns through the whole presentation stack.
struct PlayerBarContext {
    let playback: PlaybackController
    let presentation: PlayerBarPresentation
    let catalog: CatalogRepository
    let artworkStore: ArtworkStore
    let open: () -> Void
}

private struct PlayerBarContextKey: EnvironmentKey {
    static let defaultValue: PlayerBarContext? = nil
}

private struct PlayerBarNarrowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set by the iPad sidebar, which is too narrow for the one-row bar.
    var aeonPlayerBarNarrow: Bool {
        get { self[PlayerBarNarrowKey.self] }
        set { self[PlayerBarNarrowKey.self] = newValue }
    }
}

extension EnvironmentValues {
    var aeonPlayerBar: PlayerBarContext? {
        get { self[PlayerBarContextKey.self] }
        set { self[PlayerBarContextKey.self] = newValue }
    }
}

private struct ModalPlayerBar: ViewModifier {
    @Environment(\.aeonPlayerBar) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var layerID = UUID()

    @ViewBuilder func body(content: Content) -> some View {
        if let player {
            let scoped = PlayerBarContext(playback: player.playback, presentation: player.presentation, catalog: player.catalog,
                artworkStore: player.artworkStore, open: { dismiss(); player.open() })
            // A concrete sibling reserves space even for GeometryReader-backed album
            // content, which otherwise extends through a safeAreaInset on this sheet.
            VStack(spacing: 0) {
                content
                    .environment(\.aeonPlayerBar, scoped)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                PlayerBar(playback: scoped.playback, visibility: scoped.presentation,
                    layerID: layerID, catalog: scoped.catalog,
                    artworkStore: scoped.artworkStore, open: scoped.open)
                    // Sheets that size themselves to their content add this to their detent.
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: AeonModalPlayerBarHeight.self, value: geometry.size.height)
                    })
            }
            // The sheet owns its whole background, including the home-indicator area.
            // Only the capsule supplies glass; a clear sheet exposes the system gray floor.
            .background(AeonTheme.ColorToken.void.ignoresSafeArea())
            .presentationBackground(AeonTheme.ColorToken.void)
            .onAppear { player.presentation.present(layerID) }
            .onDisappear { player.presentation.dismiss(layerID) }
        } else {
            content
        }
    }
}

extension View {
    func aeonMiniPlayerInset() -> some View { modifier(ModalPlayerBar()) }
}

/// Height of the mini player a sheet is carrying; zero while nothing is loaded.
struct AeonModalPlayerBarHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}


/// One native glass surface; accessibility contrast settings retain an opaque capsule.
private struct PlayerBarSurface: ViewModifier {
    let opaque: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content.background(AeonTheme.ColorToken.surface, in: Capsule())
        } else {
            content.glassEffect(.regular, in: Capsule())
        }
    }
}
