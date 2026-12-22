import AVFoundation
import Foundation
import Testing
@testable import PersonalRadioCore

@MainActor
struct PlaybackIntegrationTests {
    @Test("Mock tracks keep stable identity, matching audio and introductions")
    func mockProviderTracks() {
        let source = MockMusicProvider()
        let tracks = source.tracks()
        #expect(tracks == source.tracks())
        #expect(Set(tracks.map(\.id)).count == tracks.count)
        #expect(tracks.map(\.title) == ["Harbour Lights", "Low Tide", "Headland Air"])
        for (index, track) in tracks.enumerated() {
            #expect(track.source == .fixture("track-\(index + 1)"))
            #expect(track.introduction == .fixture("intro-\(index + 1)"))
        }
    }

    @Test("Local provider maps an actual imported file and stable track identity")
    func localProviderTracks() async throws {
        let fixture = try TestAudioFixture()
        defer { fixture.cleanUp() }
        let url = try fixture.makeWAV("Local title.wav")
        let playlist = try LocalPlaylist(directory: fixture.playlistDirectory)
        let source = LocalPlaylistMusicProvider(playlist: playlist)
        #expect(source.tracks().isEmpty)
        #expect(LocalPlaylistMusicProvider(playlist: nil).tracks().isEmpty)
        let imported = try await playlist.importTracks(from: [url])
        let actual = try #require(imported.first)
        let item = try #require(source.tracks().first)
        #expect(item.id == actual.id.uuidString)
        #expect(item.source == .file(playlist.audioURL(for: actual)))
        #expect(item.title == actual.title)
        #expect(item.introduction == .speech("Up next, \(actual.title)."))
    }

    @Test("A replacement provider drives both complete tracks with pause, skip and restart")
    func injectedMusicProvider() async throws {
        let fixture = try TestAudioFixture()
        defer { fixture.cleanUp() }
        let audio = try fixture.makeWAV("fixture.wav")
        let provider = MutableMusicProvider()
        let players = ControlledPlayerFactory()
        let model = PlaybackModel(playlistDirectory: fixture.playlistDirectory,
                                  mockMusicProvider: provider,
                                  makePlayer: players.makePlayer)
        defer { model.reset() }
        #expect(!model.canPlay)
        model.togglePlayback()
        #expect(model.currentKind == .idle)
        provider.items = [
            SessionTrack(id: "one", title: "First", artist: "Fixture artist",
                         source: .file(audio), introduction: .file(audio)),
            SessionTrack(id: "two", title: "Second", artist: nil,
                         source: .file(audio), introduction: .file(audio))
        ]
        model.newsEnabled = false
        model.worksEnabled = false
        #expect(model.upcoming == ["First", "Second"])
        model.togglePlayback()
        #expect(model.currentTitle == "Introducing First")
        // Provider changes during playback cannot substitute a different next track.
        provider.items.reverse()
        for (kind, title) in [(PlaybackKind.track, "First"), (.announcement, "Introducing Second"),
                              (.track, "Second"), (.idle, "Session complete")] {
            try #require(players.current).finish()
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while (model.currentKind != kind || model.currentTitle != title) && ContinuousClock.now < deadline {
                await Task.yield()
            }
            try #require(model.currentKind == kind)
            try #require(model.currentTitle == title)
        }
        #expect(model.assetError == nil)
        model.togglePlayback()
        #expect(model.currentTitle == "Introducing Second")
        model.togglePlayback()
        #expect(model.isPaused)
        model.skip()
        #expect(model.currentTitle == "Second")
        #expect(model.isPaused)
        model.togglePlayback()
        #expect(model.isPlaying)
        model.reset()
        #expect(model.currentKind == .idle)
    }

