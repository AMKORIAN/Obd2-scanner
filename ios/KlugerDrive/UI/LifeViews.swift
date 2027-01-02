import Contacts
import SwiftUI

// MARK: Music

struct MusicView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @Environment(\.openURL) private var openURL
    enum Tab: Hashable { case playing, playlists, albums, artists, apps }
    @State private var tab = Tab.playing
    var body: some View {
        VStack(spacing: 9) {
            TabPills(items: [(Tab.playing, "Now playing"), (.playlists, "Playlists"), (.albums, "Albums"), (.artists, "Artists"), (.apps, "Other apps")], selection: $tab)
            Group {
                switch tab {
                case .playing: if app.music.title == nil && !app.music.ready { ask } else { player }
                case .playlists: library(app.music.playlists, "playlists")
                case .albums: library(app.music.albums, "albums")
                case .artists: library(app.music.artists, "artists")
                case .apps: apps
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        }.padding(10)
    }
    @ViewBuilder private var ask: some View {
        if app.music.onSpotify { SpotifySetup() } else {
            EmptyNote(symbol: "music.note", title: "Play your Apple Music", detail: app.music.asked ? "Turn on Media & Apple Music for Kluger Drive in iPhone Settings." : "Kluger Drive controls the Music app, so your playlists keep going when you switch screens.", action: app.music.asked ? nil : "Allow music") { Task { await app.music.request() } }
        }
    }
    private var player: some View {
        let m = app.music
        return GeometryReader { g in
            let art = tall ? min(g.size.width - 80, g.size.height * 0.5) : g.size.height - 36
            let layout = tall ? AnyLayout(VStackLayout(spacing: 22)) : AnyLayout(HStackLayout(spacing: 26))
            layout {
                Artwork(size: max(60, art)).shadow(color: .black.opacity(0.35), radius: 16, y: 7)
                VStack(spacing: 12) {
                    VStack(spacing: 3) {
                        Text(m.title ?? "Nothing playing").font(.system(size: 26, weight: .medium)).foregroundStyle(c.ink).lineLimit(2)
                        Text(m.title == nil ? app.music.problem ?? (app.music.onSpotify ? "Press play to start Spotify" : "Pick a playlist to start") : [m.artist, m.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 17)).foregroundStyle(c.dim).lineLimit(1)
                    }.multilineTextAlignment(.center)
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        VStack(spacing: 5) {
                            GeometryReader { b in
                                ZStack(alignment: .leading) { Capsule().fill(c.raised); Capsule().fill(c.ink).frame(width: b.size.width * (m.duration > 0 ? min(1, m.elapsed / m.duration) : 0)) }.frame(height: 4).frame(maxHeight: .infinity)
                                    .contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onEnded { m.seek(max(0, min(1, $0.location.x / b.size.width)) * m.duration) })
                            }.frame(height: 26)
                            HStack { Text(clock(m.elapsed)); Spacer(); Text(clock(m.duration)) }.font(.system(size: 14)).monospacedDigit().foregroundStyle(c.dim)
                        }
                    }
                    Transport(large: true)
                    PillButton(m.shuffle ? "Shuffle on" : "Shuffle", "shuffle", tint: m.shuffle ? c.accent : nil) { m.toggleShuffle() }
                }.frame(maxWidth: .infinity)
            }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(colors: [m.tint.opacity(c.night ? 0.45 : 0.28), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)) }
    }
    private func clock(_ s: Double) -> String { let i = Int(max(0, s)); return "\(i / 60):\(String(format: "%02d", i % 60))" }

    @ViewBuilder private func library(_ list: [MusicList], _ what: String) -> some View {
        if !app.music.ready { ask } else if list.isEmpty { EmptyNote(symbol: "music.note.list", title: "No \(what) yet", detail: app.music.onSpotify ? "They appear here once Spotify has started. Press play on Now playing." : "Add some in the Music app and they'll appear here.") } else {
            ScrollView { LazyVStack(spacing: 0) { ForEach(list) { p in PlaceRow(symbol: "play.circle.fill", title: p.title, detail: p.subtitle) { app.music.play(p); withAnimation { tab = .playing } } } }.padding(.vertical, 8) }
        }
    }
    private var apps: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("These open the other app. Its sound keeps playing when you come back.").font(.system(size: 15)).foregroundStyle(c.dim).padding(14)
                ForEach([("Spotify", "spotify:"), ("Podcasts", "podcasts:"), ("YouTube Music", "youtubemusic:"), ("Audible", "audible:"), ("ABC listen", "abclisten:")], id: \.0) { n, u in
                    PlaceRow(symbol: "arrow.up.forward.app", title: n, detail: "") { openURL(URL(string: u)!) { ok in if !ok { app.obd.alert = CarAlert(title: "\(n) isn't installed", detail: "", symbol: "app.dashed", critical: false) } } }
                }
            }
        }
    }
}

