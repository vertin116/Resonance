import SwiftUI

enum ResonanceDesign {
    static let hit: CGFloat = 44
    static let gap: CGFloat = 12
    static let corner: CGFloat = 22
    static let title = Font.title2.bold()
    static let caption = Font.caption.monospacedDigit()
    static let shadow = Color.black.opacity(0.18)
    static let change = Animation.easeInOut(duration: 0.32)
    static let settle = Animation.spring(duration: 0.35, bounce: 0.08)
    static let selection = SensoryFeedback.selection
    static let sound = "slider.horizontal.3"

    static func margin(_ width: CGFloat) -> CGFloat { width < 390 ? 18 : 26 }
    static func cover(width: CGFloat, height: CGFloat, immersive: Bool) -> CGFloat {
        let space = width - 2 * margin(width)
        return max(1, min(space, max(174, height * (immersive ? 0.55 : 0.435))))
    }
    static func skip(_ delta: CGSize) -> Bool {
        abs(delta.width) > 72 && abs(delta.width) > abs(delta.height) * 2
    }
}

struct FloatingSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ResonanceDesign.corner, style: .continuous)
        if opaque || contrast == .increased {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
                .overlay(shape.stroke(.primary.opacity(0.38)))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .shadow(color: ResonanceDesign.shadow, radius: 8, y: 2)
        }
    }
}

enum StageLayout: String, CaseIterable {
    case last = "上次使用", cover = "标准封面", large = "沉浸封面", disc = "黑胶唱片", text = "全屏歌词"
    func apply(to store: UserDefaults = .standard) {
        guard self != .last else { return }
        store.set(self == .large, forKey:"largeCover")
        store.set(self == .disc, forKey:"vinyl")
        store.set(self == .text, forKey:"showLyrics")
    }
}

enum BackdropMode: String, CaseIterable {
    case palette = "静态取色", blur = "模糊封面", flow = "流体渐变", solid = "纯色", system = "系统背景"
}