    @Test("Provider-owned items finish whole songs, hold during spoken inserts and preserve identity")
    func providerOwnedTransportSequence() async throws {
        let catalog = MutableMusicProvider()
        catalog.items = [
            SessionTrack(id: "catalog-a", title: "Song A", artist: "Fixture artist",
                         source: .providerTrack, introduction: .fixture("intro-1"), catalogDuration: 30),
            SessionTrack(id: "catalog-b", title: "Song B", artist: nil,
                         source: .providerTrack, introduction: .fixture("intro-2"), catalogDuration: 40)
        ]
        let transport = ControlledMusicFactory()
        let harness = try PlaybackHarness(musicProvider: catalog, makeMusicTransport: transport.make)
        defer { harness.cleanUp() }
        let model = harness.model

        model.togglePlayback()
        try await harness.finishCurrent(expecting: .track, title: "Song A")
        let first = try #require(transport.current)
        #expect(first.trackID == "catalog-a")
        #expect(model.duration == 30)
        #expect(first.isPlaying)
        // Route pause is not completion; an erroneous callback during pause is ignored.
        model.stopForRouteChange()
        #expect(!first.isPlaying)
        first.emit(.naturalEnd)
        #expect(model.isPaused)
        #expect(model.currentTitle == "Song A")
        model.togglePlayback()
        #expect(first.isPlaying)

        // A wrong provider track ID and a catalogue reorder cannot change the session.
        first.pause() // Simulate output ending but a mismatched completion identity.
        first.emit(.naturalEnd, id: "catalog-b")
        #expect(model.currentTitle == "Song A")
        #expect(model.isPlaying)
        #expect(first.play())
        catalog.items.reverse()
        let stale = try #require(first.onCompletion)
        first.finish()
        #expect(model.currentKind == .news)
        #expect(!first.isPlaying)
        #expect(transport.createdIDs == ["catalog-a"])
        try await harness.finishCurrent(expecting: .travel, title: "Cornwall roadworks")
        try await harness.finishCurrent(expecting: .announcement, title: "Introducing Song B")
        try await harness.finishCurrent(expecting: .track, title: "Song B")
        let second = try #require(transport.current)
        #expect(second.trackID == "catalog-b")
        #expect(transport.createdIDs == ["catalog-a", "catalog-b"])
        #expect(model.duration == 40)
        // Even when the new item has ceased playing, a discarded item's callback
        // cannot end the new item; the generation token is checked as well.
        second.pause()
        stale("catalog-a", .failed)
        #expect(model.currentTitle == "Song B")
        #expect(model.assetError == nil)
        second.finish()
        #expect(model.currentTitle == "Session complete")
        #expect(!model.isPlaying)
    }

    @Test("Provider transport manual skip is not a natural song ending, and a failure stops the session")
    func providerOwnedTransportSkipAndFailure() async throws {
        let catalog = MutableMusicProvider()
        catalog.items = [
            SessionTrack(id: "a", title: "First", artist: nil, source: .providerTrack,
                         introduction: .fixture("intro-1"), catalogDuration: 12),
            SessionTrack(id: "b", title: "Second", artist: nil, source: .providerTrack,
                         introduction: .fixture("intro-2"), catalogDuration: 15)
        ]
        let transport = ControlledMusicFactory()
        let harness = try PlaybackHarness(musicProvider: catalog, makeMusicTransport: transport.make)
        defer { harness.cleanUp() }
        let model = harness.model
        model.togglePlayback()
        try await harness.finishCurrent(expecting: .track, title: "First")

        model.skip()
        #expect(model.currentTitle == "Introducing Second")
        #expect(transport.createdIDs == ["a"])
        try await harness.finishCurrent(expecting: .track, title: "Second")
        let second = try #require(transport.current)
        second.finish(result: .failed)
        #expect(model.currentTitle == "Playback stopped")
        #expect(model.assetError == "Playback failed for Second.")
        #expect(!model.isPlaying)
    }

