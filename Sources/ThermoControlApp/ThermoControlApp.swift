//
//  ThermoControlApp.swift
//  ThermoControl
//
//  Menu bar app for fan control on Apple Silicon Macs: Mac mini, MacBook, MacBook Pro, Mac Studio, iMac.
//

import AppKit
import Carbon.HIToolbox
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

    func applicationDidResignActive(_ notification: Notification) {
        menuBarController?.dismissPanel()
    }

    func openSettings() {
        menuBarController?.openSettings()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let menuBarController else { return .terminateNow }
        menuBarController.prepareForTermination()
        return .terminateLater
    }
}

@main
struct ThermoControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…", action: delegate.openSettings)
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

@MainActor
private final class MenuBarController: NSObject, NSWindowDelegate {
    private let appState = AppState()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = MenuBarPanel()
    private lazy var settingsController: NSWindowController = {
        let content = NSHostingController(rootView: ThermoControlSettingsView().environmentObject(appState))
        let window = NSWindow(contentViewController: content)
        window.title = "ThermoControl Settings"
        window.styleMask = [.titled, .closable]
        window.isRestorable = false
        window.center()
        return NSWindowController(window: window)
    }()
    private var panelHostID: UUID?

    private func makeHostingView(id: UUID) -> NSView {
        let view = NSHostingView(
            rootView: MenuBarView(openSettings: { [weak self] in self?.openSettings() })
                .environmentObject(appState)
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                    DispatchQueue.main.async {
                        guard let self, self.panel.isVisible, self.panelHostID == id else { return }
                        self.positionPanel(fitting: size)
                    }
                }
        )
        if #available(macOS 26, *) {
            view.safeAreaRegions = []
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.clear.cgColor
        }
        return view
    }
    private let badge = StatusBadge()
    private var stateObserver: AnyCancellable?
    private var renderPending = false
    private var renderedState: RenderedState?
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?
    private var spaceObserver: NSObjectProtocol?

    func prepareForTermination() {
        dismissPanel()
        appState.prepareForTermination()
    }

    override init() {
        super.init()
        guard let button = statusItem.button else {
            TFLogger.shared.error("Could not create menu-bar status button")
            return
        }

        button.target = self
        button.action = #selector(togglePanel(_:))
        button.sendAction(on: [.leftMouseUp])
        button.imagePosition = .imageOnly
        button.setAccessibilityIdentifier("com.thermocontrol.menu-bar")
        button.setAccessibilityLabel("ThermoControl")
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 2.5
        badge.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 5),
            badge.heightAnchor.constraint(equalToConstant: 5),
            badge.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -3),
            badge.topAnchor.constraint(equalTo: button.topAnchor, constant: 3),
        ])

        panel.delegate = self

        // @Published notifies before the change, so read the finished snapshot later.
        stateObserver = appState.objectWillChange.sink { [weak self] _ in
            self?.scheduleRender()
        }
        render()
    }

    @objc private func togglePanel(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if panel.isVisible {
            dismissPanel()
        } else {
            let id = UUID()
            let hostingView = makeHostingView(id: id)
            panelHostID = id
            panel.host(hostingView)
            guard positionPanel(fitting: hostingView.fittingSize) else {
                discardHostingView()
                TFLogger.shared.error("Could not position menu-bar panel")
                return
            }
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            guard panel.isVisible else {
                discardHostingView()
                TFLogger.shared.error("Could not show menu-bar panel")
                return
            }
            button.highlight(true)
            // Mouse tracking can clear the highlight after sending the button action.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.panel.isVisible else { return }
                self.statusItem.button?.highlight(true)
            }
            startDismissalMonitoring()
        }
    }

    @discardableResult
    private func positionPanel(fitting size: CGSize) -> Bool {
        guard let button = statusItem.button, let window = button.window, let screen = window.screen else {
            return false
        }
        let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let frame = MenuBarPanel.frame(fitting: size, anchor: CGPoint(x: buttonFrame.minX, y: window.frame.minY),
                                       visibleFrame: screen.visibleFrame)
        guard !frame.isEmpty else { return false }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        return true
    }

    func dismissPanel() {
        if panel.isVisible { panel.close() }
    }

    func openSettings() {
        dismissPanel()
        NSApp.activate()
        settingsController.showWindow(nil)
        settingsController.window?.makeKeyAndOrderFront(nil)
    }

    private func startDismissalMonitoring() {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [mouseDown, .keyDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.type == .keyDown {
                if event.keyCode == kVK_Escape {
                    self.dismissPanel()
                    return nil
                }
                let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
                if modifiers == .command {
                    switch event.charactersIgnoringModifiers?.lowercased() {
                    case ",": self.openSettings(); return nil
                    case "q": NSApp.terminate(nil); return nil
                    default: break
                    }
                }
                return event
            }

            if let window = event.window {
                if window === self.statusItem.button?.window { return event }
                if window === self.panel || window.parent === self.panel { return event }
            }
            self.dismissPanel()
            return event
        }
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            self?.dismissPanel()
        }
        if localEventMonitor == nil || globalEventMonitor == nil {
            TFLogger.shared.error("Could not install all panel dismissal event monitors")
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissPanel() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        discardHostingView()
        statusItem.button?.highlight(false)
        if let localEventMonitor { NSEvent.removeMonitor(localEventMonitor) }
        if let globalEventMonitor { NSEvent.removeMonitor(globalEventMonitor) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        localEventMonitor = nil
        globalEventMonitor = nil
        spaceObserver = nil
    }

    private func discardHostingView() {
        panelHostID = nil
        panel.contentView = nil
    }

    private func scheduleRender() {
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderPending = false
            self.render()
        }
    }

    private func render() {
        guard let button = statusItem.button else { return }
        let mode = appState.menuBarDisplayMode
        let fahrenheit = appState.useFahrenheit
        let snapshot = RenderedState(
            monitorState: appState.monitorState,
            fields: MenuBarFields(mode: mode, temperature: appState.menuBarTemperature,
                                  fahrenheit: fahrenheit, fans: appState.latestStatus?.fans ?? []),
            mode: mode,
            fahrenheit: fahrenheit,
            needsDaemonUpdate: appState.daemonVersionMismatch != nil
        )
        guard snapshot != renderedState else { return }
        renderedState = snapshot

        button.image = MenuBarLabelImage.make(glyph: mode.showsFanRPM ? nil : snapshot.iconName,
                                             text: snapshot.fields.text)
        badge.isHidden = !snapshot.needsDaemonUpdate && !(mode.showsFanRPM && snapshot.isSafetyOverride)
        badge.layer?.backgroundColor = (mode.showsFanRPM && snapshot.isSafetyOverride
                                        ? NSColor.systemRed : NSColor.systemOrange).cgColor
        button.setAccessibilityValue(snapshot.accessibilityValue)
    }

    private final class StatusBadge: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private struct RenderedState: Equatable {
        let monitorState: MonitorState
        let fields: MenuBarFields
        let mode: MenuBarDisplayMode
        let fahrenheit: Bool
        let needsDaemonUpdate: Bool

        var isSafetyOverride: Bool { monitorState == .safetyOverride }

        var iconName: String {
            switch monitorState {
            case .safetyOverride: return "exclamationmark.triangle.fill"
            case .active: return "fan.fill"
            case .idle: return "fan"
            }
        }

        var accessibilityValue: String {
            var parts: [String] = []
            if isSafetyOverride { parts.append("Thermal safety override active") }
            if needsDaemonUpdate { parts.append("Daemon update needed") }
            if mode.showsFanRPM {
                parts.append(fields.rpm.map { "\($0) RPM" } ?? "Fan speed unavailable")
            }
            if mode.showsTemperature {
                parts.append(fields.temperature.map { "\($0) degrees \(fahrenheit ? "Fahrenheit" : "Celsius")" }
                             ?? "Temperature unavailable")
            }
            return parts.joined(separator: ", ")
        }
    }
}
