import SwiftUI

/// The Kluger itself, standing on a glossy floor. Its wheels turn with the real car's speed.
struct CarStage: View {
    @Environment(\.palette) private var c
    let paint: Paint; var speed = 0.0; var lights = false
    @State private var spin = Spin()

    private final class Spin {
        var angle = 0.0, last: Date?
        /// Slower than the real wheels: at 30 frames a second, true speed would look like flicker.
        func turn(_ now: Date, _ kmh: Double) -> Double {
            if let l = last { angle -= min(0.1, max(0, now.timeIntervalSince(l))) * min(660, kmh * 24) }
            last = now
            return angle
        }
    }
    static let width = 4740.0, height = 1800.0, floor = 260.0

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width / Self.width, g.size.height / (Self.height + Self.floor))
            ZStack {
                if lights {
                    Ellipse().fill(RadialGradient(colors: [.white.opacity(c.night ? 0.55 : 0.8), .white.opacity(0)], center: .center, startRadius: 0, endRadius: 620 * k))
                        .frame(width: 1300 * k, height: 900 * k).position(x: 240 * k, y: 935 * k)
                }
                TimelineView(.animation(minimumInterval: 1 / 30, paused: speed < 1)) { t in
                    let a = spin.turn(t.date, speed)
                    ZStack(alignment: .top) {
                        if c.night {
                            car(k, a).scaleEffect(y: -1).offset(y: (Self.height - 24) * k).opacity(0.22).blur(radius: 1.5)
                                .mask(alignment: .top) { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.floor * k).offset(y: (Self.height - 24) * k) }
                        } else {
                            Ellipse().fill(.black.opacity(0.28)).frame(width: 4500 * k, height: 90 * k).blur(radius: 60 * k).offset(y: 1700 * k)
                        }
                        car(k, a)
                    }
                }.frame(width: Self.width * k, height: (Self.height + Self.floor) * k, alignment: .top)
            }
            .frame(width: Self.width * k, height: (Self.height + Self.floor) * k)
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .accessibilityElement().accessibilityLabel("Your Kluger")
    }

    private func car(_ k: Double, _ angle: Double) -> some View {
        ZStack {
            Image("car-\(paint.rawValue)").resizable().interpolation(.high)
            ForEach([896.0, 3636.0], id: \.self) { x in
                Image("wheel").resizable().interpolation(.high).rotationEffect(.degrees(angle)).frame(width: 720 * k, height: 720 * k).position(x: x * k, y: 1428 * k)
            }
        }.frame(width: Self.width * k, height: Self.height * k)
    }
}
