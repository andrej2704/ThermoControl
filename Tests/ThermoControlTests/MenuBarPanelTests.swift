import AppKit
import Testing

@testable import ThermoControlApp

@Suite("Menu bar panel placement")
struct MenuBarPanelTests {
    private let screen = CGRect(x: -1440, y: 80, width: 1440, height: 850)

    @MainActor
    @Test func backdropHostsContentAsThePanelResizes() throws {
        _ = NSApplication.shared
        let panel = MenuBarPanel()
        let hostedView = NSView()
        panel.host(hostedView)
        let backdrop = try #require(panel.contentView)

        if #available(macOS 26, *) {
            let glass = try #require(backdrop as? NSGlassEffectView)
            #expect(glass.contentView === hostedView)
        } else {
            let visualEffect = try #require(backdrop as? NSVisualEffectView)
            #expect(visualEffect.blendingMode == .behindWindow)
        }

        for height in [300.0, 416.0] {
            panel.setContentSize(NSSize(width: 284, height: height))
            backdrop.layoutSubtreeIfNeeded()
            #expect(backdrop.convert(hostedView.bounds, from: hostedView) == backdrop.bounds)
        }
    }

    @Test func resizingKeepsPanelFlushAndLeftAligned() {
        let anchor = CGPoint(x: -600, y: 930)
        let smaller = MenuBarPanel.frame(fitting: CGSize(width: 284, height: 300), anchor: anchor,
                                         visibleFrame: screen)
        let larger = MenuBarPanel.frame(fitting: CGSize(width: 284, height: 415.5), anchor: anchor,
                                        visibleFrame: screen)
        #expect(smaller == CGRect(x: -600, y: 630, width: 284, height: 300))
        #expect(larger == CGRect(x: -600, y: 514, width: 284, height: 416))
    }

    @Test func clampsPanelToStatusItemsVisibleScreen() {
        let size = CGSize(width: 284, height: 900)
        let right = MenuBarPanel.frame(fitting: size, anchor: CGPoint(x: -40, y: 920), visibleFrame: screen)
        let left = MenuBarPanel.frame(fitting: size, anchor: CGPoint(x: -1460, y: 920), visibleFrame: screen)
        #expect(right == CGRect(x: -284, y: 80, width: 284, height: 840))
        #expect(left == CGRect(x: -1440, y: 80, width: 284, height: 840))
    }
}