/// Spotify only answers apps it knows, so the first time needs an ID from Spotify's own site.
struct SpotifySetup: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.openURL) private var openURL
    @State private var id = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Connect Spotify").font(.system(size: 24, weight: .medium)).foregroundStyle(c.ink)
                Text("One-time setup. It needs Spotify Premium and the Spotify app on this iPhone.").foregroundStyle(c.dim)
                step(1, "On Spotify's developer site, log in and create an app. Tick iOS.")
                step(2, "Paste in this redirect address and bundle ID.")
                VStack(alignment: .leading, spacing: 8) { copy(SpotifyRemote.redirect); copy(Bundle.main.bundleIdentifier ?? "app.klugerdrive.ios") }.padding(.leading, 34)
                step(3, "Copy the Client ID it gives you and paste it here.")
                HStack(spacing: 8) {
                    TextField("Client ID", text: $id).autocorrectionDisabled().textInputAutocapitalization(.never).font(.system(size: 16, design: .monospaced)).padding(.horizontal, 13).frame(height: 46).background(c.raised, in: .rect(cornerRadius: 10, style: .continuous))
                    PillButton("Connect", filled: true) { app.music.connectSpotify(id) }.disabled(!valid).opacity(valid ? 1 : 0.4)
                }.padding(.leading, 34)
                PillButton("Open Spotify's developer site", "safari") { openURL(URL(string: "https://developer.spotify.com/dashboard")!) }
                if let p = app.music.problem { Text(p).foregroundStyle(c.bad) }
            }.font(.system(size: 16)).padding(20).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.immediately)
    }
    private var valid: Bool { let t = id.trimmingCharacters(in: .whitespacesAndNewlines); return t.count == 32 && t.allSatisfy(\.isHexDigit) }
    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(n)").font(.dial(17)).foregroundStyle(c.dim).frame(width: 22); Text(t).foregroundStyle(c.ink) }
    }
    private func copy(_ t: String) -> some View {
        Button { UIPasteboard.general.string = t; app.obd.alert = CarAlert(title: "Copied", detail: t, symbol: "doc.on.doc", critical: false) } label: {
            HStack(spacing: 8) { Text(t).font(.system(size: 14, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7); Image(systemName: "doc.on.doc").font(.system(size: 13)) }.foregroundStyle(c.ink).padding(.horizontal, 12).frame(height: 44).background(c.raised, in: .rect(cornerRadius: 10, style: .continuous))
        }.buttonStyle(Press()).accessibilityLabel("Copy \(t)")
    }
}

// MARK: Phone

