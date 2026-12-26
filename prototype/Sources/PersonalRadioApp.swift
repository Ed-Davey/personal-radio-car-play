import Foundation
import SwiftUI

@main
struct PersonalRadioApp: App {
    @State private var playback: PlaybackModel
    @State private var spotifyPlaylists: SpotifyPlaylistLibrary
    private var uiTestFixtureImportEnabled = false

    init() {
        #if DEBUG && os(iOS)
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--uitest-session=") }),
           let session = UUID(uuidString: String(argument.dropFirst("--uitest-session=".count))),
           let defaults = UserDefaults(suiteName: "PersonalRadioUITests." + session.uuidString) {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(session.uuidString, isDirectory: true)
            _playback = State(initialValue: PlaybackModel(mode: .pilot, playlistDirectory: directory))
            _spotifyPlaylists = State(initialValue: SpotifyPlaylistLibrary(defaults: defaults))
            uiTestFixtureImportEnabled = ProcessInfo.processInfo.arguments.contains("--uitest-playlist-fixtures")
            return
        }
        #endif
        _playback = State(initialValue: PlaybackModel(mode: .pilot))
        _spotifyPlaylists = State(initialValue: SpotifyPlaylistLibrary())
    }

    var body: some Scene {
        WindowGroup {
            PrototypeView(playback: playback, spotifyPlaylists: spotifyPlaylists,
                          uiTestFixtureImportEnabled: uiTestFixtureImportEnabled)
                .preferredColorScheme(.dark)
                #if os(macOS)
                .frame(minWidth: 710, minHeight: 630)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1_110, height: 780)
        .windowToolbarStyle(.unifiedCompact)
        #endif
    }
}
