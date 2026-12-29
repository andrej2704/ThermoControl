import AppKit

final class MenuBarPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }

    nonisolated static func frame(fitting size: CGSize, anchor: CGPoint, visibleFrame: CGRect) -> CGRect {
        let top = min(anchor.y, visibleFrame.maxY)
        let width = min(size.width.rounded(.up), visibleFrame.width)
        let height = min(size.height.rounded(.up), max(0, top - visibleFrame.minY))
        let left = min(max(anchor.x, visibleFrame.minX), visibleFrame.maxX - width)
        return CGRect(x: left, y: top - height, width: width, height: height)
    }
}
