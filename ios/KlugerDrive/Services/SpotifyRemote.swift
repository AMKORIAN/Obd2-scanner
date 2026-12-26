import SpotifyiOS
import UIKit

/// Talks to the Spotify app on this phone, which does the actual playing.
@MainActor final class SpotifyRemote: NSObject, SPTAppRemoteDelegate, SPTAppRemotePlayerStateDelegate {
    static let redirect = "klugerdrive://spotify-login"
    private static let scopes = ["playlist-read-private", "user-library-read", "user-follow-read"]

    var onState: ((SPTAppRemotePlayerState) -> Void)?
    /// Called when the link to Spotify comes up or goes away.
    var onLink: ((Bool) -> Void)?
    var onProblem: ((String) -> Void)?

    private var remote: SPTAppRemote?
    private var clientID = ""
    private var connecting = false
    /// What to play once connected. An empty string carries on with whatever was last playing.
    private var wanted: String?
    /// Whether this attempt may switch to Spotify and back if Spotify isn't running.
    private var mayOpenSpotify = false
    private var token: String? {
        get { Keychain.read("spotify") }
        set { Keychain.write("spotify", newValue) }
    }

    var isConnected: Bool { remote?.isConnected ?? false }
    var hasToken: Bool { token != nil }

    func use(_ id: String) {
        guard id != clientID else { return }
        remote?.disconnect(); remote = nil; connecting = false
        if !clientID.isEmpty { token = nil }
        clientID = id
        guard !id.isEmpty, let url = URL(string: Self.redirect) else { return }
        let r = SPTAppRemote(configuration: SPTConfiguration(clientID: id, redirectURL: url), logLevel: .none)
        r.connectionParameters.accessToken = token
        r.delegate = self
        remote = r
    }

    /// Plays something, starting Spotify first if it has to.
    func play(_ uri: String) {
        guard let remote else { return }
        if remote.isConnected { send(uri); return }
        wanted = uri; mayOpenSpotify = true
        if token != nil { link() } else { openSpotify() }
    }

    /// Picks up what Spotify is already playing, without leaving this app.
    func reconnect() {
        guard token != nil, !isConnected else { return }
        link()
    }

    private func link() {
        guard let remote, !connecting else { return }
        connecting = true
        remote.connectionParameters.accessToken = token
        remote.connect()
    }

    private func openSpotify() {
        guard let remote else { return }
        mayOpenSpotify = false
        remote.authorizeAndPlayURI(wanted ?? "", asRadio: false, additionalScopes: Self.scopes) { [weak self] installed in
            Task { @MainActor in if !installed { self?.wanted = nil; self?.onProblem?("Install Spotify on this iPhone and log in, then try again.") } }
        }
    }

    /// Spotify hands back here after it has been opened.
    func open(_ url: URL) {
        guard let p = remote?.authorizationParameters(from: url) else { return }
        if let t = p[SPTAppRemoteAccessTokenKey] {
            token = t; connecting = false
            link()
        } else if let e = p[SPTAppRemoteErrorDescriptionKey] { wanted = nil; onProblem?("Spotify said: \(e)") }
    }

    func disconnect() { connecting = false; if isConnected { remote?.disconnect() } }

    private func send(_ uri: String) {
        if uri.isEmpty { remote?.playerAPI?.resume(nil) } else { remote?.playerAPI?.play(uri, callback: { [weak self] _, e in
            Task { @MainActor in if e != nil { self?.onProblem?("Spotify couldn't play that.") } }
        }) }
    }
    func pause() { remote?.playerAPI?.pause(nil) }
    func next() { remote?.playerAPI?.skip(toNext: nil) }
    func previous() { remote?.playerAPI?.skip(toPrevious: nil) }
    func seek(_ seconds: Double) { remote?.playerAPI?.seek(toPosition: Int(seconds * 1000), callback: nil) }
    func shuffle(_ on: Bool) { remote?.playerAPI?.setShuffle(on, callback: nil) }
    func artwork(_ track: SPTAppRemoteTrack, _ done: @escaping @MainActor (UIImage) -> Void) {
        remote?.imageAPI?.fetchImage(forItem: track, with: CGSize(width: 600, height: 600), callback: { image, _ in
            Task { @MainActor in if let i = image as? UIImage { done(i) } }
        })
    }

