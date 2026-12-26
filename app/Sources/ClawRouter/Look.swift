import SwiftUI

/// Many separate streams that come together and leave as one even flow.
struct Streams: View {
    /// 0: all tangled, 1: all in order. Setup moves it forward step by step.
    var order: Double
    /// Behind a page of text.
    var faint = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active

    var body: some View {
        ZStack {
            LinearGradient(colors: scheme == .dark
                ? [Color(red: 0.03, green: 0.10, blue: 0.14), Color(red: 0.05, green: 0.16, blue: 0.20), Color(red: 0.22, green: 0.10, blue: 0.09)]
                : [Color(red: 0.80, green: 0.92, blue: 0.95), Color(red: 0.93, green: 0.96, blue: 0.96), Color(red: 1.00, green: 0.84, blue: 0.76)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still || active == .inactive)) { time in
                Strands(order: order, time: still ? 0 : time.date.timeIntervalSinceReferenceDate, dark: scheme == .dark)
                    .opacity(faint ? 0.38 : 1)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct Strands: View, Animatable {
    var order: Double, time: Double, dark: Bool
    nonisolated var animatableData: Double { get { order } set { order = newValue } }

    private func y(_ u: Double, _ k: Double, _ slot: Double, _ height: Double) -> Double {
        // How far along this point is from loose to in line.
        let t: Double = min(1, max(0, (u - 0.72 + order * 0.62) / 0.42))
        let calm: Double = t * t * (3 - 2 * t)
        let slow: Double = sin(u * (4.4 + k * 0.55) + k * 1.9 + time * (0.16 + k * 0.018)) * 0.27
        let quick: Double = sin(u * 9 + k * 2.7 - time * 0.21) * 0.055
        return height * 0.56 + (slow + quick) * height * (1 - calm) + slot * calm
    }

    var body: some View {
        Canvas { context, size in
            let n = Service.all.count
            for (i, service) in Service.all.enumerated() {
                let k = Double(i), slot = (k - Double(n - 1) / 2) * 17
                var path = Path()
                for step in 0...90 {
                    let u = Double(step) / 90
                    let point = CGPoint(x: (u * 1.1 - 0.05) * size.width, y: y(u, k, slot, size.height))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                let line = StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)
                context.stroke(path.offsetBy(dx: 0, dy: 5), with: .color(.black.opacity(dark ? 0.28 : 0.07)), style: line)
                context.stroke(path, with: .color(service.color.opacity(dark ? 0.85 : 0.78)), style: line)
                context.stroke(path.offsetBy(dx: 0, dy: -2.5), with: .color(.white.opacity(dark ? 0.22 : 0.45)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

struct Logo: View {
    let service: Service
    var size: CGFloat = 40
    var body: some View {
        Image(nsImage: service.logo).resizable().scaledToFit()
            .frame(width: size * 0.52, height: size * 0.52)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(service.color.gradient, in: .rect(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// What is left, as a bar: green, amber from 30%, red from 10%.
struct Meter: View {
    let window: Status.Window
    var body: some View {
        HStack(spacing: 8) {
            Text(name).frame(width: 46, alignment: .leading).foregroundStyle(.primary.opacity(0.7))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.12))
                    Capsule().fill(color.gradient).frame(width: max(window.leftPct > 0 ? 5 : 0, g.size.width * Double(window.leftPct) / 100))
                }
            }
            .frame(height: 5)
            Text("\(window.leftPct)%").monospacedDigit().frame(width: 36, alignment: .trailing)
            Text(reset).foregroundStyle(.primary.opacity(0.7)).monospacedDigit().frame(width: 48, alignment: .trailing)
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(window.leftPct) percent left\(reset.isEmpty ? "" : ", resets in \(reset)")")
    }
    private var name: String { Self.name(window) }
    static func name(_ window: Status.Window) -> String { window.label.hasPrefix("7d") && !["Opus", "Sonnet"].contains(where: window.label.hasSuffix) ? "Week" : window.label.hasPrefix("7d") ? String(window.label.dropFirst(3)) : window.label.hasPrefix("24h") ? "Day" : String(window.label.prefix { $0 != " " }) }
    private var color: Color { Meter.color(window.leftPct) }
    static func color(_ left: Int) -> Color { left <= 10 ? .red : left <= 30 ? .orange : .green }
    private var reset: String { window.resetsAt.flatMap { Self.until($0) } ?? "" }

    static func until(_ iso: String, now: Date = .now) -> String? {
        // The services add fractions of a second or not, as they like.
        guard let date = try? Date(iso.replacing(/\.\d+/, with: ""), strategy: .iso8601) else { return nil }
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes <= 0 { return "now" }
        return minutes >= 1440 ? "\(minutes / 1440)d \(minutes % 1440 / 60)h" : minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}
