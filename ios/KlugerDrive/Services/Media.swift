import AVFoundation
import MediaPlayer
import SpotifyiOS
import SwiftUI

/// Speaks directions and alerts, ducking whatever music is playing.
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private let voice: AVSpeechSynthesisVoice? = {
        let au = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-AU" }
        return au.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "en-AU")
    }()
    /// Set while the microphone is open: speaking then would cut the recording off.
    var hold = false

    override init() { super.init(); synth.delegate = self }

    /// While Siri is talking, only the latest line is kept, and said once Siri has finished.
    private var later: String?, waiting = false
    func letSiriFinish(_ seconds: Double = 5) {
        waiting = true
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            waiting = false
            if let s = later { later = nil; say(s) }
        }
    }

    func say(_ s: String, always: Bool = false) {
        if waiting { later = s; return }
        guard always || !hold else { return }
        let a = AVAudioSession.sharedInstance()
        try? a.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? a.setActive(true)
        let u = AVSpeechUtterance(string: s)
        u.voice = voice
        synth.speak(u)
    }
    func stop() { if synth.isSpeaking { synth.stopSpeaking(at: .immediate) } }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in if !self.synth.isSpeaking, !self.hold { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
    }
}

/// A playlist, album or artist. From Spotify the id is its address; from Apple Music `items` holds the songs.
struct MusicList: Identifiable { let id: String, title: String, subtitle: String; var items: MPMediaItemCollection? }

/// Controls Spotify or the Music app: what plays here keeps playing there.
@MainActor @Observable final class MusicService {
    private(set) var title: String?
    private(set) var artist = ""
    private(set) var album = ""
    private(set) var artwork: UIImage?
    private(set) var tint = MusicService.plain
    private(set) var playing = false
    private(set) var duration = 0.0
    private(set) var allowed = MPMediaLibrary.authorizationStatus() == .authorized
    private(set) var asked = MPMediaLibrary.authorizationStatus() != .notDetermined
    private(set) var playlists: [MusicList] = []
    private(set) var albums: [MusicList] = []
    private(set) var artists: [MusicList] = []
    private(set) var shuffle = false
    /// Pretend player used by the demo car, so the screens can be tried without a music library.
    private(set) var demo = false

    @ObservationIgnored private lazy var player = MPMusicPlayerController.systemMusicPlayer
    @ObservationIgnored private var demoIndex = 0
    @ObservationIgnored private var demoElapsed = 0.0
    @ObservationIgnored private var demoSince = Date()
    private let demoTracks = [("Corrugations", "The Demo Car", "Unsealed Road", 214.0), ("Last Servo for 200 km", "The Demo Car", "Unsealed Road", 187.0), ("Roo Bar", "The Demo Car", "Unsealed Road", 243.0)]

    private static let plain = Color(red: 0.30, green: 0.33, blue: 0.38)

    @ObservationIgnored private let settings: Settings
    @ObservationIgnored let spotify = SpotifyRemote()
    @ObservationIgnored private var position = 0.0
    @ObservationIgnored private var positionAt = Date()
    @ObservationIgnored private var artworkFor = ""
    @ObservationIgnored private var hooked = false
    var problem: String?

    init(settings: Settings) {
        self.settings = settings
        spotify.onProblem = { [weak self] in self?.problem = $0 }
        spotify.onLink = { [weak self] on in
            guard let self, self.onSpotify else { return }
            if on { self.problem = nil; Task { await self.loadSpotify() } } else { self.position = self.elapsed; self.positionAt = Date(); self.playing = false }
        }
        spotify.onState = { [weak self] s in self?.spotifyChanged(s) }
    }

    var onSpotify: Bool { settings.musicSource == .spotify }
    /// Set up well enough to press play.
    var ready: Bool { onSpotify ? !settings.spotifyID.isEmpty : allowed }