    @Test("Selecting Spotify stops local playback and leaves it stopped")
    func spotifyModeReleasesLocalPlayback() throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        let model = harness.model
        model.togglePlayback()
        let demoPlayer = try #require(harness.players.current)
        #expect(demoPlayer.isPlaying)

        model.selectMode(.spotify)
        #expect(!demoPlayer.isPlaying)
        #expect(model.currentKind == .idle)
        #expect(!model.canPlay)
        #expect(model.upcoming.isEmpty)
        model.togglePlayback()
        #expect(!model.isPlaying)
    }

    @Test("Natural song endings play the reports before the next introduction")
    func naturalSongBoundaries() async throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        let model = harness.model
        model.togglePlayback()

        #expect(model.currentKind == .announcement)
        #expect(model.currentTitle == "Introducing Harbour Lights")
        try await harness.finishCurrent(expecting: .track, title: "Harbour Lights")
        try await harness.finishCurrent(expecting: .news, title: "Hourly news bulletin")
        #expect(model.upcoming == ["Cornwall roadworks", "Low Tide", "Headland Air"])
        try await harness.finishCurrent(expecting: .travel, title: "Cornwall roadworks")
        try await harness.finishCurrent(expecting: .announcement, title: "Introducing Low Tide")
        try await harness.finishCurrent(expecting: .track, title: "Low Tide")
        try await harness.finishCurrent(expecting: .announcement, title: "Introducing Headland Air")
        try await harness.finishCurrent(expecting: .track, title: "Headland Air")
        try await harness.finishCurrent(expecting: .idle, title: "Session complete")

        #expect(!model.isPlaying)
        #expect(model.upcoming.isEmpty)
        #expect(model.assetError == nil)
    }

    @Test("Manual skips advance without making the skipped song a natural boundary")
    func manualSkips() async throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        let model = harness.model
        model.togglePlayback()

        model.skip()
        #expect(model.currentTitle == "Harbour Lights")
        model.skip()
        #expect(model.currentTitle == "Introducing Low Tide")
        #expect(model.upcoming == ["Low Tide", "Headland Air"])
        try await harness.finishCurrent(expecting: .track, title: "Low Tide")
        try await harness.finishCurrent(expecting: .news, title: "Hourly news bulletin")

        model.skip()
        #expect(model.currentKind == .track)
        #expect(model.currentTitle == "Headland Air")
        #expect(model.isPlaying)
    }

    @Test("A route change holds playback until the listener presses Play")
    func routeChangeHoldsPlayback() async throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        let model = harness.model
        model.togglePlayback()
        let introducing = try #require(harness.players.current)

        model.stopForRouteChange()
        #expect(model.isPaused)
        #expect(!introducing.isPlaying)
        introducing.finish()
        await Task { @MainActor in }.value
        #expect(model.currentTitle == "Introducing Harbour Lights")
        #expect(model.isPaused)

        model.skip()
        #expect(model.currentTitle == "Harbour Lights")
        #expect(model.isPaused)
        model.togglePlayback()
        #expect(model.isPlaying)
        #expect(model.currentTitle == "Harbour Lights")
    }

    @Test("A completion from an abandoned player cannot stop the active track")
    func ignoresStaleCompletions() async throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        let model = harness.model
        model.togglePlayback()
        let abandoned = try #require(harness.players.current)
        let abandonedDelegate = try #require(abandoned.delegate)
        model.skip()
        let active = try #require(harness.players.current)

        // This simulates the active file ending before its own callback is delivered.
        active.pause()
        abandoned.finish(success: false, through: abandonedDelegate)
        await Task { @MainActor in }.value

        #expect(model.currentTitle == "Harbour Lights")
        #expect(model.isPlaying)
        #expect(model.assetError == nil)
        try await harness.finishCurrent(expecting: .news, title: "Hourly news bulletin")
    }

    @Test("An output failure can be retried, and a track decode failure stops playback")
    func outputAndDecodeFailures() async throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        let model = harness.model
        harness.players.acceptsPlay = false
        model.togglePlayback()

        #expect(model.isPaused)
        #expect(model.assetError?.contains("Audio output could not start") == true)
        let pausedPlayer = try #require(harness.players.current)
        pausedPlayer.acceptsPlay = true
        harness.players.acceptsPlay = true
        model.togglePlayback()
        #expect(model.isPlaying)
        #expect(model.assetError == nil)
        try await harness.finishCurrent(expecting: .track, title: "Harbour Lights")

        let track = try #require(harness.players.current)
        track.failDecoding()
        try await harness.waitForPlayback(.idle, title: "Playback stopped")
        #expect(!model.isPlaying)
        #expect(model.assetError == "Playback failed for Harbour Lights.")
        #expect(model.upcoming.isEmpty)
    }

    @Test("The session continues if a news clip fails decoding")
    func badNewsStillPlaysTravel() async throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        harness.model.togglePlayback()
        try await harness.finishCurrent(expecting: .track, title: "Harbour Lights")
        try await harness.finishCurrent(expecting: .news, title: "Hourly news bulletin")
        let news = try #require(harness.players.current)
        news.failDecoding()
        try await harness.waitForPlayback(.travel, title: "Cornwall roadworks")
        #expect(harness.model.isPlaying)
        try await harness.finishCurrent(expecting: .announcement, title: "Introducing Low Tide")
    }

    @Test("An absent optional intro cannot block the song")
    func missingIntroStillPlaysTrack() throws {
        let harness = try PlaybackHarness(omitting: ["intro-1"])
        defer { harness.cleanUp() }
        harness.model.togglePlayback()
        #expect(harness.model.currentKind == .track)
        #expect(harness.model.currentTitle == "Harbour Lights")
        #expect(harness.model.isPlaying)
    }

    @Test("An absent track stops instead of skipping ahead")
    func missingTrackStopsSession() async throws {
        let harness = try PlaybackHarness(omitting: ["track-1"])
        defer { harness.cleanUp() }
        harness.model.togglePlayback()
        try await harness.finishCurrent(expecting: .idle, title: "Playback stopped")
        #expect(!harness.model.isPlaying)
        #expect(harness.model.assetError != nil)
        #expect(harness.model.upcoming.isEmpty)
    }

    @Test("Disabling a queued report removes it from the upcoming items and playback")
    func disablesQueuedReport() async throws {
        let harness = try PlaybackHarness()
        defer { harness.cleanUp() }
        let model = harness.model
        model.togglePlayback()
        try await harness.finishCurrent(expecting: .track, title: "Harbour Lights")
        try await harness.finishCurrent(expecting: .news, title: "Hourly news bulletin")
        #expect(model.upcoming.first == "Cornwall roadworks")

        model.worksEnabled = false
        #expect(model.upcoming == ["Low Tide", "Headland Air"])
        try await harness.finishCurrent(expecting: .announcement, title: "Introducing Low Tide")
    }
}