struct PhoneView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    enum Tab: Hashable { case favourites, contacts, keypad }
    @State private var tab = Tab.favourites
    @State private var number = ""
    @State private var search = ""
    var body: some View {
        VStack(spacing: 9) {
            TabPills(items: [(Tab.favourites, "Favourites"), (.contacts, "Contacts"), (.keypad, "Keypad")], selection: $tab)
            Group { switch tab { case .favourites: favourites; case .contacts: contacts; case .keypad: keypad } }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        }.padding(10)
    }
    @ViewBuilder private var favourites: some View {
        if app.settings.favourites.isEmpty { EmptyNote(symbol: "star.fill", title: "One-tap calls", detail: "Star people in Contacts and they'll be here as big buttons.", action: "Choose people") { withAnimation { tab = .contacts } } } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 16) {
                    ForEach(app.settings.favourites) { f in
                        Button { Phone.call(f.number) } label: { VStack(spacing: 8) { Avatar(name: f.name, size: 78); Text(f.name).font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink).lineLimit(1) }.frame(maxWidth: .infinity) }
                            .buttonStyle(Press()).contextMenu { Button("Remove", systemImage: "star.slash", role: .destructive) { app.settings.favourites.removeAll { $0 == f } } }
                    }
                }.padding(18)
            }
        }
    }
    private var contacts: some View {
        ContactPicker(search: $search) { p in
            if let n = p.numbers.first {
                let fav = FavouriteContact(name: p.name, number: n), on = app.settings.favourites.contains(fav)
                Button { if on { app.settings.favourites.removeAll { $0 == fav } } else { app.settings.favourites.append(fav) } } label: { Image(systemName: on ? "star.fill" : "star").font(.system(size: 19)).foregroundStyle(on ? c.accent : c.dim).frame(width: 48, height: 48) }.buttonStyle(Press()).accessibilityLabel(on ? "Remove from favourites" : "Add to favourites")
            }
        } choose: { p in if let n = p.numbers.first { Phone.call(n) } }
    }
    private var keypad: some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
        let layout = tall ? AnyLayout(VStackLayout(spacing: 20)) : AnyLayout(HStackLayout(spacing: 26))
        return layout {
            VStack(spacing: 14) {
                Text(number.isEmpty ? "Enter a number" : number).font(number.isEmpty ? .system(size: 19) : .dial(28)).foregroundStyle(number.isEmpty ? c.dim : c.ink).lineLimit(1).minimumScaleFactor(0.5).frame(height: 40)
                HStack(spacing: 12) {
                    Button { Phone.call(number) } label: { Image(systemName: "phone.fill").font(.system(size: 26)).foregroundStyle(.white).frame(width: 110, height: 58).background(Color(hex: 0x2C9447), in: .capsule) }.buttonStyle(Press()).disabled(number.isEmpty).opacity(number.isEmpty ? 0.45 : 1).accessibilityLabel("Call")
                    Button { _ = number.popLast() } label: { Image(systemName: "delete.left.fill").font(.system(size: 22)).foregroundStyle(c.ink).frame(width: 64, height: 58).background(c.raised, in: .capsule) }.buttonStyle(Press()).accessibilityLabel("Delete")
                }
            }.frame(maxWidth: .infinity)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                ForEach(keys, id: \.self) { k in Button { number += k } label: { Text(k).font(.dial(25, .medium)).foregroundStyle(c.ink).frame(maxWidth: .infinity, minHeight: 54).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous)) }.buttonStyle(Press()) }
            }.frame(maxWidth: 340)
        }.padding(18)
    }
}

struct Avatar: View {
    let name: String, size: CGFloat
    var body: some View {
        let set: [UInt32] = [0x4A4F57, 0x3C4654, 0x55504C, 0x44504C, 0x4E4958], h = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()).font(.system(size: size * 0.36, weight: .medium)).foregroundStyle(.white).frame(width: size, height: size).background(Color(hex: set[h % set.count]), in: .circle)
    }
}