    // MARK: Spotify's callbacks

    func appRemoteDidEstablishConnection(_ r: SPTAppRemote) {
        connecting = false
        r.playerAPI?.delegate = self
        r.playerAPI?.subscribe(toPlayerState: { _, _ in })
        onLink?(true)
        if let w = wanted { wanted = nil; mayOpenSpotify = false; send(w) }
    }
    func appRemote(_ r: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        connecting = false
        onLink?(false)
        // Spotify isn't running, or the hour-long permission ran out. Opening it fixes both.
        if mayOpenSpotify { openSpotify() }
    }
    func appRemote(_ r: SPTAppRemote, didDisconnectWithError error: Error?) { connecting = false; onLink?(false) }
    func playerStateDidChange(_ s: SPTAppRemotePlayerState) { onState?(s) }

    // MARK: Your library

    enum Shelf { case playlists, albums, artists }
    func library(_ shelf: Shelf) async -> [MusicList]? {
        switch shelf {
        case .playlists:
            struct R: Decodable { struct P: Decodable { struct O: Decodable { let display_name: String? }; let name: String, uri: String, owner: O? }; let items: [P?] }
            let r: R? = await get("me/playlists", ["limit": "50"])
            return r?.items.compactMap { $0 }.map { MusicList(id: $0.uri, title: $0.name, subtitle: $0.owner?.display_name ?? "") }
        case .albums:
            struct R: Decodable { struct I: Decodable { let album: Album }; let items: [I] }
            let r: R? = await get("me/albums", ["limit": "50"])
            return r?.items.map { MusicList(id: $0.album.uri, title: $0.album.name, subtitle: $0.album.artists?.first?.name ?? "") }
        case .artists:
            struct R: Decodable { struct A: Decodable { let items: [Named] }; let artists: A }
            let r: R? = await get("me/following", ["type": "artist", "limit": "50"])
            return r?.artists.items.map { MusicList(id: $0.uri, title: $0.name, subtitle: "Artist") }
        }
    }

    /// Best match for a spoken request: an artist with that name, otherwise the top song.
    func search(_ text: String) async -> MusicList? {
        struct Page<T: Decodable>: Decodable { let items: [T?] }
        struct Track: Decodable { let name: String, uri: String, artists: [Named]? }
        struct R: Decodable { let tracks: Page<Track>?, artists: Page<Named>? }
        guard let r: R = await get("search", ["q": text, "type": "track,artist", "limit": "3", "market": "from_token"]) else { return nil }
        if let a = r.artists?.items.compactMap({ $0 }).first(where: { $0.name.lowercased() == text.lowercased() }) { return MusicList(id: a.uri, title: a.name, subtitle: "Artist") }
        return r.tracks?.items.compactMap { $0 }.first.map { MusicList(id: $0.uri, title: $0.name, subtitle: $0.artists?.first?.name ?? "") }
    }

    private struct Named: Decodable { let name: String, uri: String }
    private struct Album: Decodable { let name: String, uri: String, artists: [Named]? }

    private func get<T: Decodable>(_ path: String, _ query: [String: String]) async -> T? {
        guard let token, var c = URLComponents(string: "https://api.spotify.com/v1/" + path) else { return nil }
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let u = c.url else { return nil }
        var r = URLRequest(url: u)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
}

/// Keeps the short-lived Spotify permission out of ordinary app storage.
enum Keychain {
    private static func query(_ key: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.klugerdrive.ios", kSecAttrAccount as String: key] }
    static func read(_ key: String) -> String? {
        var q = query(key), out: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    @discardableResult static func write(_ key: String, _ value: String?) -> Bool {
        SecItemDelete(query(key) as CFDictionary)
        guard let value else { return true }
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
