import AppKit
import Combine
import SwiftUI

@main
struct SYSPULSEEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let theme = ThemeManager.shared
    private let monitor = SystemMonitor.shared

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var popoverController: NSHostingController<DashboardView>?
    private var floatingWindow: NSWindow?
    private var floatingHostingController: NSHostingController<DashboardView>?
    private var settingsWindow: NSWindow?

    private var isPoppedOut: Bool = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        theme.applyDockIconPolicy()
        setupMainMenu()
        setupStatusItem()
        setupPopover()
        bindTelemetryUpdates()
        updateStatusBarImage()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            toggleDashboard()
        }
        return true
    }

    // MARK: - Main Menu (Enables Cmd+, / Cmd+W / Cmd+Q / Copy-Paste in Search)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "SYSPULSE")
        appMenu.addItem(withTitle: "About SYSPULSE", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let igMenuItem = NSMenuItem(title: "\(CreatorInfo.handle) on Instagram", action: #selector(openCreatorInstagram), keyEquivalent: "")
        igMenuItem.target = self
        appMenu.addItem(igMenuItem)
        appMenu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit SYSPULSE", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (supports Cmd+C / Cmd+V / Cmd+A in Process filter field)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Status Item & Popover

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }

        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly

        DistributedNotificationCenter.default()
            .publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusBarImage()
            }
            .store(in: &cancellables)
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.appearance = NSAppearance(named: .darkAqua)
        pop.contentSize = NSSize(width: 700, height: 680)
        let controller = makeDashboardController(isFloating: false)
        popoverController = controller
        pop.contentViewController = controller
        popover = pop
    }

    private func makeDashboardController(isFloating: Bool) -> NSHostingController<DashboardView> {
        let rootView = DashboardView(
            monitor: monitor,
            theme: theme,
            isFloatingWindow: isFloating,
            onTogglePopOut: { [weak self] in
                self?.togglePopOutMode()
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onQuit: { [weak self] in
                self?.quitApp()
            }
        )
        let controller = NSHostingController(rootView: rootView)
        controller.view.wantsLayer = true
        return controller
    }

    // MARK: - Bindings

    private func bindTelemetryUpdates() {
        monitor.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusBarImage()
            }
            .store(in: &cancellables)

        theme.objectWillChange
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusBarImage()
            }
            .store(in: &cancellables)
    }

    private func updateStatusBarImage() {
        guard let button = statusItem.button else { return }
        let image = MenuBarStatusRenderer.renderStatusImage(
            snapshot: monitor.snapshot,
            history: monitor.history,
            sparklineCPU: monitor.cpuSparkline,
            theme: theme,
            appearance: button.effectiveAppearance
        )
        button.image = image
        let targetLength = image.size.width + 2
        if abs(statusItem.length - targetLength) > 0.5 {
            statusItem.length = targetLength
        }
    }

    // MARK: - Interactions

    @objc private func handleStatusBarClick(_ sender: AnyObject?) {
        guard let event = NSApp.currentEvent else {
            toggleDashboard()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusContextMenu()
        } else {
            toggleDashboard()
        }
    }

    private func showStatusContextMenu() {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: isPoppedOut ? "Focus Floating Dashboard" : "Open Dashboard", action: #selector(openDashboardMenuAction), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let popItem = NSMenuItem(
            title: isPoppedOut ? "Dock Back to Menu Bar" : "Pop Out Floating Window",
            action: #selector(togglePopOutMenuAction),
            keyEquivalent: ""
        )
        popItem.target = self
        menu.addItem(popItem)

        let pauseItem = NSMenuItem(
            title: monitor.isPaused ? "Resume Telemetry" : "Pause Telemetry",
            action: #selector(togglePauseMenuAction),
            keyEquivalent: ""
        )
        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let igItem = NSMenuItem(title: "\(CreatorInfo.handle) on Instagram", action: #selector(openCreatorInstagram), keyEquivalent: "")
        igItem.target = self
        menu.addItem(igItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit SYSPULSE", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openDashboardMenuAction() {
        if isPoppedOut {
            showFloatingWindow()
        } else {
            showPopover()
        }
    }

    @objc private func togglePopOutMenuAction() {
        togglePopOutMode()
    }

    @objc private func togglePauseMenuAction() {
        monitor.togglePause()
    }

    @objc private func openCreatorInstagram() {
        NSWorkspace.shared.open(CreatorInfo.instagramURL)
    }

    private func toggleDashboard() {
        if isPoppedOut, let win = floatingWindow {
            if win.isVisible {
                win.orderOut(nil)
                updateDashboardVisibility()
            } else {
                showFloatingWindow()
            }
            return
        }

        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        monitor.isDashboardVisible = true
        if popover.contentViewController == nil {
            let controller = popoverController ?? makeDashboardController(isFloating: false)
            popoverController = controller
            popover.contentViewController = controller
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func togglePopOutMode() {
        if isPoppedOut {
            isPoppedOut = false
            floatingWindow?.orderOut(nil)
            floatingWindow = nil
            floatingHostingController = nil
            showPopover()
        } else {
            isPoppedOut = true
            if popover.isShown {
                popover.performClose(nil)
            }
            showFloatingWindow()
        }
        updateDashboardVisibility()
    }

    private func showFloatingWindow() {
        if let existing = floatingWindow {
            attachFloatingContent(to: existing)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            monitor.isDashboardVisible = true
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 710, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "SYSPULSE"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.titlebarSeparatorStyle = .none
        win.appearance = NSAppearance(named: .darkAqua)
        win.isMovableByWindowBackground = false
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.isReleasedWhenClosed = false
        win.delegate = self
        attachFloatingContent(to: win)
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        floatingWindow = win
        monitor.isDashboardVisible = true
    }

    private func attachFloatingContent(to window: NSWindow) {
        let effectView = NSVisualEffectView()
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active

        let controller = makeDashboardController(isFloating: true)
        floatingHostingController = controller
        let hostView = controller.view
        hostView.translatesAutoresizingMaskIntoConstraints = false
        hostView.wantsLayer = true
        hostView.layer?.backgroundColor = NSColor.clear.cgColor

        effectView.addSubview(hostView)
        NSLayoutConstraint.activate([
            hostView.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            hostView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor)
        ])

        window.contentView = effectView
    }

    @objc func openSettings() {
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 580),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "SYSPULSE Settings"
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: SettingsView(monitor: monitor, theme: theme))
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = win
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Delegates

    func popoverDidShow(_ notification: Notification) {
        updateDashboardVisibility()
    }

    func popoverDidClose(_ notification: Notification) {
        updateDashboardVisibility()
    }

    func windowWillClose(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === floatingWindow {
            isPoppedOut = false
            floatingWindow = nil
            floatingHostingController = nil
            updateDashboardVisibility()
        }
    }

    private func updateDashboardVisibility() {
        let floatingVisible = floatingWindow?.isVisible ?? false
        monitor.isDashboardVisible = popover.isShown || floatingVisible
    }
}