struct ContactPicker<Extra: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Binding var search: String
    @ViewBuilder let extra: (Person) -> Extra
    let choose: (Person) -> Void
    var body: some View {
        let s = app.contacts
        if s.status == .notDetermined { EmptyNote(symbol: "person.crop.circle", title: "Your contacts", detail: "Used only on this phone, to call and message people.", action: "Allow contacts") { Task { await s.request() } } }
        else if s.people.isEmpty { EmptyNote(symbol: "person.crop.circle.badge.questionmark", title: "No contacts to show", detail: s.status == .denied ? "Turn on Contacts for Kluger Drive in iPhone Settings." : "People with a phone number will appear here.") }
        else {
            VStack(spacing: 0) {
                if !app.typingLocked { HStack { Image(systemName: "magnifyingglass").foregroundStyle(c.dim); TextField("Search", text: $search).autocorrectionDisabled() }.font(.system(size: 17)).padding(.horizontal, 13).frame(height: 46).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous)).padding(10) }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(s.people.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { p in
                            HStack(spacing: 0) {
                                Button { choose(p) } label: { HStack(spacing: 13) { Avatar(name: p.name, size: 40); VStack(alignment: .leading, spacing: 1) { Text(p.name).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink); Text(p.numbers.first ?? "").font(.system(size: 14)).foregroundStyle(c.dim) }.lineLimit(1); Spacer(minLength: 0) }.padding(.leading, 15).frame(minHeight: 58) }.buttonStyle(Press())
                                extra(p).padding(.trailing, 8)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Messages

struct MessagesView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @State private var search = ""
    @State private var picked = 0
    private var ready: [String] { [app.etaMessage(), "Running about 10 minutes late, sorry.", "I'm driving. Can I call you?", "I'm here.", "Leaving now."] }
    var body: some View {
        let layout = tall ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Pick a message").font(.system(size: 18, weight: .medium)).foregroundStyle(c.ink).padding(.bottom, 2)
                    ForEach(Array(ready.enumerated()), id: \.offset) { i, m in
                        let on = picked == i
                        Button { picked = i } label: {
                            HStack { Text(m).font(.system(size: 16)).foregroundStyle(on ? .white : c.ink).multilineTextAlignment(.leading); Spacer(minLength: 4); if on { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(.white) } }
                                .padding(.horizontal, 14).padding(.vertical, 12).background(on ? c.fill : c.raised, in: .rect(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(Press())
                    }
                    PillButton("Or say “Message Sam saying…”", "mic") { app.voice.toggle() }.padding(.top, 2)
                }.padding(14)
            }.panel()
            VStack(alignment: .leading, spacing: 0) {
                Text("2. Pick who gets it").font(.system(size: 18, weight: .medium)).foregroundStyle(c.ink).padding([.top, .horizontal], 14)
                ContactPicker(search: $search) { _ in EmptyView() } choose: { p in if let n = p.numbers.first { app.draft = .init(number: n, name: p.name, body: ready[picked]) } }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        }.padding(10)
    }
}

// MARK: Calendar

struct CalendarView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let cal = app.calendar
        Group {
            if cal.status == .notDetermined { EmptyNote(symbol: "calendar", title: "See what's next", detail: "Events with an address get a one-tap Go button.", action: "Allow calendar") { Task { await cal.request() } } }
            else if cal.events.isEmpty { EmptyNote(symbol: "calendar.badge.checkmark", title: cal.status == .fullAccess ? "Nothing this week" : "Calendar is turned off", detail: cal.status == .fullAccess ? "Your next seven days are clear." : "Turn on Calendars for Kluger Drive in iPhone Settings.") }
            else {
                let days = Dictionary(grouping: cal.events) { Calendar.current.startOfDay(for: max($0.start, Date())) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(days.keys.sorted(), id: \.self) { d in
                            Text(Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInTomorrow(d) ? "Tomorrow" : d.formatted(.dateTime.weekday(.wide).day().month())).font(.system(size: 18, weight: .medium)).foregroundStyle(c.ink).padding(.top, 6)
                            ForEach(days[d]!) { e in
                                HStack(spacing: 13) {
                                    Capsule().fill(e.color).frame(width: 5)
                                    VStack(alignment: .leading, spacing: 2) { Text(e.title).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink); Text([e.allDay ? "All day" : e.start.formatted(date: .omitted, time: .shortened), e.location].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 14)).foregroundStyle(c.dim) }.lineLimit(1)
                                    Spacer(minLength: 0)
                                    if let l = e.location, !l.lowercased().hasPrefix("http") {
                                        PillButton("Go", "location.north.fill", filled: true) { Task { if let k = e.coordinate { await app.go(to: Place(name: l.components(separatedBy: ",").first ?? l, subtitle: l, latitude: k.latitude, longitude: k.longitude)) } else if let p = await app.nav.bestMatch(l) { await app.go(to: p) } } }
                                    }
                                }.padding(12).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }.padding(14)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel().padding(10).onAppear { cal.load() }
    }
}

// MARK: Weather

struct WeatherView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    var body: some View {
        Group {
            if let f = app.weather.forecast {
                let layout = tall ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    VStack(spacing: 4) {
                        Text(f.place).font(.system(size: 19, weight: .medium)).foregroundStyle(c.ink).lineLimit(1)
                        Image(systemName: Forecast.symbol(f.code, day: f.isDay)).symbolRenderingMode(.hierarchical).foregroundStyle(c.ink).font(.system(size: 54, weight: .light)).frame(height: 76)
                        Text("\(Int(f.temp.rounded()))°").font(.dial(54)).foregroundStyle(c.ink)
                        Text(Forecast.text(f.code)).font(.system(size: 18, weight: .medium)).foregroundStyle(c.ink)
                        Text("Feels \(Int(f.feels.rounded()))° · Wind \(Int(f.wind)) km/h").font(.system(size: 14)).foregroundStyle(c.dim)
                    }.padding(16).frame(maxWidth: tall ? .infinity : 225, maxHeight: tall ? nil : .infinity).panel()
                    VStack(spacing: 0) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) { ForEach(f.hours) { h in VStack(spacing: 7) { Text(h.date.formatted(.dateTime.hour())).font(.system(size: 14)).foregroundStyle(c.dim); Image(systemName: Forecast.symbol(h.code, day: h.day)).symbolRenderingMode(.hierarchical).foregroundStyle(c.ink).font(.system(size: 21)).frame(height: 25); Text("\(Int(h.temp.rounded()))°").font(.dial(16)).foregroundStyle(c.ink); Text(h.rain >= 15 ? "\(h.rain)%" : " ").font(.system(size: 13)).foregroundStyle(c.accent) }.frame(width: 60) } }.padding(12)
                        }
                        Rectangle().fill(c.line).frame(height: 1)
                        ScrollView {
                            VStack(spacing: 0) { ForEach(f.days) { d in HStack { Text(Calendar.current.isDateInToday(d.date) ? "Today" : d.date.formatted(.dateTime.weekday(.wide))).frame(width: 104, alignment: .leading); Image(systemName: Forecast.symbol(d.code, day: true)).symbolRenderingMode(.hierarchical).frame(width: 34); Text(d.rain >= 15 ? "\(d.rain)%" : "").font(.system(size: 14)).foregroundStyle(c.accent).frame(width: 46); Spacer(); Text("\(Int(d.low.rounded()))°").foregroundStyle(c.dim); Text("\(Int(d.high.rounded()))°").fontWeight(.semibold).frame(width: 42, alignment: .trailing) }.font(.system(size: 16)).foregroundStyle(c.ink).padding(.horizontal, 16).frame(height: 42) }; Text("Weather data by Open-Meteo.com").font(.system(size: 13)).foregroundStyle(c.dim).padding(10) }
                        }
                    }.panel()
                }
            } else { EmptyNote(symbol: "cloud.sun.fill", title: app.weather.failed ? "Couldn't get the weather" : "Getting the weather", detail: app.location.location == nil ? "Waiting for your location." : "Needs a mobile signal.", action: app.weather.failed ? "Try again" : nil) { if let l = app.location.location { Task { await app.weather.refresh(l, force: true) } } }.panel() }
        }.padding(10)
    }
}