@MainActor
private struct PlaybackHarness {
    let model: PlaybackModel
    let players: ControlledPlayerFactory
    private let fixture: TestAudioFixture

    init(omitting: Set<String> = [], musicProvider: any SessionMusicProvider = MockMusicProvider(),
         makeMusicTransport: (@MainActor (SessionTrack) throws -> any ItemTransport)? = nil) throws {
        let fixture = try TestAudioFixture()
        do {
            let bundleURL = fixture.directory.appendingPathComponent("PlaybackFixtures.bundle")
            let contents = bundleURL.appendingPathComponent("Contents")
            let audio = contents.appendingPathComponent("Resources/Audio")
            try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
            let plist = try PropertyListSerialization.data(
                fromPropertyList: [
                    "CFBundleIdentifier": "com.personalradio.tests.playback",
                    "CFBundlePackageType": "BNDL"
                ],
                format: .xml,
                options: 0
            )
            try plist.write(to: contents.appendingPathComponent("Info.plist"))
            let sample = try fixture.makeWAV("fixture.wav")
            for name in ["intro-1", "intro-2", "intro-3", "track-1", "track-2", "track-3", "news", "travel"] {
                guard !omitting.contains(name) else { continue }
                try FileManager.default.copyItem(at: sample, to: audio.appendingPathComponent("\(name).wav"))
            }

            let bundle = try #require(Bundle(url: bundleURL))
            let players = ControlledPlayerFactory()
            self.fixture = fixture
            self.players = players
            model = PlaybackModel(
                resourceBundle: bundle,
                playlistDirectory: fixture.playlistDirectory,
                mockMusicProvider: musicProvider,
                makeMusicTransport: makeMusicTransport,
                makePlayer: players.makePlayer
            )
        } catch {
            fixture.cleanUp()
            throw error
        }
    }

