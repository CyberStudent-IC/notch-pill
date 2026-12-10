// The pill: a black notch-shaped capsule at the top center of every display. It shows the most important
// thing going on, by priority: recording > volume/brightness/battery banner > event about to start >
// now playing > idle row (next event today, connected headphones). Hidden only when nothing is active.
// Click-through by design.
import SwiftUI

enum PillPhase: Equatable { case hidden, recording, transcribing }

enum Banner: Equatable {
    case hud(HUDKind, Float, Bool)
    case battery(BatteryInfo)
}

enum Content: Equatable {
    case none, recording, banner(Banner), calendar(CalItem), playing(Track), upcoming(CalItem), headphones(BatteryInfo)
}

final class PillModel: ObservableObject {
    @Published var phase = PillPhase.hidden
    @Published var mode = RecMode.dictation
    @Published var mic = ""
    @Published var started = Date()
    @Published var level: Float = 0   // smoothed 0...1, updated ~30 Hz while recording
    @Published var banner: Banner?
    @Published var calendar: CalItem?
    @Published var playing: Track?
    @Published var audioApp: String?          // any Dock app playing sound
    @Published var upcoming: CalItem?         // next event later today (idle row)
    @Published var headphones: BatteryInfo?   // connected AirPods/headphones (idle row)

    var content: Content {
        if phase != .hidden { return .recording }
        if let banner { return .banner(banner) }
        if let calendar { return .calendar(calendar) }
        if let playing { return .playing(playing) }
        if let audioApp { return .playing(Track(title: audioApp, artist: "", app: audioApp, appOnly: true)) }
        if let upcoming { return .upcoming(upcoming) }
        if let headphones { return .headphones(headphones) }
        return .none
    }
}

extension RecMode {
    var color: Color {
        switch self {
        case .dictation: return Color(red: 1.0, green: 0.23, blue: 0.19)    // red
        case .teams: return Color(red: 0.62, green: 0.60, blue: 0.98)       // Teams lavender
        case .zoom: return Color(red: 0.16, green: 0.56, blue: 1.0)         // Zoom blue
        case .meeting: return Color(red: 1.0, green: 0.62, blue: 0.04)      // other call or recording: amber
        }
    }
}

/// Flat top with small outward "ears" (so it reads as part of the bezel), rounded bottom corners.
struct NotchShape: Shape {
    var ear: CGFloat = 6
    var radius: CGFloat = 12

    func path(in r: CGRect) -> Path {
        var p = Path()
        let e = min(ear, r.width / 4), rad = min(radius, r.height / 2, (r.width - 2 * e) / 2)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + e, y: r.minY + e), control: CGPoint(x: r.minX + e, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + e, y: r.maxY - rad))
        p.addQuadCurve(to: CGPoint(x: r.minX + e + rad, y: r.maxY), control: CGPoint(x: r.minX + e, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - e - rad, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - e, y: r.maxY - rad), control: CGPoint(x: r.maxX - e, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - e, y: r.minY + e))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - e, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Center bars. `level` nil = gentle idle motion (music without a tap), otherwise follows the voice.
struct VoiceBars: View {
    let level: Float?
    let active: Bool
    let maxHeight: CGFloat
    var count = 9
    private let shape: [CGFloat] = [0.45, 0.6, 0.78, 0.92, 1.0, 0.92, 0.78, 0.6, 0.45]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<count, id: \.self) { i in
                    let k = shape[(i * shape.count) / count]
                    let wob = 0.62 + 0.38 * sin(t * (6.5 + Double(i) * 1.3) + Double(i) * 1.1)
                    let lv: CGFloat = !active ? 0.12 + 0.1 * CGFloat(sin(t * 5 + Double(i) * 0.7) + 1) / 2
                        : level.map { CGFloat($0) * k * CGFloat(wob) } ?? (0.35 + 0.4 * CGFloat(abs(sin(t * (2.2 + Double(i) * 0.9) + Double(i)))))
                    Capsule().fill(.white.opacity(active ? 1 : 0.55))
                        .frame(width: 3, height: max(3, maxHeight * min(lv, 1)))
                }
            }
            .frame(height: maxHeight)
        }
    }
}

struct PillView: View {
    @ObservedObject var model: PillModel
    let height: CGFloat
    let width: CGFloat
    let notchGap: CGFloat   // width of a hardware notch to keep clear, 0 on displays without one
    var animated = true

