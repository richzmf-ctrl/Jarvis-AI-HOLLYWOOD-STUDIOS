import SwiftUI

enum Theme {
    static let black = Color(red: 0.01, green: 0.02, blue: 0.05)
    static let midnight = Color(red: 0.03, green: 0.07, blue: 0.16)
    static let panel = Color(red: 0.05, green: 0.10, blue: 0.22).opacity(0.85)
    static let electric = Color(red: 0.20, green: 0.70, blue: 1.00)
    static let glow = Color(red: 0.45, green: 0.85, blue: 1.00)
    static let warn = Color.orange
    static let bad = Color.red
    static var background: some View {
        LinearGradient(colors: [black, midnight], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
    }
}

struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title.uppercased()).font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(Theme.glow) }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.electric.opacity(0.35), lineWidth: 1))
    }
}

struct StatTile: View {
    let label: String; let value: String; var tint: Color = Theme.electric
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.monospacedDigit().weight(.bold)).foregroundStyle(tint)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ScreenScaffold<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            Theme.background
            ScrollView { VStack(spacing: 14) { content }.padding() }
        }
        .navigationTitle(title)
        .toolbarBackground(Theme.black, for: .navigationBar)
    }
}

/// Animated circular AI core.
struct JarvisCoreGlyph: View {
    var active: Bool
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<4) { i in
                    Circle()
                        .trim(from: 0, to: 0.62 + 0.1 * Double(i))
                        .stroke(Theme.electric.opacity(0.9 - Double(i) * 0.18), style: StrokeStyle(lineWidth: CGFloat(3 - Double(i) * 0.5), lineCap: .round, dash: i % 2 == 0 ? [] : [4, 6]))
                        .rotationEffect(.degrees(t * (active ? 90 : 25) * (i % 2 == 0 ? 1 : -1) + Double(i) * 40))
                        .padding(CGFloat(i) * 14)
                }
                Circle().fill(RadialGradient(colors: [Theme.glow, Theme.electric.opacity(0.2), .clear], center: .center, startRadius: 2, endRadius: 46))
                    .scaleEffect(1 + 0.08 * sin(t * (active ? 6 : 2)))
                    .padding(40)
            }
            .shadow(color: Theme.electric.opacity(0.7), radius: 18)
        }
    }
}

extension View {
    func jarvisButton(_ prominent: Bool = true) -> some View {
        self.font(.callout.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Capsule().fill(prominent ? Theme.electric.opacity(0.85) : Theme.panel))
            .overlay(Capsule().stroke(Theme.electric.opacity(0.6)))
            .foregroundStyle(prominent ? Color.black : Theme.glow)
    }
}