    func finishCurrent(expecting kind: PlaybackKind, title: String) async throws {
        try #require(players.current).finish()
        try await waitForPlayback(kind, title: title)
    }

    func waitForPlayback(_ kind: PlaybackKind, title: String) async throws {
        // The AVAudioPlayer delegate hops to the main actor. Yield to its task.
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while (model.currentKind != kind || model.currentTitle != title) && ContinuousClock.now < deadline {
            await Task.yield()
        }
        try #require(model.currentKind == kind)
        try #require(model.currentTitle == title)
    }

    func cleanUp() {
        model.reset()
        fixture.cleanUp()
    }
}

@MainActor
private final class ControlledPlayerFactory {
    var acceptsPlay = true
    private(set) var current: ControlledAudioPlayer?

    func makePlayer(_ url: URL) throws -> AVAudioPlayer {
        let player = try ControlledAudioPlayer(contentsOf: url)
        player.acceptsPlay = acceptsPlay
        current = player
        return player
    }
}

private final class ControlledAudioPlayer: AVAudioPlayer {
    var acceptsPlay = true
    private var active = false

    override var isPlaying: Bool { active }

    override func prepareToPlay() -> Bool { true }

    override func play() -> Bool {
        active = acceptsPlay
        return active
    }

    override func pause() { active = false }
    override func stop() { active = false }

    func finish(success: Bool = true, through receiver: (any AVAudioPlayerDelegate)? = nil) {
        active = false
        (receiver ?? delegate)?.audioPlayerDidFinishPlaying?(self, successfully: success)
    }

    func failDecoding() {
        active = false
        delegate?.audioPlayerDecodeErrorDidOccur?(self, error: CocoaError(.fileReadCorruptFile))
    }
}

@MainActor
private final class MutableMusicProvider: SessionMusicProvider {
    var items: [SessionTrack] = []
    func tracks() -> [SessionTrack] { items }
}

@MainActor
private final class ControlledMusicFactory {
    private(set) var current: ControlledMusicItem?
    private(set) var createdIDs: [String] = []

    func make(_ track: SessionTrack) throws -> any ItemTransport {
        let item = ControlledMusicItem(track: track)
        createdIDs.append(track.id)
        current = item
        return item
    }
}

@MainActor
private final class ControlledMusicItem: ItemTransport {
    let trackID: String?
    let duration: TimeInterval
    var currentTime: TimeInterval = 0
    var isPlaying = false
    var volume: Float = 1
    var onCompletion: (@MainActor (String?, TransportCompletion) -> Void)?

    init(track: SessionTrack) {
        trackID = track.id
        duration = track.catalogDuration ?? 10
    }

    func prepare() {}
    func play() -> Bool { isPlaying = true; return true }
    func pause() { isPlaying = false }
    func stop() { isPlaying = false }

    func emit(_ result: TransportCompletion, id: String? = nil) {
        onCompletion?(id ?? trackID, result)
    }
    func finish(result: TransportCompletion = .naturalEnd) {
        isPlaying = false
        emit(result)
    }
}
