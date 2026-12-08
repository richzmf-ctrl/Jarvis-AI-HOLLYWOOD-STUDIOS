import SwiftUI
import UIKit

/// ZMF Hollywood Studios visual identity: cinematic black, champagne gold, charcoal, white type.
enum ZMF {
    static let black = Color(red: 0.02, green: 0.02, blue: 0.03)
    static let charcoal = Color(red: 0.09, green: 0.09, blue: 0.10)
    static let panel = Color(red: 0.13, green: 0.13, blue: 0.14)
    static let gold = Color(red: 0.851, green: 0.749, blue: 0.478)
    static let goldDeep = Color(red: 0.70, green: 0.56, blue: 0.27)
    static let ivory = Color(red: 0.96, green: 0.94, blue: 0.89)
    static let muted = Color.white.opacity(0.62)
    static let success = Color(red: 0.42, green: 0.80, blue: 0.55)
    static let warning = Color(red: 0.95, green: 0.70, blue: 0.30)
    static let danger = Color(red: 0.92, green: 0.38, blue: 0.36)

    static let goldGradient = LinearGradient(colors: [gold, goldDeep], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func title(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .semibold, design: .serif) }
    static func label(_ size: CGFloat = 13) -> Font { .system(size: size, weight: .medium, design: .default) }
    static func caps(_ size: CGFloat = 11) -> Font { .system(size: size, weight: .semibold, design: .default) }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial.opacity(0.55), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .background(ZMF.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(ZMF.gold.opacity(0.18), lineWidth: 1))
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(ZMF.caps(12)).tracking(2.4).foregroundStyle(ZMF.gold)
            if let subtitle { Text(subtitle).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GoldButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.black)
            .padding(.vertical, 13).padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(ZMF.goldGradient, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(ZMF.gold)
            .padding(.vertical, 11).padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .overlay(Capsule().stroke(ZMF.gold.opacity(0.6), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = ZMF.gold
    var body: some View {
        Text(text.uppercased())
            .font(ZMF.caps(9)).tracking(1.2)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.4), lineWidth: 0.5))
    }
}

struct XPBar: View {
    let fraction: Double
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(ZMF.goldGradient).frame(width: max(4, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

struct CinematicBackground: View {
    var body: some View {
        ZStack {
            ZMF.black
            RadialGradient(colors: [ZMF.gold.opacity(0.10), .clear], center: .top, startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

extension View {
    func zmfScreen() -> some View {
        self.scrollContentBackground(.hidden)
            .background(CinematicBackground())
            .toolbarBackground(ZMF.black.opacity(0.9), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