// MARK: Settings

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        @Bindable var s = app.settings
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("Your car") {
                    CarStage(paint: s.paint).frame(height: 120).padding(.vertical, 4).animation(.easeInOut(duration: 0.3), value: s.paint)
                    HStack(spacing: 0) {
                        ForEach(Paint.allCases) { p in
                            Button { s.paint = p } label: {
                                Circle().fill(LinearGradient(colors: p.swatch.map(Color.init(hex:)), startPoint: .top, endPoint: .bottom)).frame(width: 34, height: 34)
                                    .overlay { Circle().strokeBorder(c.line, lineWidth: 1) }.padding(5).overlay { Circle().strokeBorder(s.paint == p ? c.ink : .clear, lineWidth: 2) }.frame(maxWidth: .infinity, minHeight: 48)
                            }.buttonStyle(Press()).accessibilityLabel(p.name).accessibilityAddTraits(s.paint == p ? .isSelected : [])
                        }
                    }.frame(maxWidth: 420).frame(maxWidth: .infinity)
                    Picker("Day or night", selection: $s.appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    HStack { Text("Your name"); Spacer(); TextField("For the greeting", text: $s.name).multilineTextAlignment(.trailing).frame(maxWidth: 220) }.frame(minHeight: 44)
                }
                section("Driving") {
                    Stepper("Warn me above \(Int(s.speedLimit)) km/h", value: $s.speedLimit, in: 40...130, step: 10).frame(minHeight: 44)
                    Toggle("Show speed limits (NSW)", isOn: $s.showLimits).frame(minHeight: 44)
                    Toggle("Warn about speed cameras and school zones", isOn: $s.roadAlerts).frame(minHeight: 44)
                    if s.showLimits { Toggle("Tell me when I'm over the limit", isOn: $s.limitVoice).frame(minHeight: 44) }
                    Text("Limits\(RoadGuide.day(app.road.zonesDate).map { " from \($0)" } ?? "") and fixed cameras\(RoadGuide.day(app.road.camerasDate).map { " from \($0)" } ?? "") © State of New South Wales (Transport for NSW), CC BY. Mobile and phone-detection cameras aren't included. Roadworks and changed signs aren't known, so the signs always come first.").font(.system(size: 13)).foregroundStyle(c.dim)
                    Toggle("Spoken directions", isOn: $s.voiceGuidance).frame(minHeight: 44)
                    Toggle("Call out harsh driving", isOn: $s.driveCoach).frame(minHeight: 44)
                    Toggle("Voice only while moving", isOn: $s.lockTyping).frame(minHeight: 44)
                    Toggle("Avoid tolls", isOn: $s.avoidTolls).frame(minHeight: 44)
                    Toggle("Avoid motorways", isOn: $s.avoidHighways).frame(minHeight: 44)
                }
                section("Music") {
                    Toggle("Start playing when \(ConnectRule.carAudio) connects", isOn: $s.playInCar).frame(minHeight: 44)
                    Picker("Music app", selection: Binding(get: { s.musicSource }, set: { app.music.use($0) })) { ForEach(MusicSource.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    if s.musicSource == .spotify {
                        Toggle("Start playing when I open the app", isOn: $s.autoPlay).frame(minHeight: 44)
                        if s.spotifyID.isEmpty { PillButton("Set up Spotify", filled: true) { app.open(.music) } } else { PillButton("Set up Spotify again") { app.music.connectSpotify(""); app.open(.music) } }
                    }
                }
                section("Fuel") {
                    Picker("Fuel", selection: $s.fuelKind) { ForEach(FuelKind.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                    HStack { Text("Petrol prices"); Spacer(); if app.fuel.hasKey { PillButton("Remove key") { app.fuel.forgetKey() } } else { PillButton("Set up") { app.fuelTab = .prices; app.open(.fuel) } } }.frame(minHeight: 44)
                }
                section("Open automatically") {
                    Text("Your iPhone can open Kluger Drive and start your music by itself when it joins the car's Bluetooth audio, \(ConnectRule.carAudio). Set it up once in Apple's Shortcuts app:").foregroundStyle(c.dim)
                    ForEach(Array(["Tap Automation, then +", "Choose Bluetooth", "Pick \(ConnectRule.carAudio) as the device", "Tick Is Connected", "Choose Run Immediately, then Next", "Search for Kluger Drive and pick Start my drive", "Tap Done"].enumerated()), id: \.offset) { i, t in
                        HStack(alignment: .firstTextBaseline, spacing: 10) { Text("\(i + 1)").monospacedDigit().foregroundStyle(c.dim).frame(width: 18, alignment: .trailing); Text(t) }.frame(minHeight: 30)
                    }
                    Text("On newer versions, tap + for a new shortcut and then Automation. Already have one that opens Kluger Drive? It works too. An iPhone won't show an app while it's locked, so unlock it when you get in.").foregroundStyle(c.dim)
                    if let u = URL(string: "shortcuts://") { PillButton("Open Shortcuts", "arrow.up.right") { UIApplication.shared.open(u) } }
                }
                section("Where you parked") {
                    Text("Kluger Drive saves the spot when your iPhone disconnects from \(ConnectRule.carAudio), as long as the app was open during the drive. To save it even when the app is closed, set this up once in Shortcuts:").foregroundStyle(c.dim)
                    ForEach(Array(["Tap Automation, then +", "Choose Bluetooth, then \(ConnectRule.carAudio)", "Tick Is Disconnected and untick Is Connected", "Choose Run Immediately, then Next", "Search for Kluger Drive and pick Save parking spot", "Tap Place and choose Current Location", "Tap Done"].enumerated()), id: \.offset) { i, t in
                        HStack(alignment: .firstTextBaseline, spacing: 10) { Text("\(i + 1)").monospacedDigit().foregroundStyle(c.dim).frame(width: 18, alignment: .trailing); Text(t) }.frame(minHeight: 30)
                    }
                    Text("Can't find Save parking spot? Close Shortcuts completely and open it again.").foregroundStyle(c.dim)
                }
                section("Siri") {
                    Text("Say “Hey Siri”, then one of these:").foregroundStyle(c.dim)
                    ForEach(["How's my Kluger", "Kluger fuel range", "Take me home with Kluger", "Find petrol with Kluger", "Where did I park my Kluger"], id: \.self) { Text("“\($0)”").frame(minHeight: 30) }
                }
                section("Kluger") {
                    Toggle("Connect automatically", isOn: $s.autoConnect).frame(minHeight: 44)
                    row("Adapter", app.obd.isLive ? app.obd.adapterName : app.obd.statusText)
                    if app.obd.isLive { row("Car link", app.obd.protocolName); if let v = app.obd.vin { row("VIN", v) } }
                    row("Average fuel use", "\(fmt(s.economy, 1)) L/100 km")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            if app.obd.isDemo { PillButton("Leave demo") { app.obd.disconnect(); app.music.endDemo() } } else { PillButton("Demo car", "play.fill") { app.obd.startDemo(); app.music.useDemo() } }
                            if app.obd.hasRememberedAdapter { PillButton("Choose a different adapter") { app.openCar(.gauges); app.obd.chooseAnother() }; PillButton("Forget adapter") { app.obd.forgetAdapter() } }
                            ShareLink(item: app.obd.fullLog) { ButtonFace(title: "Share connection log", symbol: "square.and.arrow.up") }
                        }
                    }
                }
                Text("Trips, contacts and calendar stay on this phone. Searches and routes go to Apple Maps, and a rounded position goes to Open-Meteo for the weather. If you use Spotify, song requests go to Spotify. If you set up petrol prices, a rounded position goes to NSW FuelCheck. Receipts are read on this phone and never sent. Health and driving scores are guides, not a mechanic's inspection.").font(.system(size: 14)).foregroundStyle(c.dim)
            }.font(.system(size: 17)).foregroundStyle(c.ink).padding(16)
        }.scrollDismissesKeyboard(.immediately).panel().padding(10)
    }
    private func section<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View { VStack(alignment: .leading, spacing: 8) { Text(t).font(.system(size: 20, weight: .medium)); v() }.padding(.bottom, 6) }
    private func row(_ a: String, _ b: String) -> some View { HStack { Text(a); Spacer(); Text(b).foregroundStyle(c.dim).lineLimit(1) }.frame(minHeight: 40) }
}