    func start() {
        spotify.use(settings.spotifyID)
        if !onSpotify { if allowed { hook() }; return }
        guard ready, !demo else { return }
        // Something else is already playing, perhaps Spotify itself, so don't talk over it.
        if settings.autoPlay, !AVAudioSession.sharedInstance().isOtherAudioPlaying { started = Date(); spotify.play("") } else { spotify.reconnect() }
    }
    @ObservationIgnored private var started = Date.distantPast
    /// The phone has just joined the car. Carries on with the last music, unless something is already playing.
    func startInCar() {
        guard settings.playInCar, ready, !demo, !playing, Date().timeIntervalSince(started) > 30 else { return }
        guard !AVAudioSession.sharedInstance().isOtherAudioPlaying else { resumed(); return }
        started = Date()
        if onSpotify { spotify.play("") } else { player.play() }
    }
    static var inCar: Bool { AVAudioSession.sharedInstance().currentRoute.outputs.contains { ConnectRule.isCarAudio($0.portName) } }

    /// Back in the app: catch up with Spotify, but never switch apps uninvited.
    func resumed() { if onSpotify, !demo { spotify.reconnect() } }
    func suspended() { if onSpotify { spotify.disconnect() } }

    func connectSpotify(_ id: String) {
        problem = nil; demo = false; clear()
        settings.spotifyID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        spotify.use(settings.spotifyID)
        if !settings.spotifyID.isEmpty { spotify.play("") }
    }

    func use(_ s: MusicSource) {
        guard s != settings.musicSource else { return }
        pause(); spotify.disconnect(); demo = false
        settings.musicSource = s; clear()
        if s == .spotify { spotify.reconnect() } else if allowed { hook() }
    }
    private func clear() { title = nil; artist = ""; album = ""; artwork = nil; tint = Self.plain; playing = false; duration = 0; playlists = []; albums = []; artists = []; artworkFor = "" }

    private func spotifyChanged(_ s: SPTAppRemotePlayerState) {
        guard onSpotify, !demo else { return }
        let t = s.track
        title = t.name; artist = t.artist.name; album = t.album.name
        duration = Double(t.duration) / 1000; position = Double(s.playbackPosition) / 1000; positionAt = Date()
        playing = !s.isPaused; shuffle = s.playbackOptions.isShuffling
        let uri = t.uri
        guard uri != artworkFor else { return }
        artworkFor = uri
        spotify.artwork(t) { [weak self] i in
            guard let self, self.artworkFor == uri else { return }
            self.artwork = i; self.tint = Self.averageColour(i) ?? Self.plain
        }
    }
    private func loadSpotify() async {
        if let l = await spotify.library(.playlists) { playlists = l }
        if let l = await spotify.library(.albums) { albums = l }
        if let l = await spotify.library(.artists) { artists = l }
    }

