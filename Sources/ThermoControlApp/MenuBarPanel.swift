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

    func host(_ view: NSView) {
        view.autoresizingMask = [.width, .height]

        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 16
            glass.contentView = view
            contentView = glass
        } else {
            let backdrop = MenuBarBackdrop.make()
            view.frame = backdrop.bounds
            backdrop.addSubview(view)
            contentView = backdrop
        }
    }

    private final class MenuBarBackdrop: NSVisualEffectView {
        static func make() -> MenuBarBackdrop {
            let radius: CGFloat = 10
            let maskSize = NSSize(width: 2 * radius + 1, height: 2 * radius + 1)
            let mask = NSImage(size: maskSize, flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                return true
            }
            // Keep the corners fixed as AppKit stretches the backdrop mask to the panel.
            mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
            mask.resizingMode = .stretch

            let backdrop = MenuBarBackdrop()
            backdrop.material = .menu
            backdrop.blendingMode = .behindWindow
            backdrop.state = .active
            backdrop.maskImage = mask
            backdrop.wantsLayer = true
            backdrop.layer?.cornerRadius = radius
            backdrop.layer?.masksToBounds = true
            return backdrop
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateBorder()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateBorder()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            updateBorder()
        }

        private func updateBorder() {
            layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 1)
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.borderColor = NSColor.separatorColor.cgColor
            }
        }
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
