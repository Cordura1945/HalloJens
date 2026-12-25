import SwiftUI

enum OrbMood: Equatable {
    case connecting, listening, speaking, muted
}

/// Die Kugel: hört sie zu, ist sie ein offener Ring wie im App-Symbol. Spricht sie, füllt sie sich mit Tinte.
/// Die fünf Balken in der Mitte folgen der Stimme, die gerade zu hören ist.
struct OrbView: View {
    let levels: SoundLevels
    let mood: OrbMood
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = OrbMotion()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
            Canvas { context, size in
                motion.advance(to: timeline.date.timeIntervalSinceReferenceDate, levels: levels, mood: mood)
                draw(&context, size)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let side = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let voice = motion.voice
        let mic = motion.mic
        let time = motion.time
        let calm = reduceMotion ? 0.0 : 1.0
        let breath = 1 + 0.015 * sin(time * 1.3) * calm
        let radius = side * 0.33 * breath * (1 + 0.05 * voice * calm)

        // Wellen, die beim Sprechen nach außen laufen
        if !reduceMotion {
            for i in 0..<3 {
                let progress = (motion.ripple + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                let ring = radius + (side * 0.5 - radius) * progress
                let opacity = (1 - progress) * 0.22 * motion.fill * min(1, voice * 1.6)
                if opacity > 0.004 {
                    let rect = CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(Theme.ink.opacity(opacity)), lineWidth: 2.5)
                }
            }
        }

        // Körper mit weich bewegter Kante
        let wobble = (0.007 + 0.017 * max(voice, mic * 0.7)) * calm
        var body = Path()
        let steps = 120
        for step in 0...steps {
            let angle = Double(step) / Double(steps) * 2 * .pi
            let wave = sin(angle * 3 + time * 1.4) * 0.55 + sin(angle * 5 - time * 1.9) * 0.3 + sin(angle * 2 - time * 0.8) * 0.35
            let r = radius * (1 + wobble * wave)
            let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if step == 0 { body.move(to: point) } else { body.addLine(to: point) }
        }
        body.closeSubpath()

        let glow = Gradient(colors: [Theme.ink.opacity(0.80 * motion.fill), Theme.ink.opacity(motion.fill)])
        context.fill(body, with: .radialGradient(glow, center: CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.45),
                                                 startRadius: 0, endRadius: radius * 1.7))
        context.stroke(body, with: .color(Theme.ink), style: StrokeStyle(lineWidth: side * 0.028, lineJoin: .round))

        // Sprachwelle aus dem App-Symbol
        let shape: [Double] = [0.32, 0.75, 1.0, 0.68, 0.32]
        let barWidth = side * 0.036
        let gap = side * 0.066
        for (i, base) in shape.enumerated() {
            let travel = 0.5 + 0.5 * sin(time * 3.2 - Double(i) * 0.9)
            let height: Double
            switch mood {
            case .connecting: height = 0.05 + 0.13 * base * (reduceMotion ? 0.6 : travel)
            case .muted: height = 0.036
            case .listening: height = 0.045 + base * (0.05 + 0.26 * mic * (0.65 + 0.35 * travel))
            case .speaking: height = 0.045 + base * (0.05 + 0.30 * voice * (0.6 + 0.4 * travel))
            }
            motion.bars[i] += (height - motion.bars[i]) * 0.22
            let barHeight = max(barWidth, side * motion.bars[i])
            let rect = CGRect(x: center.x + Double(i - 2) * gap - barWidth / 2, y: center.y - barHeight / 2,
                              width: barWidth, height: barHeight)
            let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
            context.fill(bar, with: .color(Theme.ink.opacity(1 - motion.fill)))
            context.fill(bar, with: .color(Theme.paper.opacity(motion.fill)))
        }
    }
}

/// Geglättete Werte zwischen zwei Bildern. Absichtlich keine beobachtete Klasse.
private final class OrbMotion {
    var voice = 0.0
    var mic = 0.0
    var fill = 0.0
    var ripple = 0.0
    var time = 0.0
    var bars = [Double](repeating: 0.04, count: 5)
    private var last: Double?

    func advance(to now: Double, levels: SoundLevels, mood: OrbMood) {
        let step = min(0.05, max(0, now - (last ?? now)))
        last = now
        time += step
        func ease(_ value: inout Double, _ target: Double, rise: Double, fall: Double) {
            value += (target - value) * min(1, step * (target > value ? rise : fall))
        }
        ease(&voice, mood == .speaking ? Double(levels.voice) : 0, rise: 18, fall: 7)
        ease(&mic, mood == .listening ? Double(levels.mic) : 0, rise: 18, fall: 7)
        ease(&fill, mood == .speaking ? 1 : 0, rise: 7, fall: 5)
        ripple = (ripple + step * 0.45).truncatingRemainder(dividingBy: 1)
    }
}