    func request() async {
        let s = await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { @Sendable in c.resume(returning: $0) } }
        allowed = s == .authorized; asked = true
        if allowed { demo = false; hook() }
    }

    private func hook() {
        guard !hooked else { refresh(); return }
        hooked = true
        player.beginGeneratingPlaybackNotifications()
        for n in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange, .MPMusicPlayerControllerPlaybackStateDidChange] {
            NotificationCenter.default.addObserver(forName: n, object: player, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        }
        refresh()
        Task { await loadLibrary() }
    }

    private func refresh() {
        guard !demo, !onSpotify else { return }
        let i = player.nowPlayingItem
        title = i?.title; artist = i?.artist ?? ""; album = i?.albumTitle ?? ""; duration = i?.playbackDuration ?? 0
        playing = player.playbackState == .playing
        shuffle = player.shuffleMode == .songs || player.shuffleMode == .albums
        artwork = i?.artwork?.image(at: CGSize(width: 400, height: 400))
        tint = artwork.flatMap(Self.averageColour) ?? Self.plain
    }

    private func loadLibrary() async {
        func pack(_ q: MPMediaQuery, _ name: (MPMediaItemCollection) -> String?, _ sub: (MPMediaItemCollection) -> String) -> [MusicList] {
            (q.collections ?? []).prefix(300).compactMap { c in name(c).map { MusicList(id: "\(c.persistentID)", title: $0, subtitle: sub(c), items: c) } }
        }
        playlists = pack(.playlists(), { $0.value(forProperty: MPMediaPlaylistPropertyName) as? String }, { "\($0.count) songs" })
        albums = pack(.albums(), { $0.representativeItem?.albumTitle }, { $0.representativeItem?.albumArtist ?? "" })
        artists = pack(.artists(), { $0.representativeItem?.artist }, { "\($0.count) songs" })
    }

    func useDemo() {
        guard !ready else { return }
        demo = true; demoIndex = 0; demoElapsed = 41; demoSince = Date(); playing = true
        applyDemo()
    }
    func endDemo() { if demo { demo = false; title = nil; artist = ""; album = ""; playing = false } }
    private func applyDemo() { let t = demoTracks[demoIndex]; title = t.0; artist = t.1; album = t.2; duration = t.3 }

    var elapsed: Double {
        if demo { return min(duration, demoElapsed + (playing ? Date().timeIntervalSince(demoSince) : 0)) }
        if onSpotify { return min(duration, position + (playing ? Date().timeIntervalSince(positionAt) : 0)) }
        let t = allowed ? player.currentPlaybackTime : 0
        return t.isFinite ? t : 0
    }

    func toggle() {
        if demo { if playing { demoElapsed = elapsed } else { demoSince = Date() }; playing.toggle(); return }
        if onSpotify { if playing { spotify.pause() } else { spotify.play("") }; return }
        if playing { player.pause() } else { player.play() }
    }
    func play() { if !playing { toggle() } }
    func pause() { if playing { toggle() } }
    func next() { step(1) }
    func previous() { step(-1) }
    private func step(_ d: Int) {
        if demo { demoIndex = (demoIndex + d + demoTracks.count) % demoTracks.count; demoElapsed = 0; demoSince = Date(); applyDemo(); return }
        if onSpotify { if d > 0 { spotify.next() } else if elapsed > 4 { seek(0) } else { spotify.previous() }; return }
        if d > 0 { player.skipToNextItem() } else if elapsed > 4 { player.skipToBeginning() } else { player.skipToPreviousItem() }
    }
    func seek(_ s: Double) { if demo { demoElapsed = s; demoSince = Date() } else if onSpotify { position = s; positionAt = Date(); spotify.seek(s) } else { player.currentPlaybackTime = s } }
    func toggleShuffle() { shuffle.toggle(); if demo { return }; if onSpotify { spotify.shuffle(shuffle) } else { player.shuffleMode = shuffle ? .songs : .off } }
    func play(_ c: MusicList) {
        if let i = c.items { player.setQueue(with: i); player.play() } else { spotify.play(c.id) }
    }

    /// Voice search across the library. Returns what it started, or nil.
    func play(matching text: String) async -> String? {
        guard ready else { return nil }
        let t = text.lowercased()
        if let c = (playlists + albums + artists).first(where: { $0.title.lowercased().contains(t) }) { play(c); return c.title }
        if onSpotify {
            guard let hit = await spotify.search(text) else { return nil }
            play(hit); return hit.title
        }
        let q = MPMediaQuery.songs()
        q.addFilterPredicate(MPMediaPropertyPredicate(value: text, forProperty: MPMediaItemPropertyTitle, comparisonType: .contains))
        guard let i = q.items, let first = i.first else { return nil }
        player.setQueue(with: MPMediaItemCollection(items: i)); player.play()
        return first.title
    }

    private static func averageColour(_ i: UIImage) -> Color? {
        guard let c = i.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(c, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Color(red: Double(px[0]) / 255, green: Double(px[1]) / 255, blue: Double(px[2]) / 255)
    }
}
