//
//  ThermoControlApp.swift
//  ThermoControl
//
//  Menu bar app for fan control on Apple Silicon Macs: Mac mini, MacBook, MacBook Pro, Mac Studio, iMac.
//

import AppKit
import Combine
import SwiftUI
import ThermoControlCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon — menu bar only
        NSApp.setActivationPolicy(.accessory)

        // Prevent duplicate instances
        let bundleID = Bundle.main.bundleIdentifier ?? "com.thermocontrol.app"
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if running.count > 1 {
            TFLogger.shared.error("Another instance already running — quitting")
            NSApp.terminate(nil)
            return
        }

        menuBarController = MenuBarController()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Reset fans on quit so the daemon doesn't hold stale APP settings — but
        // ONLY if the app owns the hold. A CLI hold (`sudo thermocontrol max`) is the
        // user's deliberate, unsupervised choice; quitting the menu bar app must not
        // destroy it — that's the v0.1.7 arbitration feature. Synchronous on purpose:
        // the process is exiting, so an async write would be dropped; both calls are
        // bounded by the sendRaw timeout.
        guard menuBarController != nil else { return }
        let client = DaemonClient()
        if let state = try? client.readState(), state.owner == "app" {
            _ = try? client.execute(.resetAuto)
        }
        // owner == "cli" → leave the CLI hold alone; owner == "none" → nothing to reset.
    }
}

@main
struct ThermoControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
private final class MenuBarController: NSObject {
    private let appState = AppState()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var stateObserver: AnyCancellable?
    private var renderedState: RenderedState?

    override init() {
        super.init()
        guard let button = statusItem.button else {
            TFLogger.shared.error("Could not create menu-bar status button")
            return
        }

        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp])
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        button.setAccessibilityIdentifier("com.thermocontrol.menu-bar")
        button.setAccessibilityLabel("ThermoControl")

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: MenuBarView().environmentObject(appState)
        )

        // @Published notifies before the change, so read the finished snapshot later.
        stateObserver = appState.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.render()
            }
        }
        render()
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func render() {
        guard let button = statusItem.button else { return }
        let snapshot = RenderedState(
            monitorState: appState.monitorState,
            temperature: appState.menuBarTemperature,
            fahrenheit: appState.useFahrenheit,
            needsDaemonUpdate: appState.daemonVersionMismatch != nil
        )
        guard snapshot != renderedState else { return }
        renderedState = snapshot

        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let symbol = NSImage(systemSymbolName: snapshot.iconName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        if snapshot.needsDaemonUpdate, let symbol {
            button.image = NSImage(size: NSSize(width: 17, height: 16), flipped: false) { _ in
                symbol.draw(in: NSRect(x: 0, y: 0, width: 14, height: 14))
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: NSRect(x: 12, y: 11, width: 5, height: 5)).fill()
                return true
            }
        } else {
            symbol?.isTemplate = true
            button.image = symbol
        }
        button.title = snapshot.temperature.map { "\($0)°" } ?? ""
        button.setAccessibilityValue(snapshot.accessibilityValue)
    }

    private struct RenderedState: Equatable {
        let monitorState: MonitorState
        let temperature: Int?
        let fahrenheit: Bool
        let needsDaemonUpdate: Bool

        var iconName: String {
            switch monitorState {
            case .safetyOverride: return "exclamationmark.triangle.fill"
            case .active: return "fan.fill"
            case .idle: return "fan"
            }
        }

        var accessibilityValue: String {
            guard let temperature else { return "Temperature unavailable" }
            return "\(temperature) degrees \(fahrenheit ? "Fahrenheit" : "Celsius")"
        }
    }
}