    var body: some View {
        let c = model.content
        let shown = c != .none
        ZStack(alignment: .top) {
            NotchShape()
                .fill(.black)
                .overlay(row(c).opacity(shown ? 1 : 0))
                .frame(width: shown ? width : max(notchGap, 40), height: shown ? height : max(height - 10, 6))
                .opacity(shown ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(animated ? .spring(response: 0.3, dampingFraction: 0.82) : nil, value: c)
    }

    @ViewBuilder private func row(_ c: Content) -> some View {
        switch c {
        case .recording: split(left: AnyView(recLeft), right: AnyView(recRight))
        case .banner(.hud(let kind, let v, let muted)): hud(kind, v, muted)
        case .banner(.battery(let b)):
            split(left: AnyView(icon(b.symbol, b.low ? .red : .white)),
                  right: AnyView(HStack(spacing: 6) {
                      Text(b.name).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                      Text(b.text).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(b.low ? .red : .white)
                  }))
        case .calendar(let e):
            split(left: AnyView(HStack(spacing: 6) {
                      icon("calendar", Color(red: 1, green: 0.27, blue: 0.23))
                      Text(e.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                  }),
                  right: AnyView(TimelineView(.periodic(from: .now, by: 15)) { ctx in
                      Text(until(e.start, ctx.date)).font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.65))
                  }))
        case .upcoming(let e):
            split(left: AnyView(HStack(spacing: 6) {
                      icon("calendar", .white.opacity(0.75))
                      Text(e.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                  }),
                  right: AnyView(TimelineView(.periodic(from: .now, by: 30)) { ctx in
                      Text(later(e, ctx.date)).font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                  }))
        case .headphones(let b):
            split(left: AnyView(HStack(spacing: 6) {
                      icon(b.symbol, .white.opacity(0.8))
                      Text(b.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                  }),
                  right: AnyView(Text(b.text).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(b.low ? .red : .white)))
        case .playing(let t):
            split(left: AnyView(HStack(spacing: 6) {
                      icon(t.appOnly ? "waveform" : "music.note", t.appOnly ? .white.opacity(0.8) : t.app == "Spotify" ? Color(red: 0.12, green: 0.84, blue: 0.38) : Color(red: 0.98, green: 0.24, blue: 0.4))
                      Text(t.artist.isEmpty ? t.title : "\(t.title) · \(t.artist)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                  }),
                  right: AnyView(VoiceBars(level: nil, active: true, maxHeight: max(height - 16, 8), count: 4)))
        default: EmptyView()
        }
    }

    private func split(left: AnyView, right: AnyView) -> some View {
        HStack(spacing: 8) {
            left
            Spacer(minLength: max(notchGap, 6))
            right
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 2)
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 11, weight: .semibold)).foregroundStyle(color).frame(width: 14)
    }

    private func hud(_ kind: HUDKind, _ v: Float, _ muted: Bool) -> some View {
        let sym = kind == .brightness ? "sun.max.fill" : muted || v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        let shown = muted ? 0 : CGFloat(v)
        return HStack(spacing: 8) {
            icon(sym, .white)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: max(4, g.size.width * shown))
                }
            }
            .frame(height: 5)
            Text("\(Int((shown * 100).rounded()))").font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7)).frame(width: 22, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 2)
        .animation(.spring(response: 0.2, dampingFraction: 1), value: v)
    }

    private var recLeft: some View {
        HStack(spacing: 7) {
            PulsingDot(color: model.mode.color, steady: model.phase == .recording)
            VoiceBars(level: model.level, active: model.phase == .recording, maxHeight: max(height - 14, 8))
        }
    }

    private var recRight: some View {
        HStack(spacing: 5) {
            TimelineView(.periodic(from: model.started, by: 1)) { ctx in
                Text(elapsed(ctx.date)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            Text(model.phase == .transcribing ? "Transcribing" : model.mic)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
        }
    }

    private func elapsed(_ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(model.started)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "in 45m" inside two hours, otherwise the clock time ("2:30 PM"); "now" once it has started.
    private func later(_ e: CalItem, _ now: Date) -> String {
        let m = Int((e.start.timeIntervalSince(now) / 60).rounded(.up))
        if m <= 0 { return "now" }
        if m < 120 { return m < 60 ? "in \(m)m" : "in \(m / 60)h \(m % 60)m" }
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
        return f.string(from: e.start)
    }

    private func until(_ start: Date, _ now: Date) -> String {
        let m = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        return m > 0 ? "in \(m)m" : "now"
    }
}

struct PulsingDot: View {
    let color: Color
    let steady: Bool

    // No @State: the Command Line Tools ship without the SwiftUI macro plugin.
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: steady)) { ctx in
            let pulse = 0.675 + 0.325 * sin(ctx.date.timeIntervalSinceReferenceDate * 5)
            Circle().fill(color)
                .frame(width: 8, height: 8)
                .opacity(steady ? 1 : pulse)
        }
    }
}
