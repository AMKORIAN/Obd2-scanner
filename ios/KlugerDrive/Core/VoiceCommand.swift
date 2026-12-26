import Foundation

enum VoiceCommand: Equatable {
    case navigate(String), goHome, goWork, stopNavigation, nearby(String)
    case call(String), message(String, String)
    case play(String?), pause, next, previous
    case fuel, engine, codes, weather, parked, eta, speed, calendar, hud
    case unknown(String)

    static func parse(_ raw: String) -> VoiceCommand {
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        var said = raw.lowercased().trimmingCharacters(in: trim)
        for p in ["please ", "please, ", "can you please ", "could you please "] where said.hasPrefix(p) { said = said.dropFirst(p.count).trimmingCharacters(in: trim) }
        // Manners at the end are dropped too, except from a song title or the words of a message.
        let s = said.hasSuffix(" please") ? said.dropLast(7).trimmingCharacters(in: trim) : said
        // Matches from the start of a word, so "train" isn't rain and "orange" isn't range.
        func has(_ w: String...) -> Bool { w.contains { (" " + s).contains(" " + $0) } }
        func after(_ prefixes: [String], in words: String? = nil) -> String? {
            let s = words ?? s
            for p in prefixes where s.hasPrefix(p + " ") {
                let rest = s.dropFirst(p.count + 1).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest }
            }
            return nil
        }
        if has("stop navigat", "end navigat", "cancel navigat", "end route", "cancel route", "stop directions") { return .stopNavigation }
        if ["take me home", "take me to home", "navigate to home", "go to home", "drive to home", "go home", "navigate home", "drive home", "directions home", "home", "let's go home"].contains(s) { return .goHome }
        if ["take me to work", "navigate work", "go to work", "navigate to work", "drive to work", "directions to work", "work"].contains(s) { return .goWork }
        func message(in words: String) -> String? { after(["message", "text", "send a message to", "send a text to"], in: words) ?? (s.hasPrefix("tell me ") ? nil : after(["tell"], in: words)) }
        if let r = message(in: said) {
            for sep in [" saying ", " that ", " to say "] {
                if let x = r.range(of: sep) { return .message(String(r[..<x.lowerBound]), String(r[x.upperBound...])) }
            }
            return .message(message(in: s) ?? r, "")
        }
        if let r = after(["call", "phone", "ring", "dial"]) { return .call(r) }
        if ["pause", "stop", "pause music", "stop music", "stop the music", "pause the music"].contains(s) { return .pause }
        if has("next song", "next track", "skip") || s == "next" { return .next }
        if has("previous song", "previous track", "last song", "go back a song") || s == "previous" { return .previous }
        if ["play", "play music", "play some music", "resume", "play something", "resume music"].contains(s) { return .play(nil) }
        if let r = after(["play"], in: said) { return .play(r) }
        if has("where did i park", "where's my car", "where is my car", "where's the car", "parked") { return .parked }
        if let r = after(["navigate to", "take me to", "directions to", "drive to", "go to", "get me to", "navigate"]) {
            for p in ["the nearest ", "the closest ", "nearest ", "closest "] where r.hasPrefix(p) { return .nearby(String(r.dropFirst(p.count))) }
            return .navigate(r)
        }
        let places: [(String, [String])] = [("petrol station", ["petrol", "fuel up", "servo", "gas station", "fuel station"]), ("coffee", ["coffee", "cafe", "café"]),
                                            ("parking", ["parking", "car park"]), ("fast food", ["food", "hungry", "restaurant"]),
                                            ("supermarket", ["supermarket", "groceries"])]
        if has("find", "nearest", "nearby", "closest", "hungry", "where can i") {
            for (q, words) in places where words.contains(where: s.contains) { return .nearby(q) }
            if let r = after(["find me a", "find me", "find a", "find", "nearest", "where's the nearest", "closest"]) { return .nearby(r) }
        }
        if has("fuel", "range", "how much petrol", "tank", "how far can i", "how far can we", "until empty", "till empty", "before empty", "until i run out", "before i run out") { return .fuel }
        if has("engine light", "trouble code", "fault", "any codes", "warning light") { return .codes }
        if has("how's my car", "how is my car", "how's the car", "how is the car", "engine", "coolant", "kluger", "car health") { return .engine }
        if has("weather", "rain", "temperature", "umbrella") { return .weather }
        if has("when will i", "how long", "eta", "arrive", "how far") { return .eta }
        if has("how fast", "my speed") { return .speed }
        if has("calendar", "next meeting", "next appointment", "my day") { return .calendar }
        if has("head up", "heads up", "heads-up", "head-up", "hud", "windscreen") { return .hud }
        return .unknown(raw)
    }
}
