// MARK: - WindowKit.swift
// Copyright © 2026 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
/// The windows and panels an app presents: its main window and its settings window, sheets,
/// alerts, open and save panels, and the About panel.
///
/// STANDARDIZED WINDOWS AND PANELS — one file, in every project. Per-app constants are
/// configuration values or defaulted parameters; an app hooks in from its own code and never
/// edits this file.
///
/// CONTENTS
/// ────────
///   1. SettingsWindow     — `SettingsWindowController`, described by a
///                           `SettingsWindowConfiguration`; the focus sink and the temporary
///                           main menu it uses. The rows inside it are ControlKit's.
///   2. MainWindowLifetime — ends the app when its main window closes.
///   3. OpenPanel          — `OpenPanelPresenter`, an async NSOpenPanel-as-a-sheet helper.
///   4. AboutPanel         — `AboutPanel.show()`: the standard About panel, with the bundled
///                           `Credits.html` read natively instead of through WebKit.
///   5. HostWindow         — `WindowReader` and `.onHostWindow`: the window a SwiftUI view is in.
///   6. SidebarWindow      — `SidebarSplitView`, `SidebarList` and `.fixedSizeWindow()`: the window
///                           of an app with a sidebar of pages.
///   7. DockPresence       — an app that leaves the Dock with its window and lives on in the menu bar.
///   8. SheetChrome        — `SheetChrome` and its parts: what every sheet looks like.
///   9. Alerts             — `NSAlert.present()` and `AlertQueue`: alerts as sheets, one at a time.
///  10. SavePanel          — `SavePanelPresenter`, the open panel's counterpart.
///  11. FilePanels         — `FilePanels.shared`: both, one at a time, and whether one is open.
///
/// Each section opens with its own documentation. To jump to one, search for "━ 3." (its number).
///
/// Needs DebugLogKit (`Loggable`), for sections 1, 2 and 7.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - ━━━━━━━━━━ 1. SettingsWindow ━━━━━━━━━━
///
/// A hand-built NSWindow hosting an NSTabViewController with `tabStyle = .toolbar`, a
/// locked content size, a title set once, and teardown on close — described by a
/// `SettingsWindowConfiguration` rather than rebuilt per app.
///
/// WHY NOT A SwiftUI `Settings` SCENE
/// ──────────────────────────────────
/// It reassigns the window title from the selected tab's `tabItem` label on every tab
/// change, with no public API to opt out. It also introduces an independent scene scope,
/// which duplicates menu commands (a second "Settings…" entry, an extra View/Help menu)
/// and does not inherit the app's environment.
///
/// WIRING IT UP
/// ────────────
///   private let settings = SettingsWindowController(
///       .init(title: "MyApp Settings",
///             contentSize: NSSize(width: 500, height: 398),
///             tabs: [
///                 .swiftUI(id: "general",  title: "General",  symbol: "gearshape") {
///                     GeneralTabView()
///                 },
///                 .swiftUI(id: "advanced", title: "Advanced", symbol: "gearshape.2") {
///                     AdvancedTabView()
///                 },
///             ]))
///
///   settings.open()                 // default tab
///   settings.open(tab: "about")     // a specific tab
///
/// A single-tab window needs no change of shape — pass one tab and set `tabBar: .hidden`;
/// the content is hosted directly, spending no toolbar band on an icon that is already
/// selected. An AppKit project passes `.viewController` tabs instead of `.swiftUI` ones;
/// everything else is identical.
///
/// SIZING TO CONTENT
/// ─────────────────
/// `contentSize:` states the content area outright. The alternative is to fix only the
/// width and let the height come from the tabs themselves:
///
///   .init(title: "MyApp Settings",
///         sizing: .fitToContent(width: 500),
///         tabs: [...])
///
/// Each tab's view is measured once, when the window is built, and the window takes the
/// height of the tallest — so a caption that gains a line moves the bottom edge instead of
/// leaving a hand-tuned constant one line short, and the tabs still share one size (the
/// window never resizes between them). It asks that a tab's content be top-aligned and
/// free to grow: `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`
/// with its own `edgePadding`, which is how every tab is built.
/// A tab that pins its own height (`.frame(height:)`) simply measures as that height.

// MARK: - Tab Specification

/// One tab: a stable id, its toolbar label and symbol, and how to build its content.
@MainActor
public struct SettingsTabSpec {
    /// Stable identity used by `open(tab:)` and `selectTab(_:)`. A String rather than an
    /// index, so reordering tabs cannot silently repoint a call site.
    public let id: String
    /// The toolbar label.
    public let title: String
    /// An SF Symbol name for the toolbar item. `nil` gives a label-only item.
    public let symbolName: String?
    /// Builds the tab's view controller. Called once, when the window is built. The flag
    /// is the window's `usesFocusSink` setting, so a SwiftUI tab can insert the sink only
    /// when the window wants it.
    public let makeViewController: (_ usesFocusSink: Bool) -> NSViewController

    public init(id: String, title: String, symbolName: String?,
                makeViewController: @escaping (_ usesFocusSink: Bool) -> NSViewController) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.makeViewController = makeViewController
    }

    /// A tab hosting a SwiftUI view, wrapped in `SettingsFocusSinkWrapper` when the
    /// window's `usesFocusSink` is on.
    public static func swiftUI<Content: View>(id: String, title: String,
                                              symbol: String? = nil,
                                              @ViewBuilder content: @escaping () -> Content)
    -> SettingsTabSpec {
        SettingsTabSpec(id: id, title: title, symbolName: symbol) { usesFocusSink in
            NSHostingController(
                rootView: SettingsFocusSinkWrapper(isActive: usesFocusSink, content: content))
        }
    }

    /// A tab hosting an AppKit view controller the project builds itself.
    public static func viewController(id: String, title: String, symbol: String? = nil,
                                      make: @escaping () -> NSViewController)
    -> SettingsTabSpec {
        SettingsTabSpec(id: id, title: title, symbolName: symbol) { _ in make() }
    }
}

// MARK: - Window Configuration

/// Everything a project can vary about the window, in one value.
@MainActor
public struct SettingsWindowConfiguration {

    /// Whether a toolbar tab bar is shown.
    public enum TabBar {
        /// `NSTabViewController` with `tabStyle = .toolbar` — the standard look.
        case toolbar
        /// No tab bar: the single tab's content is hosted directly in the window. Use
        /// this for a one-tab window rather than spending a band of window height on an
        /// icon that is already selected.
        case hidden
    }

    /// Where the window sits when first built.
    public enum Placement {
        /// `NSWindow.center()` — AppKit's own placement.
        case centered
        /// Horizontally centered, vertically raised above center — a settings window
        /// sitting dead-center reads as low, because the eye expects a dialog slightly
        /// above the midline.
        case raised
        /// Leave the window where AppKit puts it, or position it yourself in
        /// `onWindowDidBuild`.
        case none
    }

    /// The window title. Set once, at build time, and never reassigned — see the header.
    public var title: String

    /// How the content area — BELOW the titlebar — gets its size. Whichever way, the
    /// result is fixed: `contentMinSize` and `contentMaxSize` are both pinned to it.
    public enum ContentSizing {
        /// The stated size, as is.
        case fixed(NSSize)
        /// The stated width; the height of the tallest tab's content at that width,
        /// measured when the window is built, and never less than `minimumHeight`. See
        /// "SIZING TO CONTENT" in the header.
        case fitToContent(width: CGFloat, minimumHeight: CGFloat = 0)
    }

    public var sizing: ContentSizing

    /// Standard inset for tab content, exposed so tab views can use the same value
    /// without redefining it.
    public var edgePadding: CGFloat

    /// The tabs, in toolbar order.
    public var tabs: [SettingsTabSpec]

    /// Which tab `open()` selects when no tab is named. Defaults to the first.
    public var defaultTabID: String?

    public var tabBar: TabBar

    public var styleMask: NSWindow.StyleMask

    public var placement: Placement

    /// Insert an invisible focus trap ahead of each tab's controls, so AppKit's automatic
    /// first-responder assignment does not draw a focus ring nobody asked for on open.
    /// See `SettingsFocusSink` — focus is real, one Tab press behind the first control, so
    /// keyboard users still get a ring on the first Tab.
    public var usesFocusSink: Bool

    /// Install a minimal main menu (App/File/Edit/Window) while the window is open, and
    /// restore the original on close. Menu-bar-only (`LSUIElement`) apps need this: they
    /// have no menu bar of their own, and without it Cut/Copy/Paste and ⌘W do not work in
    /// the Settings window. Regular windowed apps should leave this off.
    public var installsTemporaryMainMenu: Bool

    /// Selector on `NSApp.delegate` that the temporary menu's "About <app>" item targets.
    /// Nil opens `AboutPanel`.
    public var aboutMenuAction: Selector?

    /// Called after the window is built and before it is shown. The escape hatch for
    /// anything this configuration does not cover.
    public var onWindowDidBuild: ((NSWindow) -> Void)?

    /// Called when the selected tab changes, with the new tab's id — for per-tab setup
    /// such as starting a log-file monitor or re-querying the login-item state.
    public var onTabSelected: ((String) -> Void)?

    /// Called when the window becomes key. Used to re-check state that can change while
    /// the app is in the background (a login item toggled in System Settings).
    public var onWindowDidBecomeKey: (() -> Void)?

    /// Called when the window stops being key. The counterpart to `onWindowDidBecomeKey`,
    /// for work that should not continue while the window is not in front — stopping a
    /// file-system monitor rather than leaving it armed against a window nobody is
    /// looking at.
    public var onWindowDidResignKey: (() -> Void)?

    /// Called as the window closes, before the controller tears down its own state.
    public var onWindowWillClose: (() -> Void)?

    public static let defaultEdgePadding: CGFloat = 18

    public init(title: String,
                sizing: ContentSizing,
                tabs: [SettingsTabSpec],
                defaultTabID: String? = nil,
                edgePadding: CGFloat = SettingsWindowConfiguration.defaultEdgePadding,
                tabBar: TabBar = .toolbar,
                styleMask: NSWindow.StyleMask = [.titled, .closable],
                placement: Placement = .raised,
                usesFocusSink: Bool = true,
                installsTemporaryMainMenu: Bool = false,
                aboutMenuAction: Selector? = nil,
                onWindowDidBuild: ((NSWindow) -> Void)? = nil,
                onTabSelected: ((String) -> Void)? = nil,
                onWindowDidBecomeKey: (() -> Void)? = nil,
                onWindowDidResignKey: (() -> Void)? = nil,
                onWindowWillClose: (() -> Void)? = nil) {
        self.title = title
        self.sizing = sizing
        self.tabs = tabs
        self.defaultTabID = defaultTabID
        self.edgePadding = edgePadding
        self.tabBar = tabBar
        self.styleMask = styleMask
        self.placement = placement
        self.usesFocusSink = usesFocusSink
        self.installsTemporaryMainMenu = installsTemporaryMainMenu
        self.aboutMenuAction = aboutMenuAction
        self.onWindowDidBuild = onWindowDidBuild
        self.onTabSelected = onTabSelected
        self.onWindowDidBecomeKey = onWindowDidBecomeKey
        self.onWindowDidResignKey = onWindowDidResignKey
        self.onWindowWillClose = onWindowWillClose
    }

    /// The original shape: a stated content size. Equivalent to `sizing: .fixed(_:)`.
    public init(title: String,
                contentSize: NSSize,
                tabs: [SettingsTabSpec],
                defaultTabID: String? = nil,
                edgePadding: CGFloat = SettingsWindowConfiguration.defaultEdgePadding,
                tabBar: TabBar = .toolbar,
                styleMask: NSWindow.StyleMask = [.titled, .closable],
                placement: Placement = .raised,
                usesFocusSink: Bool = true,
                installsTemporaryMainMenu: Bool = false,
                aboutMenuAction: Selector? = nil,
                onWindowDidBuild: ((NSWindow) -> Void)? = nil,
                onTabSelected: ((String) -> Void)? = nil,
                onWindowDidBecomeKey: (() -> Void)? = nil,
                onWindowDidResignKey: (() -> Void)? = nil,
                onWindowWillClose: (() -> Void)? = nil) {
        self.init(title: title,
                  sizing: .fixed(contentSize),
                  tabs: tabs,
                  defaultTabID: defaultTabID,
                  edgePadding: edgePadding,
                  tabBar: tabBar,
                  styleMask: styleMask,
                  placement: placement,
                  usesFocusSink: usesFocusSink,
                  installsTemporaryMainMenu: installsTemporaryMainMenu,
                  aboutMenuAction: aboutMenuAction,
                  onWindowDidBuild: onWindowDidBuild,
                  onTabSelected: onTabSelected,
                  onWindowDidBecomeKey: onWindowDidBecomeKey,
                  onWindowDidResignKey: onWindowDidResignKey,
                  onWindowWillClose: onWindowWillClose)
    }
}

// MARK: - Tab View Controller

/// An `NSTabViewController` that re-seats keyboard focus on the focus sink whenever the
/// selected tab changes, and reports selection changes upward.
///
/// The delegate method is OVERRIDDEN rather than a second delegate installed:
/// `NSTabViewController` is its own tabView's delegate and traps if that is reassigned.
/// The async hop is required — at `didSelect` the newly selected tab's view is not yet in
/// the window, so `makeFirstResponder` would be sent to nil.
@MainActor
private final class SettingsTabViewController: NSTabViewController {
    var usesFocusSink = true
    var onSelect: ((Int) -> Void)?

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onSelect?(selectedTabViewItemIndex)

        guard usesFocusSink, let contentView = tabViewItem?.view else { return }
        Task { @MainActor [weak self] in
            guard self != nil,
                  let button = Self.findSinkButton(in: contentView),
                  let window = unsafe button.window else { return }
            window.makeFirstResponder(button)
        }
    }

    private static func findSinkButton(in view: NSView) -> SettingsFocusSink.SinkButton? {
        if let button = view as? SettingsFocusSink.SinkButton { return button }
        for subview in view.subviews {
            if let found = findSinkButton(in: subview) { return found }
        }
        return nil
    }
}

// MARK: - Settings Window Controller

/// Owns the one Settings window: builds it on first open, reuses it while it is up, and
/// discards it in `windowWillClose`. Nothing from a previous opening survives, which is
/// deliberate — transient per-tab state resets rather than persisting invisibly.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate, Loggable {
    public nonisolated static let logTag = "[SettingsWindow]"

    private let configuration: SettingsWindowConfiguration

    private var window: NSWindow?
    private var tabViewController: SettingsTabViewController?
    private var tabIDs: [String] = []

    /// The content size the current window was built with — `configuration.sizing`
    /// resolved against the tabs' measured content. Meaningful only while `window` is.
    private var contentSize: NSSize = .zero

    /// The last tab id handed to `onTabSelected`, so the explicit report after building
    /// cannot double-fire with AppKit's own `didSelect` callback.
    private var lastReportedTabID: String?

    /// Saved main menu, restored on close when `installsTemporaryMainMenu` is on.
    private var savedMainMenu: NSMenu?
    private var temporaryMainMenuInstalled = false

    public init(_ configuration: SettingsWindowConfiguration) {
        self.configuration = configuration
        super.init()
    }

    // MARK: Public API

    /// The window, if one is currently up and visible — for a caller that must know
    /// whether Settings is open before, say, changing activation policy.
    public var visibleWindow: NSWindow? {
        guard let window, window.isVisible else { return nil }
        return window
    }

    /// The id of the currently selected tab, or nil when the window is not built.
    public var selectedTabID: String? {
        guard let index = tabViewController?.selectedTabViewItemIndex,
              tabIDs.indices.contains(index) else { return nil }
        return tabIDs[index]
    }

    /// Opens the window, raising an already-open one rather than building a second, and
    /// selecting `tab` if one is named.
    public func open(tab id: String? = nil) {
        let target = id ?? configuration.defaultTabID ?? configuration.tabs.first?.id

        if let existing = window, existing.isVisible {
            if let target { selectTab(target) }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            log("Settings window already open; switched to tab '\(target ?? "—")'.")
            return
        }

        buildWindow()
        if let target { selectTab(target) }

        guard let window else { return }
        if let target { reportTabSelected(target) }
        installTemporaryMainMenuIfNeeded()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        log("Settings window opened on tab '\(target ?? "—")'.")
    }

    /// Selects a tab by id. A no-op when the window is not built or the id is unknown —
    /// what a stale menu item should do rather than crash.
    public func selectTab(_ id: String) {
        guard let tabViewController, let index = tabIDs.firstIndex(of: id) else { return }
        tabViewController.selectedTabViewItemIndex = index
    }

    /// Delivers `onTabSelected` at most once per actual change.
    ///
    /// AppKit does not reliably call `tabView(_:didSelect:)` for a tab view's initial
    /// selection, and assigning `selectedTabViewItemIndex` the index it already holds
    /// produces no callback at all — so without the explicit report after building, per-tab
    /// setup would not run until the user left the opening tab and came back.
    private func reportTabSelected(_ id: String) {
        guard lastReportedTabID != id else { return }
        lastReportedTabID = id
        configuration.onTabSelected?(id)
    }

    /// Closes the window if it is open. Teardown runs through `windowWillClose`.
    public func close() {
        window?.performClose(nil)
    }

    // MARK: Building

    private func buildWindow() {
        guard window == nil else { return }
        guard !configuration.tabs.isEmpty else {
            log("ERROR: Settings window has no tabs; refusing to build.")
            return
        }

        /// The tabs' controllers are built BEFORE the window, because under `.fitToContent`
        /// the window's size is theirs to decide.
        tabIDs = configuration.tabs.map(\.id)
        let controllers = configuration.tabs.map {
            $0.makeViewController(configuration.usesFocusSink)
        }
        let contentSize = resolveContentSize(measuring: controllers)
        self.contentSize = contentSize

        /// `NSWindow(contentRect:)` takes a CONTENT rect and derives the frame itself.
        /// Passing `NSWindow.frameRect(forContentRect:styleMask:)` here would add the
        /// titlebar height a second time.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: contentSize),
                              styleMask: configuration.styleMask,
                              backing: .buffered,
                              defer: false)
        window.title = configuration.title
        window.contentMinSize = contentSize
        window.contentMaxSize = contentSize
        /// AppKit's default of `true` performs an extra release on close, over-releasing a
        /// window this controller holds strongly.
        window.isReleasedWhenClosed = false
        window.delegate = self

        switch configuration.tabBar {
        case .toolbar:
            window.contentViewController = buildTabViewController(hosting: controllers)
        case .hidden:
            window.contentViewController = buildSingleTabController(hosting: controllers)
        }

        window.setContentSize(contentSize)
        place(window)
        self.window = window

        configuration.onWindowDidBuild?(window)
    }

    /// `configuration.sizing` as a concrete size. `.fixed` is returned as is; the
    /// measuring `.fitToContent` does happens here, once, against the built controllers.
    private func resolveContentSize(measuring controllers: [NSViewController]) -> NSSize {
        switch configuration.sizing {
        case .fixed(let size):
            return size
        case .fitToContent(let width, let minimumHeight):
            let tallest = controllers
                .map { Self.fittingHeight(of: $0, width: width) }
                .max() ?? 0
            return NSSize(width: width, height: max(tallest, minimumHeight))
        }
    }

    /// The height `controller`'s view wants at `width`, captions wrapped at that width.
    ///
    /// A hosting controller is asked through SwiftUI's own layout (`sizeThatFits`), which
    /// needs no window: proposing a token height to a top-aligned, free-to-grow tab yields
    /// the content's ideal height. An AppKit controller is asked through Auto Layout, its
    /// width pinned for the duration of the question. Rounded up: a fractional content
    /// height would put the window on a half-point boundary and blur every hairline in it.
    private static func fittingHeight(of controller: NSViewController, width: CGFloat) -> CGFloat {
        if let hosting = controller as? (any SettingsHostingControllerSizing) {
            return ceil(hosting.fittingHeight(forWidth: width))
        }
        let view = controller.view
        let widthConstraint = view.widthAnchor.constraint(equalToConstant: width)
        widthConstraint.isActive = true
        defer { widthConstraint.isActive = false }
        return ceil(view.fittingSize.height)
    }

    private func buildTabViewController(hosting controllers: [NSViewController])
    -> NSTabViewController {
        let tabViewController = SettingsTabViewController()
        tabViewController.tabStyle = .toolbar
        tabViewController.usesFocusSink = configuration.usesFocusSink
        tabViewController.onSelect = { [weak self] index in
            guard let self, self.tabIDs.indices.contains(index) else { return }
            self.reportTabSelected(self.tabIDs[index])
        }

        for (spec, controller) in zip(configuration.tabs, controllers) {
            pinToContentSize(controller.view)

            let item = NSTabViewItem(viewController: controller)
            item.label = spec.title
            if let symbolName = spec.symbolName {
                item.image = NSImage(systemSymbolName: symbolName,
                                     accessibilityDescription: spec.title)
            }
            tabViewController.addTabViewItem(item)
        }

        tabViewController.view.layoutSubtreeIfNeeded()
        self.tabViewController = tabViewController
        return tabViewController
    }

    private func buildSingleTabController(hosting controllers: [NSViewController])
    -> NSViewController {
        guard let controller = controllers.first else { return NSViewController() }

        /// With no tab view controller to measure it, the hosted view must NOT size the
        /// window: `NSHostingView` answers a size change by resizing the window, which
        /// resizes it again, until AppKit throws `NSGenericException`. `sizingOptions = []`
        /// switches that propagation off and the window's fixed min/max size decides.
        if let hosting = controller as? (any SettingsHostingControllerSizing) {
            hosting.disableAutomaticSizing()
        }
        /// `NSHostingView` opts out of the autoresizing mask, so with sizing off it
        /// collapses to zero. Handing the mask back makes the view one the window TELLS its
        /// size, which cannot answer back — hence no constraint loop.
        controller.view.translatesAutoresizingMaskIntoConstraints = true
        controller.view.frame = NSRect(origin: .zero, size: contentSize)
        controller.view.autoresizingMask = [.width, .height]
        return controller
    }

    /// Pins a tab's view to the content size, so `NSTabViewController` measures every tab
    /// the same and the window does not resize between them.
    private func pinToContentSize(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: contentSize.width),
            view.heightAnchor.constraint(equalToConstant: contentSize.height),
        ])
    }

    private func place(_ window: NSWindow) {
        switch configuration.placement {
        case .centered:
            window.center()
        case .raised:
            guard let visibleFrame = NSScreen.main?.visibleFrame else {
                window.center()
                return
            }
            let frame = window.frame
            let origin = NSPoint(x: visibleFrame.midX - frame.width / 2.0,
                                 y: visibleFrame.midY - frame.height / 12.0)
            window.setFrameOrigin(origin)
        case .none:
            break
        }
    }

    // MARK: Temporary Main Menu

    private func installTemporaryMainMenuIfNeeded() {
        guard configuration.installsTemporaryMainMenu, !temporaryMainMenuInstalled else {
            return
        }
        savedMainMenu = NSApp.mainMenu
        NSApp.mainMenu = SettingsMainMenu.make(aboutAction: configuration.aboutMenuAction)
        temporaryMainMenuInstalled = true
    }

    private func restoreMainMenuIfNeeded() {
        guard temporaryMainMenuInstalled else { return }
        NSApp.mainMenu = savedMainMenu
        savedMainMenu = nil
        temporaryMainMenuInstalled = false
    }

    // MARK: NSWindowDelegate

    public func windowDidBecomeKey(_ notification: Notification) {
        configuration.onWindowDidBecomeKey?()
    }

    public func windowDidResignKey(_ notification: Notification) {
        configuration.onWindowDidResignKey?()
    }

    public func windowWillClose(_ notification: Notification) {
        configuration.onWindowWillClose?()

        /// Dropped before the view tree goes away, so AppKit is not left holding a
        /// responder inside a controller about to be deallocated.
        window?.makeFirstResponder(nil)
        restoreMainMenuIfNeeded()

        window?.contentViewController = nil
        tabViewController = nil
        tabIDs = []
        lastReportedTabID = nil
        window = nil
        log("Settings window closed.")
    }
}

// MARK: - Hosting Controller Sizing

/// Lets the controller talk to a hosting controller about size without knowing its
/// generic parameter: switching off automatic size propagation
/// (`buildSingleTabController`) and measuring its content (`.fitToContent`).
@MainActor
public protocol SettingsHostingControllerSizing: AnyObject {
    func disableAutomaticSizing()
    /// The height the hosted view wants at `width`.
    func fittingHeight(forWidth width: CGFloat) -> CGFloat
}

extension NSHostingController: SettingsHostingControllerSizing {
    public func disableAutomaticSizing() { sizingOptions = [] }

    /// Height 1, not 0: a zero proposal is the one some SwiftUI containers treat as
    /// "collapse", while any positive token is simply too small and answered with the
    /// content's ideal height.
    public func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        sizeThatFits(in: NSSize(width: width, height: 1)).height
    }
}



/// ─────────────────────────────────────────────────────────────────────────────────────
/// REUSABLE SETTINGS CONTENT
///
/// Each of these is independent of `SettingsWindowController` and of the others, and can be
/// dropped into a window a project builds itself.
/// ─────────────────────────────────────────────────────────────────────────────────────

// MARK: - Focus Sink

/// An invisible, zero-size focus trap that sits ahead of every real control in a Settings
/// tab.
///
/// AppKit assigns keyboard focus to the first focusable control when a window opens,
/// drawing a focus ring nobody asked for. The sink is first instead and absorbs that
/// assignment, drawing nothing — no focus ring, no size.
///
/// A SINK, not a suppression: focus is real, one Tab press behind the first control, so
/// keyboard users get the ring on their first Tab and mouse users never see one.
///
/// Return and Space are swallowed so the sink cannot be "pressed"; every other key, Tab
/// included, drives the key-view loop normally.
@MainActor
public struct SettingsFocusSink: NSViewRepresentable {

    public init() {}

    public func makeNSView(context: Context) -> SinkButton {
        let button = SinkButton()
        button.setButtonType(.momentaryPushIn)
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.title = ""
        button.focusRingType = .none
        button.translatesAutoresizingMaskIntoConstraints = false
        /// Zero-size at required priority, so the button contributes no intrinsic size to
        /// the hosting view that wraps it.
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 0),
            button.heightAnchor.constraint(equalToConstant: 0),
        ])
        /// The async hop is needed: at `makeNSView` return the hosting view is not yet in a
        /// window, so `window?.makeFirstResponder` would be sent to nil.
        ///
        /// The visibility check matters in a tabbed window: every tab's view is built up
        /// front to be measured, so every tab's sink runs this and the last one would claim
        /// focus — possibly inside a tab the user cannot see. A sink that declines here gets
        /// its turn when `SettingsTabViewController` re-seats focus on its tab.
        Task { @MainActor [weak button] in
            guard let button, let window = unsafe button.window,
                  !button.isHiddenOrHasHiddenAncestor else { return }
            window.makeFirstResponder(button)
        }
        return button
    }

    public func updateNSView(_ nsView: SinkButton, context: Context) {}

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: SinkButton,
                             context: Context) -> CGSize? {
        .zero
    }

    public final class SinkButton: NSButton {
        public override var acceptsFirstResponder: Bool { true }

        public override func keyDown(with event: NSEvent) {
            /// 36 = Return, 49 = Space. Discarded outright: no action, no beep.
            if event.keyCode == 36 || event.keyCode == 49 { return }
            super.keyDown(with: event)
        }

        /// The sink is invisible and zero-sized, so it cannot be clicked — but nothing
        /// should happen if it somehow is.
        public override func performClick(_ sender: Any?) {}
    }
}

/// Places `SettingsFocusSink` ahead of the wrapped content, collapsed to nothing.
/// `isActive: false` passes the content straight through.
@MainActor
public struct SettingsFocusSinkWrapper<Content: View>: View {
    private let isActive: Bool
    private let content: () -> Content

    public init(isActive: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.isActive = isActive
        self.content = content
    }

    public var body: some View {
        if isActive {
            VStack(spacing: 0) {
                /// Zero height at the SwiftUI level as well as at the Auto Layout level;
                /// the wrapped content's own layout is untouched.
                SettingsFocusSink()
                    .frame(height: 0)
                    .clipped()
                    .accessibilityHidden(true)

                content()
            }
        } else {
            content()
        }
    }
}

// MARK: - Temporary Main Menu

/// Builds the minimal main menu a menu-bar-only (`LSUIElement`) app installs while its
/// Settings window is open.
///
/// Such an app has no menu bar of its own, so without this the Settings window gets no
/// Cut/Copy/Paste, no ⌘W and no ⌘Q. `SettingsWindowController` installs this when
/// `installsTemporaryMainMenu` is on and restores the original menu on close.
@MainActor
public enum SettingsMainMenu {

    /// `aboutAction` targets `NSApp.delegate`, for an app that routes About somewhere of
    /// its own; nil opens `AboutPanel`.
    public static func make(aboutAction: Selector? = nil) -> NSMenu {
        let mainMenu = NSMenu()
        let appName = ProcessInfo.processInfo.processName

        /// ----- Application menu (first) -----
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appSubmenu = NSMenu()

        if let aboutAction {
            let aboutItem = NSMenuItem(title: "About \(appName)",
                                       action: aboutAction, keyEquivalent: "?")
            aboutItem.target = NSApp.delegate
            appSubmenu.addItem(aboutItem)
        } else {
            let aboutItem = NSMenuItem(title: "About \(appName)",
                                       action: #selector(AboutAction.show(_:)), keyEquivalent: "")
            aboutItem.target = AboutAction.shared
            appSubmenu.addItem(aboutItem)
        }

        appSubmenu.addItem(.separator())
        appSubmenu.addItem(withTitle: "Hide \(appName)",
                           action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appSubmenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appSubmenu.addItem(withTitle: "Show All",
                           action: #selector(NSApplication.unhideAllApplications(_:)),
                           keyEquivalent: "")

        appSubmenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit \(appName)",
                                  action: #selector(NSApplication.terminate(_:)),
                                  keyEquivalent: "q")
        quitItem.target = NSApp
        appSubmenu.addItem(quitItem)
        appMenuItem.submenu = appSubmenu

        /// ----- File -----
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        let closeItem = NSMenuItem(title: "Close",
                                   action: #selector(NSWindow.performClose(_:)),
                                   keyEquivalent: "w")
        closeItem.target = nil /// Let the responder chain handle close.
        fileMenu.addItem(closeItem)
        fileMenuItem.submenu = fileMenu

        /// ----- Edit -----
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        editMenuItem.submenu = CleanEditMenu(title: "Edit")

        /// ----- Window -----
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Minimize",
                                      action: #selector(NSWindow.performMiniaturize(_:)),
                                      keyEquivalent: "m"))
        windowMenuItem.submenu = windowMenu

        return mainMenu
    }

    /// Populates an Edit-style menu with only the intended actions, wired to the responder
    /// chain.
    ///
    /// `nonisolated` so `CleanEditMenu`'s nonisolated inits can call it without sending
    /// `self` across an isolation boundary. Safe because it touches only the menu passed
    /// in; the `dispatchPrecondition` asserts the main-thread invariant AppKit already
    /// guarantees for menu inits and `menuNeedsUpdate`.
    public nonisolated static func populateEditMenu(_ menu: NSMenu) {
        dispatchPrecondition(condition: .onQueue(.main))
        menu.removeAllItems()
        menu.addItem(NSMenuItem(title: "Undo",
                                action: #selector(WindowKitUndoActions.undo(_:)), keyEquivalent: "z"))
        menu.addItem(NSMenuItem(title: "Redo",
                                action: #selector(WindowKitUndoActions.redo(_:)), keyEquivalent: "Z"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Cut",
                                action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        menu.addItem(NSMenuItem(title: "Copy",
                                action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        menu.addItem(NSMenuItem(title: "Paste",
                                action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        menu.addItem(NSMenuItem(title: "Select All",
                                action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
    }
}

/// An `NSMenu` that repopulates itself on every update, so AppKit cannot persistently
/// inject items (Start Dictation, Emoji & Symbols) into the Edit menu.
///
/// The inits are unannotated because an override cannot be more isolated than what it
/// overrides and NSMenu's bridged inits are nonisolated — which is why `populateEditMenu`
/// is nonisolated too.
public final class CleanEditMenu: NSMenu, NSMenuDelegate {
    public override init(title: String) {
        super.init(title: title)
        self.delegate = self
        SettingsMainMenu.populateEditMenu(self)
    }

    public required init(coder: NSCoder) {
        super.init(coder: coder)
        self.delegate = self
        SettingsMainMenu.populateEditMenu(self)
    }

    @MainActor
    public func menuNeedsUpdate(_ menu: NSMenu) {
        SettingsMainMenu.populateEditMenu(menu)
    }
}

/// The target of an About item that opens `AboutPanel`. A menu item holds its target weakly.
@MainActor
private final class AboutAction: NSObject {
    static let shared = AboutAction()
    @objc func show(_ sender: Any?) { AboutPanel.show() }
}

// MARK: - Undo Actions

/// Declares the responder-chain actions `undo:` and `redo:` so the Edit menu can name them
/// with `#selector`, which the compiler checks, instead of building a `Selector` from a
/// string. AppKit implements them (on NSResponder subclasses and the window's undo
/// manager) without exposing them to Swift. Never instantiated; it only spells
/// the selectors.
private final class WindowKitUndoActions: NSObject {
    @objc func undo(_ sender: Any?) {}
    @objc func redo(_ sender: Any?) {}
}

// MARK: - ━━━━━━━━━━ 2. MainWindowLifetime ━━━━━━━━━━

/// Quits a single-main-window app when that window closes, even while the settings window
/// is still open.
///
/// `applicationShouldTerminateAfterLastWindowClosed` returning `true` is not enough once a
/// `SettingsWindowController` window exists: it is an AppKit window outside SwiftUI's scene
/// graph, so closing the main window with Settings open leaves the app running on the
/// settings window alone — and clicking the Dock icon does NOT bring a SwiftUI
/// `WindowGroup` window back in that state, stranding the user with no way to reopen it.
/// Tying the app's lifetime to the main window removes that state: closing it quits, and
/// the settings window goes with it.
///
/// Call once the main window exists — from a window-accessor view, or wherever the app
/// first gets hold of its `NSWindow`:
///
///     MainWindowLifetime.terminateWhenClosed(window)
///
/// Repeat calls for the same window are ignored, so it is safe from an `onChange` that
/// fires more than once. Not for apps that keep running without a window (menu-bar
/// applets) or that manage several document windows.
@MainActor
public enum MainWindowLifetime: Loggable {
    public nonisolated static let logTag = "[MainWindowLifetime]"

    private static var observers: [ObjectIdentifier: CloseObserver] = [:]

    /// Terminate the app when `window` closes.
    public static func terminateWhenClosed(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        /// The window itself, not only its address, which a new one can have after it.
        guard observers[id]?.window !== window else { return }
        observers[id] = CloseObserver(window: window)
        log("Watching \"\(window.title)\" — closing it quits the app.")
    }

    /// Undo `terminateWhenClosed(_:)` for `window` (for example before replacing it).
    public static func stopTerminatingWhenClosed(_ window: NSWindow) {
        observers[ObjectIdentifier(window)] = nil
    }

    /// Selector-based on purpose: the block-based observer API needs an `@Sendable`
    /// closure and a token that a nonisolated `deinit` cannot safely remove. AppKit posts
    /// `willCloseNotification` on the main thread.
    @MainActor
    private final class CloseObserver: NSObject {
        private(set) weak var window: NSWindow?

        init(window: NSWindow) {
            self.window = window
            super.init()
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowWillClose(_:)),
                name: NSWindow.willCloseNotification, object: window)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func windowWillClose(_ notification: Notification) {
            MainWindowLifetime.log("Main window closing — terminating.")
            NSApp.terminate(nil)
        }
    }
}

// MARK: - ━━━━━━━━━━ 3. OpenPanel ━━━━━━━━━━
///
///   let selection = await OpenPanelPresenter.present(
///       configuration: .init(canChooseDirectories: true, prompt: "Choose"),
///       attachedTo: window)                                // nil → key, then main window
///   guard case .urls(let urls) = selection else { return }
///
/// Project-wide panel defaults (initial folder, size, resizability, movability) live on
/// `OpenPanelPresenter.defaults`; set them once at launch if they differ from the
/// defaults (Desktop, 600 × 400, fixed, immovable):
///
///   OpenPanelPresenter.defaults.directory = .applications  // to browse for app bundles
///
/// Generic, reusable NSOpenPanel helper: presents the panel as a sheet on the asking window
/// and returns the person's choice through `async`, so a call site is one `await` instead
/// of a completion handler and a hand-configured panel. The `await` always returns: a panel asked for
/// while an alert is open comes after it, and one that can't be shown counts as canceled.
///
/// App-wide defaults live on `OpenPanelPresenter.defaults`, with per-call overrides for the
/// initial folder, the size, resizability and movability. `canCreateDirectories` and
/// `delegate` are left out of the panel unless given.

/// App-wide defaults for every panel `OpenPanelPresenter` shows. Set once, at launch,
/// through `OpenPanelPresenter.defaults`, only where they differ from these.
@MainActor
struct OpenPanelDefaults {
    /// Where a panel opens when its configuration names no `directoryURL`.
    enum Directory {
        /// `~/Desktop`. The default.
        case desktop
        /// `/Applications`, for browsing app bundles.
        case applications
        /// The home folder.
        case home
        /// A fixed folder.
        case url(URL)
        /// Leaves `directoryURL` unset, so AppKit opens wherever the last panel left off.
        case system

        var url: URL? {
            switch self {
            case .desktop:
                FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            case .applications:
                URL(fileURLWithPath: "/Applications", isDirectory: true)
            case .home:
                FileManager.default.homeDirectoryForCurrentUser
            case .url(let url):
                url
            case .system:
                nil
            }
        }
    }

    var directory: Directory = .desktop
    /// Applied with `setContentSize` before the sheet is shown.
    var contentSize = NSSize(width: 600, height: 400)
    /// `false` removes `.resizable` from the panel's style mask.
    var isResizable = false
    var isMovable = false
}

@MainActor
struct OpenPanelConfiguration {
    var canChooseFiles: Bool = true
    var canChooseDirectories: Bool = false
    var allowsMultipleSelection: Bool = false
    var allowedContentTypes: [UTType] = []
    /// Lets the person open packages such as app bundles and pick something inside them.
    var treatsFilePackagesAsDirectories: Bool = false

    var title: String?
    var message: String?
    var prompt: String?

    /// Optional initial directory. If `nil`, `OpenPanelPresenter.defaults.directory`
    /// decides (the Desktop, unless the project changed it).
    var directoryURL: URL?

    /// Per-panel overrides of `OpenPanelPresenter.defaults`. `nil` takes the default.
    var contentSize: NSSize?
    var isResizable: Bool?
    var isMovable: Bool?

    /// Whether the panel offers New Folder. `nil` keeps AppKit's default.
    var canCreateDirectories: Bool?
    /// Filters and validates what can be chosen, e.g. to allow only one kind of package. The
    /// panel holds its delegate weakly; the presenter keeps this one alive until it closes.
    var delegate: (any NSOpenSavePanelDelegate)?

    init(
        canChooseFiles: Bool = true,
        canChooseDirectories: Bool = false,
        allowsMultipleSelection: Bool = false,
        allowedContentTypes: [UTType] = [],
        treatsFilePackagesAsDirectories: Bool = false,
        title: String? = nil,
        message: String? = nil,
        prompt: String? = nil,
        directoryURL: URL? = nil,
        contentSize: NSSize? = nil,
        isResizable: Bool? = nil,
        isMovable: Bool? = nil,
        canCreateDirectories: Bool? = nil,
        delegate: (any NSOpenSavePanelDelegate)? = nil) {
        self.canChooseFiles = canChooseFiles
        self.canChooseDirectories = canChooseDirectories
        self.allowsMultipleSelection = allowsMultipleSelection
        self.allowedContentTypes = allowedContentTypes
        self.treatsFilePackagesAsDirectories = treatsFilePackagesAsDirectories
        self.title = title
        self.message = message
        self.prompt = prompt
        self.directoryURL = directoryURL
        self.contentSize = contentSize
        self.isResizable = isResizable
        self.isMovable = isMovable
        self.canCreateDirectories = canCreateDirectories
        self.delegate = delegate }

    /// For choosing one folder.
    static func folder(title: String? = nil, message: String? = nil, prompt: String? = nil, directoryURL: URL? = nil,
                       canCreateDirectories: Bool? = nil) -> OpenPanelConfiguration {
        OpenPanelConfiguration(canChooseFiles: false, canChooseDirectories: true, title: title, message: message, prompt: prompt,
                               directoryURL: directoryURL, canCreateDirectories: canCreateDirectories)
    }
}

@MainActor
enum OpenPanelSelection { case canceled; case urls([URL]) }

/// Centralized helper for presenting NSOpenPanel as a sheet with consistent sizing.
@MainActor
enum OpenPanelPresenter {
    /// Applied to every panel; each value can be overridden per panel on its configuration.
    static var defaults = OpenPanelDefaults()

    /// Presents an NSOpenPanel configured with the provided options.
    /// - Parameters:
    ///   - configuration: Configuration options for the panel.
    ///   - window: The window to attach the sheet to. If nil, uses `SheetHost.window`.
    /// - Returns: '.urls([URL])' if the user confirmed, '.canceled' otherwise.
    static func present(
        configuration: OpenPanelConfiguration,
        attachedTo window: NSWindow? = nil
    ) async -> OpenPanelSelection {
        let panel = NSOpenPanel()

        /// Core configuration.
        panel.canChooseFiles = configuration.canChooseFiles
        panel.canChooseDirectories = configuration.canChooseDirectories
        panel.allowsMultipleSelection = configuration.allowsMultipleSelection
        panel.treatsFilePackagesAsDirectories = configuration.treatsFilePackagesAsDirectories

        if !configuration.allowedContentTypes.isEmpty {
            panel.allowedContentTypes = configuration.allowedContentTypes }

        /// The configuration's folder, else the project default (~/Desktop unless changed).
        if let directoryURL = configuration.directoryURL ?? defaults.directory.url {
            panel.directoryURL = directoryURL }

        if let title = configuration.title { panel.title = title }
        if let message = configuration.message { panel.message = message }
        if let prompt = configuration.prompt { panel.prompt = prompt }
        if let canCreate = configuration.canCreateDirectories { panel.canCreateDirectories = canCreate }
        panel.delegate = configuration.delegate

        /// Fixed size and non-resizable, immovable behavior unless the project or this
        /// panel says otherwise.
        if !(configuration.isResizable ?? defaults.isResizable) {
            panel.styleMask.remove(.resizable) }
        panel.setContentSize(configuration.contentSize ?? defaults.contentSize)
        panel.isMovable = configuration.isMovable ?? defaults.isMovable

        /// `panel.delegate` is weak; this reference holds the delegate until the panel closes.
        let delegate = configuration.delegate
        defer { withExtendedLifetime(delegate) {} }

        return await panel.answer(on: window) == .OK ? .urls(panel.urls) : .canceled
    }
}

// MARK: - ━━━━━━━━━━ 4. AboutPanel ━━━━━━━━━━
///
/// From the About menu item's action:
///
///   AppInfoCommands(appName: "MyApp") { AboutPanel.show() }  // MenuKit's About item

/// The standard About panel, with its credits built from the bundled `Credits.html` without
/// WebKit.
///
/// Left to find `Credits.html` itself, AppKit reads it with its HTML import, which runs
/// WebKit synchronously on the main thread: when WebKit starts cold, the app hangs for
/// seconds before the panel appears. Built here instead, the panel opens at once.
///
/// The credits file is simple by design — paragraphs, line breaks, links, bold, and
/// character references, in the system font at the size its CSS sets — and is set in that style: the
/// `font-size` and `line-height` of its `body` rule (10 pt and 1.1 when absent), a gap of
/// one font size between paragraphs, whitespace collapsed as HTML collapses it, links
/// clickable, and the text color following light and dark. A blank line is kept above the
/// first paragraph and below the last, as AppKit's own reading gave the panel. Anything the
/// file holds beyond that (other tags, `<style>`, comments) is passed over, never shown.
///
/// With no `Credits.html` in the bundle, the panel is shown as AppKit would show it.
@MainActor
enum AboutPanel {

    /// Opens the panel, as `orderFrontStandardAboutPanel(_:)` would.
    static func show() {
        /// From the menu of an app that lives in the menu bar, it would open behind everything.
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: credits.map { [.credits: $0] } ?? [:])
    }

    /// Built once, on first use: the file does not change while the app runs.
    private static let credits: NSAttributedString? = {
        guard let url = Bundle.main.url(forResource: "Credits", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return credits(fromHTML: html)
    }()

    /// The credits for `html`. Exposed for checking a credits file outside the panel.
    static func credits(fromHTML html: String) -> NSAttributedString {
        let fontSize = cssNumber("font-size", in: html) ?? 10
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = cssNumber("line-height", in: html) ?? 1.1
        style.paragraphSpacing = fontSize
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ]

        var paragraphs: [NSMutableAttributedString] = []
        var current = NSMutableAttributedString()
        var link: URL?
        var boldDepth = 0
        var atLineStart = true

        func trimTrailingSpaces() {
            while current.string.hasSuffix(" ") {
                current.deleteCharacters(in: NSRange(location: current.length - 1, length: 1))
            }
        }
        func endParagraph() {
            trimTrailingSpaces()
            // An empty paragraph takes no room, as in a browser.
            if current.length > 0 { paragraphs.append(current) }
            current = NSMutableAttributedString()
            atLineStart = true
        }

        for token in tokens(inBodyOf: html) {
            switch token {
            case .open("p"), .close("p"):
                endParagraph()
            case .open("br"):
                trimTrailingSpaces()
                current.append(NSAttributedString(string: "\u{2028}", attributes: base))
                atLineStart = true
            case .link(let href):
                link = href.flatMap { URL(string: $0) }
            case .close("a"):
                link = nil
            case .open("b"), .open("strong"):
                boldDepth += 1
            case .close("b"), .close("strong"):
                boldDepth = max(boldDepth - 1, 0)
            case .text(let text):
                var collapsed = String()
                for character in text {
                    if character.isWhitespace && character != "\u{00A0}" {
                        if !atLineStart, collapsed.last != " ",
                           !(collapsed.isEmpty && current.string.hasSuffix(" ")) {
                            collapsed.append(" ")
                        }
                    } else {
                        collapsed.append(character)
                        atLineStart = false
                    }
                }
                guard !collapsed.isEmpty else { continue }
                var attributes = base
                if let link { attributes[.link] = link }
                if boldDepth > 0 { attributes[.font] = NSFont.boldSystemFont(ofSize: fontSize) }
                current.append(NSAttributedString(string: collapsed, attributes: attributes))
            default:
                break
            }
        }
        endParagraph()

        // The leading newline is the blank line above. Each paragraph ends in one, and the
        // empty line a text view shows after a final newline is the blank line beneath.
        let result = NSMutableAttributedString(string: "\n", attributes: base)
        for paragraph in paragraphs {
            result.append(paragraph)
            result.append(NSAttributedString(string: "\n", attributes: base))
        }
        return result
    }

    // MARK: Reading the HTML

    private enum Token: Equatable {
        case open(String)
        case close(String)
        /// `<a>`, with its `href`.
        case link(String?)
        case text(String)
    }

    /// The tags and text between `<body>` and `</body>` (or the whole file, without them).
    /// Comments, doctypes, and the contents of `<style>` and `<script>` are dropped.
    private static func tokens(inBodyOf html: String) -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(html)
        if let body = rest.range(of: "<body", options: .caseInsensitive),
           let open = rest[body.upperBound...].firstIndex(of: ">") {
            rest = rest[rest.index(after: open)...]
            if let end = rest.range(of: "</body", options: .caseInsensitive) { rest = rest[..<end.lowerBound] }
        }
        while !rest.isEmpty {
            guard let lessThan = rest.firstIndex(of: "<") else {
                tokens.append(.text(decodingReferences(String(rest))))
                break
            }
            if lessThan > rest.startIndex {
                tokens.append(.text(decodingReferences(String(rest[..<lessThan]))))
            }
            rest = rest[lessThan...]
            if rest.hasPrefix("<!--") {
                rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""
                continue
            }
            guard let greaterThan = rest.firstIndex(of: ">") else {
                tokens.append(.text(decodingReferences(String(rest))))
                break
            }
            let inside = rest[rest.index(after: rest.startIndex)..<greaterThan]
            rest = rest[rest.index(after: greaterThan)...]
            let isClose = inside.hasPrefix("/")
            let name = (isClose ? inside.dropFirst() : inside)
                .prefix { $0.isLetter || $0.isNumber }.lowercased()
            guard !name.isEmpty else { continue }   // "<!DOCTYPE", "<?…?>"
            if !isClose, name == "style" || name == "script" {
                rest = rest.range(of: "</\(name)", options: .caseInsensitive).map { rest[$0.lowerBound...] } ?? ""
                continue
            }
            if isClose {
                tokens.append(.close(name))
            } else if name == "a" {
                tokens.append(.link(attribute("href", in: inside).map(decodingReferences)))
            } else {
                tokens.append(.open(name))
            }
        }
        return tokens
    }

    /// The value of `name` in a tag's inside, quoted or not.
    private static func attribute(_ name: String, in tag: Substring) -> String? {
        guard let match = tag.range(of: #"\b"# + name + #"\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)"#,
                                    options: [.regularExpression, .caseInsensitive]) else { return nil }
        var value = tag[match].drop { $0 != "=" }.dropFirst().trimmingCharacters(in: .whitespaces)
        if let first = value.first, first == "\"" || first == "'" { value = String(value.dropFirst().dropLast()) }
        return value
    }

    /// The number in the CSS declaration `property: <number>` (a "px" or "pt" unit is
    /// read as points), if the file's style has one.
    private static func cssNumber(_ property: String, in html: String) -> CGFloat? {
        guard let match = html.range(of: #"(?<![-\w])"# + property + #"\s*:\s*[0-9.]+"#,
                                     options: .regularExpression) else { return nil }
        return Double(html[match].drop { $0 != ":" }.dropFirst()
            .trimmingCharacters(in: .whitespaces)).map { CGFloat($0) }
    }

    private static let namedReferences: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "copy": "©", "reg": "®", "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·"
    ]

    /// `text` with `&name;`, `&#123;`, and `&#x1F600;` replaced; anything else left as is.
    private static func decodingReferences(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = String()
        var rest = Substring(text)
        while let ampersand = rest.firstIndex(of: "&") {
            out += rest[..<ampersand]
            let after = rest[rest.index(after: ampersand)...]
            guard let semicolon = after.prefix(12).firstIndex(of: ";") else {
                out.append("&"); rest = after; continue
            }
            let body = after[..<semicolon]
            let replacement: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                replacement = UInt32(body.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map(String.init)
            } else if body.hasPrefix("#") {
                replacement = UInt32(body.dropFirst()).flatMap(Unicode.Scalar.init).map(String.init)
            } else {
                replacement = namedReferences[String(body)]
            }
            if let replacement {
                out += replacement
                rest = after[after.index(after: semicolon)...]
            } else {
                out.append("&"); rest = after
            }
        }
        return out + rest
    }
}

// MARK: - ━━━━━━━━━━ 5. HostWindow ━━━━━━━━━━
///
///   content.background(WindowReader(window: $window))        // the window a SwiftUI view is in
///   content.onHostWindow { $0.isMovable = false }            // set it up, before it is first drawn
///
/// Both go in the background, so that the probe, which has no size, never takes a click.
///
/// The window comes from `viewWillMove(toWindow:)`, which hands it over as an ordinary reference;
/// `NSView.window` is `unowned(unsafe)`. It also comes only when it changes, not at every update.

/// A view without a size that reports the window it is put in.
final class WindowProbeView: NSView {
    /// The view is in the window, which hasn't been drawn with it yet.
    var onAttach: ((NSWindow) -> Void)?
    /// The view is about to be in another window, or in none.
    var onChange: ((NSWindow?) -> Void)?
    private(set) weak var hostWindow: NSWindow?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let changed = hostWindow !== newWindow
        hostWindow = newWindow
        if changed { onChange?(newWindow) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let hostWindow { onAttach?(hostWindow) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Keeps a binding at the window that the view is in.
struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> WindowProbeView {
        let probe = WindowProbeView()
        probe.onChange = report
        return probe
    }

    func updateNSView(_ probe: WindowProbeView, context: Context) { probe.onChange = report }

    /// Next turn: AppKit moves the view in the middle of a SwiftUI update, when state can't change.
    private func report(_ newWindow: NSWindow?) {
        let binding = $window
        Task { @MainActor [weak newWindow] in
            if binding.wrappedValue !== newWindow { binding.wrappedValue = newWindow }
        }
    }
}

private struct WindowSetup: NSViewRepresentable {
    let configure: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowProbeView {
        let probe = WindowProbeView()
        probe.onAttach = configure
        return probe
    }

    func updateNSView(_ probe: WindowProbeView, context: Context) { probe.onAttach = configure }
}

extension View {
    /// Runs `configure` each time the view is put in a window.
    func onHostWindow(_ configure: @escaping @MainActor (NSWindow) -> Void) -> some View {
        background(WindowSetup(configure: configure))
    }
}

// MARK: - ━━━━━━━━━━ 6. SidebarWindow ━━━━━━━━━━
///
/// The window of an app with a sidebar of pages, of a size that never changes:
///
///   Window("MyApp", id: "main") {
///       SidebarSplitView(isSidebarVisible: $model.sidebarVisible, layout: .init(pageWidth: 680, height: 700)) {
///           SidebarList(selection: $model.page, items: Page.allCases) { Label($0.title, systemImage: $0.symbol) }
///       } detail: {
///           PageSwitcher().withoutAnimations().navigationTitle(model.page.title)
///       }
///       .fixedSizeWindow()
///   }
///   .windowResizability(.contentSize)
///   .defaultSize(layout.windowSize)
///
///   SidebarToggleFocus.install()       // at launch, before there is a window
///
/// MenuKit has its menu commands. A page in a hosting view of its own (an `AppKitScrollView`, say)
/// needs `withoutAnimations()` again: a transaction doesn't reach into it.

/// The measures of a sidebar window. As its size is fixed, every page knows how much room it has.
struct SidebarWindowLayout: Equatable, Sendable {
    var sidebarWidth: CGFloat = 220
    /// The split view's line between the sidebar and the page.
    var dividerWidth: CGFloat = 1
    var pageWidth: CGFloat
    var height: CGFloat

    /// Also with the sidebar hidden, so that showing it never resizes the window.
    var windowSize: CGSize { CGSize(width: sidebarWidth + dividerWidth + pageWidth, height: height) }
}

/// The sidebar and the page beside it.
struct SidebarSplitView<Sidebar: View, Detail: View>: View {
    @Binding var isSidebarVisible: Bool
    let layout: SidebarWindowLayout
    let sidebar: Sidebar
    let detail: Detail

    init(isSidebarVisible: Binding<Bool>, layout: SidebarWindowLayout,
         @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        _isSidebarVisible = isSidebarVisible
        self.layout = layout
        self.sidebar = sidebar()
        self.detail = detail()
    }

    var body: some View {
        NavigationSplitView(columnVisibility: Binding(
            get: { isSidebarVisible ? .all : .detailOnly },
            // The split view also writes it back unchanged as it lays itself out.
            set: { if isSidebarVisible != ($0 != .detailOnly) { isSidebarVisible = $0 != .detailOnly } })) {
            sidebar
                .navigationSplitViewColumnWidth(min: layout.sidebarWidth, ideal: layout.sidebarWidth, max: layout.sidebarWidth)
        } detail: {
            // The size goes on the page, never around the split view: a fixed frame there makes it
            // lay out both columns against that frame while AppKit animates the sidebar in.
            detail.frame(minWidth: layout.pageWidth, minHeight: layout.height)
        }
        .navigationSplitViewStyle(.prominentDetail)
    }
}

/// The sidebar's list. It has a selection of its own, so that a click shows at once and the app's
/// follows; a change from a menu or a button comes back into it.
struct SidebarList<Item: Hashable, Row: View>: View {
    @Binding var selection: Item
    let items: [Item]
    let row: (Item) -> Row
    @State private var shown: Item

    init(selection: Binding<Item>, items: [Item], @ViewBuilder row: @escaping (Item) -> Row) {
        _selection = selection
        self.items = items
        self.row = row
        _shown = State(initialValue: selection.wrappedValue)
    }

    var body: some View {
        List(selection: $shown) {
            ForEach(items, id: \.self) { row($0).tag($0) }
        }
        .listStyle(.sidebar)
        .withoutAnimations()
        .onAppear { shown = selection }
        .onChange(of: selection) { _, new in if shown != new { shown = new } }
        .onChange(of: shown) { _, new in if selection != new { selection = new } }
    }
}

extension View {
    /// No animations of any kind inside, whatever starts one outside. For what is in the columns
    /// of a split view: AppKit animates those itself as the sidebar shows or hides, and SwiftUI,
    /// told to animate the same change, would run against it.
    func withoutAnimations() -> some View {
        transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }

    /// Fixes the window's size to its content's, without a zoom button, full screen or tabs.
    func fixedSizeWindow() -> some View { background(FixedSizeWindow()) }
}

/// What `.windowResizability(.contentSize)` leaves open: it fixes the size, but the zoom button
/// stays live, and a toolbar moves the window down at every launch.
///
///   • Without `.resizable`, AppKit turns the zoom button off by itself. SwiftUI puts it back
///     whenever the content's sizes change (the sidebar shows or hides), so it is watched.
///   • The window arrives where it was saved, but without its toolbar. SwiftUI then grows it for the
///     toolbar downward from the bottom edge it had before, a toolbar's height lower each launch. So
///     its corner is kept, and put back once there is a toolbar, before the window is first drawn.
private struct FixedSizeWindow: NSViewRepresentable {
    @MainActor
    final class Coordinator {
        var styleMask: NSKeyValueObservation?
        var resize: (any NSObjectProtocol)?
        var restoredTopLeft: NSPoint?

        isolated deinit { if let resize { NotificationCenter.default.removeObserver(resize) } }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WindowProbeView {
        let probe = WindowProbeView()
        let coordinator = context.coordinator
        probe.onAttach = { [weak coordinator] in if let coordinator { Self.configure($0, coordinator) } }
        return probe
    }

    /// Again at each update, as AppKit can resize the window after this first ran. Every step can be
    /// repeated.
    func updateNSView(_ probe: WindowProbeView, context: Context) {
        if let window = probe.hostWindow { Self.configure(window, context.coordinator) }
    }

    private static func configure(_ window: NSWindow, _ coordinator: Coordinator) {
        if coordinator.styleMask == nil {
            // Before anything else: SwiftUI places the window anew as soon as the mask changes.
            if window.toolbar == nil { coordinator.restoredTopLeft = topLeft(of: window) }
            coordinator.styleMask = window.observe(\.styleMask) { window, _ in
                MainActor.assumeIsolated {
                    if window.styleMask.contains(.resizable) { window.styleMask.remove(.resizable) }
                }
            }
        }
        if window.styleMask.contains(.resizable) { window.styleMask.remove(.resizable) }
        window.collectionBehavior.remove(.fullScreenPrimary)
        window.collectionBehavior.insert(.fullScreenNone)
        window.tabbingMode = .disallowed
        window.contentView.map(steadyToolbar)

        guard window.toolbar != nil else {
            // The first resize that finds a toolbar is SwiftUI making room for it.
            if coordinator.resize == nil {
                coordinator.resize = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification, object: window, queue: nil) { [weak window, weak coordinator] _ in
                    MainActor.assumeIsolated {
                        if let window, let coordinator, window.toolbar != nil { configure(window, coordinator) }
                    }
                }
            }
            return
        }
        if let observer = coordinator.resize {
            NotificationCenter.default.removeObserver(observer)
            coordinator.resize = nil
        }
        if let restored = coordinator.restoredTopLeft, restored != topLeft(of: window) { window.setFrameTopLeftPoint(restored) }
        coordinator.restoredTopLeft = nil
        // The size is SwiftUI's. One worked out here would be a little off, and set back.
        let size = window.contentRect(forFrameRect: window.frame).size
        if window.contentMinSize != size { window.contentMinSize = size }
        if window.contentMaxSize != size { window.contentMaxSize = size }
    }

    private static func topLeft(of window: NSWindow) -> NSPoint { NSPoint(x: window.frame.minX, y: window.frame.maxY) }

    /// Keeps the toolbar over the page one color, with its line. Left automatic, AppKit ties it to
    /// the first scroll view it finds below, and draws it in the page's color until that scrolls.
    private static func steadyToolbar(in view: NSView) {
        if let controller = (view as? NSSplitView)?.delegate as? NSSplitViewController {
            for item in controller.splitViewItems {
                let style: NSTitlebarSeparatorStyle = item.behavior == .sidebar ? .none : .line
                if item.titlebarSeparatorStyle != style { item.titlebarSeparatorStyle = style }
            }
        } else {
            view.subviews.forEach(steadyToolbar)
        }
    }
}

/// Keeps the toolbar's sidebar button out of the keyboard focus. Hiding the sidebar takes the focus
/// from its list; AppKit gives it to the next control, this button, which then shows a focus ring
/// after every click for anyone with keyboard navigation on.
///
/// The button is SwiftUI's, found by SwiftUI's name for its toolbar item. Should that change, the
/// button has its focus ring again.
@MainActor
final class SidebarToggleFocus: NSObject {
    private static let identifier = NSToolbarItem.Identifier("com.apple.SwiftUI.navigationSplitView.toggleSidebar")
    private static var shared: SidebarToggleFocus?

    static func install() {
        guard shared == nil else { return }
        let observer = SidebarToggleFocus()
        shared = observer
        NotificationCenter.default.addObserver(observer, selector: #selector(toolbarWillAddItem(_:)),
                                               name: NSToolbar.willAddItemNotification, object: nil)
    }

    @objc private func toolbarWillAddItem(_ notification: Notification) {
        guard let item = notification.userInfo?["item"] as? NSToolbarItem, item.itemIdentifier == Self.identifier else { return }
        // Its button is there by the next turn.
        Task { item.view.map(Self.refuseFocus) }
    }

    private static func refuseFocus(_ view: NSView) {
        (view as? NSControl)?.refusesFirstResponder = true
        view.subviews.forEach(refuseFocus)
    }
}

// MARK: - ━━━━━━━━━━ 7. DockPresence ━━━━━━━━━━
///
/// For an app that lives on in the menu bar when its window closes: out of the Dock and without app
/// menus while there is no window, a regular app again from the moment the window is asked for.
///
///   static let dock = DockPresence(windowID: "main", leavesDock: { Preferences.closeToMenuBar })
///
///   dock.install()                                  // at launch
///   dock.showWindow()                               // from a menu, a notification, the Dock…
///   dock.openWindowAction = { openWindow(id: $0) }  // handed over by any view that has it

@MainActor
final class DockPresence: Loggable {
    nonisolated static let logTag = "[Dock]"

    let windowID: String
    /// Whether the app leaves the Dock with its window.
    private let leavesDock: () -> Bool
    private let onClose: () -> Void
    /// SwiftUI's `openWindow`. Until some view has handed it over, the window is opened the way a
    /// launch opens it.
    var openWindowAction: ((String) -> Void)?

    private var observers: [any NSObjectProtocol] = []
    /// What to do once the app is in the Dock, while it is on its way there.
    private var entering: [() -> Void] = []
    private var activations = 0

    /// `windowID` is the id of the scene, which SwiftUI puts in the window's identifier.
    init(windowID: String, leavesDock: @escaping () -> Bool = { true }, onClose: @escaping () -> Void = {}) {
        self.windowID = windowID
        self.leavesDock = leavesDock
        self.onClose = onClose
    }

    // MARK: State

    /// The app's window, also while it is closed.
    var window: NSWindow? { NSApp.windows.first(where: isWindow) }

    /// The window, while something can be shown on it. In the Dock (minimized) counts.
    var openWindow: NSWindow? { window.flatMap { $0.isVisible || $0.isMiniaturized ? $0 : nil } }

    /// Whether any of the window can be seen.
    var isWindowShowing: Bool { window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false }

    /// Whether the app is a regular one, as it is from the window being asked for until it closes.
    var isInDock: Bool { NSApp.activationPolicy() == .regular }

    func isWindow(_ window: NSWindow) -> Bool { window.identifier?.rawValue.contains(windowID) == true }

    // MARK: Following the window

    func install() {
        guard observers.isEmpty else { return }
        observe(NSWindow.willCloseNotification) { presence, window in
            guard let window, presence.isWindow(window) else { return }
            if presence.leavesDock() { presence.setPolicy(.accessory) }
            presence.onClose()
        }
        observe(NSApplication.didBecomeActiveNotification) { presence, _ in presence.activations += 1 }
        // For any way of showing the window that doesn't go through here.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            observe(name) { presence, window in
                guard let window, presence.isWindow(window), window.isVisible else { return }
                presence.setPolicy(.regular)
            }
        }
    }

    /// AppKit posts all of these on the main thread.
    private func observe(_ name: Notification.Name, _ handle: @escaping @MainActor (DockPresence, NSWindow?) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { if let self { handle(self, window) } }
        })
    }

    /// Matches the Dock to the window: at launch, and when what `leavesDock` answers has changed.
    func update() { setPolicy(leavesDock() && openWindow == nil ? .accessory : .regular) }

    /// For a launch to the menu bar.
    func leave() { setPolicy(.accessory) }

    /// For a launch that shows the window, which may not be on screen yet.
    func enter() { setPolicy(.regular) }

    private func setPolicy(_ policy: NSApplication.ActivationPolicy) {
        guard NSApp.activationPolicy() != policy else { return }
        let changed = NSApp.setActivationPolicy(policy)
        log("\(policy == .regular ? "Entering" : "Leaving") the Dock\(changed ? "" : " was refused")", level: changed ? .info : .warning)
    }

    // MARK: Showing the window

    /// Brings the app and its window to the front, opening the window if need be. `then` runs once
    /// it has been asked for.
    func showWindow(then: @escaping () -> Void = {}) {
        bringForward { [self] in
            if let window {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            } else if let openWindowAction {
                openWindowAction(windowID)
            } else {
                _ = NSApp.delegate?.applicationOpenUntitledFile?(NSApp)
            }
            then()
        }
    }

    /// Enters the Dock, activates the app, and then calls `show`.
    ///
    /// macOS makes an accessory app a regular one in its own time. One activated before that is done
    /// has its Dock icon but can be left with a blank menu bar until the person has switched apps,
    /// sometimes more than once. So the rest waits a moment too short to notice. An app that is
    /// already regular doesn't wait.
    private func bringForward(showing show: @escaping () -> Void) {
        if !entering.isEmpty {
            // Asked again during the wait.
            entering.append(show)
            return
        }
        guard NSApp.activationPolicy() != .regular else {
            NSApp.activate()
            return show()
        }
        let earlier = activations
        entering = [show]
        setPolicy(.regular)
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            let waiting = entering
            entering = []
            NSApp.activate()
            waiting.forEach { $0() }
            let wasActive = NSApp.isActive
            try? await Task.sleep(for: .milliseconds(300))
            // macOS can turn down a request that no longer looks like the click's own. If the app
            // was active in the meantime, or the window is gone, that was the person's doing.
            guard !NSApp.isActive, !wasActive, activations == earlier, openWindow != nil else { return }
            log("Activation was turned down; asking again")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

// MARK: - ━━━━━━━━━━ 8. SheetChrome ━━━━━━━━━━
///
/// What every sheet looks like: its name in a strip across the top, the content on the window's
/// background, and its buttons along the bottom.
///
///   SheetChrome("Add a Device", width: 500, height: 500) {
///       form.padding(20)
///   } buttons: {
///       Spacer()
///       SheetButton("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
///       SheetButton("Add") { add() }.keyboardShortcut(.defaultAction)
///   }
///
///   VStack(spacing: 0) {                     // or the parts, for a sheet laid out another way
///       SheetTitleBar("Rename Tag")
///       VStack { SmallSheetGlyph("tag"); field }.padding(20)
///       Divider()
///       HStack { … Text("Rename").sheetButtonLabel() … }.sheetBottomBar()
///   }
///   .smallSheetFrame()

struct SheetChrome<Content: View, Buttons: View>: View {
    let title: String
    let width: CGFloat
    let height: CGFloat?
    let scrollsIfNeeded: Bool
    let content: Content
    let buttons: Buttons

    /// Without a `height`, as tall as its content. `scrollsIfNeeded` puts content that is taller
    /// than the sheet in a scroll view, and only then: for text whose length varies.
    init(_ title: String, width: CGFloat, height: CGFloat? = nil, scrollsIfNeeded: Bool = false,
         @ViewBuilder content: () -> Content, @ViewBuilder buttons: () -> Buttons) {
        self.title = title
        self.width = width
        self.height = height
        self.scrollsIfNeeded = scrollsIfNeeded
        self.content = content()
        self.buttons = buttons()
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTitleBar(title)
            Group {
                if scrollsIfNeeded {
                    // The first that fits.
                    ViewThatFits(in: .vertical) {
                        content.frame(maxHeight: .infinity, alignment: .top)
                        ScrollView { content }
                    }
                } else {
                    content
                }
            }
            .frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity, alignment: .top)
            Divider()
            HStack(spacing: 12) { buttons }.sheetBottomBar()
        }
        .frame(width: width, height: height)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct SheetTitleBar: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(Divider(), alignment: .bottom)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A button for a sheet's bottom bar.
struct SheetButton: View {
    let title: String
    var role: ButtonRole?
    let action: () -> Void

    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) { Text(title).sheetButtonLabel() }
    }
}

/// A small sheet's large glyph, between its title and its first field.
struct SmallSheetGlyph: View {
    static let pointSize: CGFloat = 58
    let systemName: String

    init(_ systemName: String) { self.systemName = systemName }

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: Self.pointSize))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The margins of a sheet's bar of buttons.
    func sheetBottomBar() -> some View {
        padding(.vertical, 12).padding(.horizontal, 20)
    }

    /// The frame of a sheet that asks for one thing (a name): as tall as its content.
    func smallSheetFrame(width: CGFloat = 340) -> some View {
        background(Color(nsColor: .windowBackgroundColor))
            .frame(width: width)
            .fixedSize()
    }
}

extension Text {
    /// The label of a button in a sheet's bottom bar.
    func sheetButtonLabel() -> some View {
        font(.system(size: 12)).padding(4)
    }
}

// MARK: - ━━━━━━━━━━ 9. Alerts ━━━━━━━━━━
///
/// From AppKit, on whatever window there is:
///
///   NSAlert("Couldn't Save", "The disk is full.").present()
///   let answer = await NSAlert("Delete It?", "This can't be undone.", buttons: ["Delete", "Cancel"]).response(on: window)
///   if answer == .alertFirstButtonReturn { … }
///
/// From SwiftUI, one after another, on the window or sheet in front:
///
///   let alerts = AlertQueue()                                              // in the app's model
///   window.background(AlertHost(queue: alerts, isInFront: !sheetIsOpen))   // once in each
///   alerts.enqueue(.confirm("Delete It?", "…", action: "Delete", role: .destructive) { delete() })
///
/// An alert is a sheet wherever there is a window for one. A modal alert stops the whole app, its
/// background work's updates included, so it is only for when there is no window at all.

/// Which window a sheet or alert goes on when the caller doesn't say. An app sets these at launch if
/// the front window isn't the answer.
@MainActor
enum SheetHost {
    /// The app's own choice of window.
    static var window: () -> NSWindow? = {
        // Not an About panel or the like, if there is a real window.
        [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }.map { root(of: $0) }.first { $0.canBecomeMain } ?? NSApp.keyWindow
    }
    /// Whether the window is on its way (at launch, say), so that it is worth waiting for.
    static var isExpectingWindow: () -> Bool = { false }
    /// How long it is waited for before an alert is shown without it.
    static var patience: Duration = .seconds(1)

    /// Where a new sheet goes: `preferred`, or the app's choice, if something can be shown on it,
    /// brought back if it is in the Dock. If that has a sheet of the app's own open, on that: AppKit
    /// shows a window's second sheet only once the first has closed, and until then nobody would
    /// know of it. Alerts and panels are left to finish first.
    fileprivate static func ready(_ preferred: NSWindow?) -> NSWindow? {
        for case let window? in [preferred, window()].map({ $0.map { root(of: $0) } }) where window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            return front(of: window, past: { !($0 is NSPanel) })
        }
        return nil
    }

    /// The window that a sheet, an alert or a popover is on: a second alert goes there, not on the
    /// first, and nothing goes on a popover, which would take it along as it closes.
    private static func root(of window: NSWindow) -> NSWindow {
        var root = window
        while let host = root.sheetParent ?? root.parent { root = host }
        return root
    }

    /// The sheet in front of everything on `window`, or the window.
    fileprivate static func front(of window: NSWindow, past: (NSWindow) -> Bool = { _ in true }) -> NSWindow {
        var front = window
        while let sheet = front.attachedSheet, sheet.isVisible, past(sheet) { front = sheet }
        return front
    }
}

extension NSAlert {
    /// The first button is the default one, unless `destructive`: then Return does nothing. One named
    /// "Cancel" also answers Escape.
    convenience init(_ title: String, _ message: String = "", style: NSAlert.Style = .warning, buttons: [String] = ["OK"],
                     destructive: Bool = false) {
        self.init()
        messageText = title
        informativeText = message
        alertStyle = style
        for title in buttons { addButton(withTitle: title) }
        if destructive { self.buttons.first?.hasDestructiveAction = true }
    }

    /// Shows the alert as a sheet on `window`, else on the app's window, and hands over the answer.
    /// It goes on top of a sheet that is open there, and after an alert that is. `activates` brings
    /// the app forward, for an alert that can come while the person is in another.
    func present(on window: NSWindow? = nil, activates: Bool = false,
                 then handle: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) {
        present(on: window, activates: activates, waited: .zero, then: handle)
    }

    private func present(on window: NSWindow?, activates: Bool, waited: Duration,
                         then handle: (@MainActor (NSApplication.ModalResponse) -> Void)?) {
        if activates || NSApp.isHidden { NSApp.activate() }
        if let host = SheetHost.ready(window) {
            if activates { (window ?? SheetHost.window() ?? host).makeKeyAndOrderFront(nil) }
            beginSheetModal(for: host) { response in handle?(response) }
        } else if SheetHost.isExpectingWindow(), waited < SheetHost.patience {
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                present(on: window, activates: activates, waited: waited + .milliseconds(100), then: handle)
            }
        } else {
            // An app without a window is not in front, and its alert would open behind.
            NSApp.activate()
            handle?(runModal())
        }
    }

    /// `present`, for a caller that can wait without holding anything up.
    func response(on window: NSWindow? = nil, activates: Bool = false) async -> NSApplication.ModalResponse {
        await withCheckedContinuation { continuation in
            present(on: window, activates: activates) { continuation.resume(returning: $0) }
        }
    }

    /// For a question that has to be answered before its caller returns (whether the app may quit).
    /// Still a sheet, on top of any that is open, but nothing else in the app works until it is
    /// answered.
    func presentAndWait(on window: NSWindow? = nil) -> NSApplication.ModalResponse {
        NSApp.activate()
        guard let host = SheetHost.ready(window) else { return runModal() }
        host.makeKeyAndOrderFront(nil)
        beginSheetModal(for: SheetHost.front(of: host)) { NSApp.stopModal(withCode: $0) }
        return NSApp.runModal(for: self.window)
    }
}

// MARK: SwiftUI alerts

/// An alert with everything its buttons act on. That travels with the alert, so a request that
/// comes while another is open can neither redirect that one nor get lost.
struct AlertRequest: Identifiable {
    struct Action {
        var title: String
        var role: ButtonRole?
        var perform: @MainActor () -> Void
    }

    let id = UUID()
    var title: String
    var message: String
    /// Nil for a notice with one button.
    var primary: Action?
    /// "OK" for a notice, "Cancel" for a question.
    var dismissTitle: String
    /// Undoes what led to the question, or goes on after a notice.
    var onDismiss: (@MainActor () -> Void)?

    static func notice(_ title: String, _ message: String, button: String = "OK",
                       then: (@MainActor () -> Void)? = nil) -> AlertRequest {
        AlertRequest(title: title, message: message, primary: nil, dismissTitle: button, onDismiss: then)
    }

    /// Return answers with the action, unless its role is `.destructive`: then it takes a click.
    static func confirm(_ title: String, _ message: String, action: String, role: ButtonRole? = nil,
                        dismiss: String = "Cancel", cancel: (@MainActor () -> Void)? = nil,
                        perform: @escaping @MainActor () -> Void) -> AlertRequest {
        AlertRequest(title: title, message: message, primary: Action(title: action, role: role, perform: perform),
                     dismissTitle: dismiss, onDismiss: cancel)
    }
}

/// The alert on screen and those waiting behind it.
@MainActor
@Observable
final class AlertQueue {
    private(set) var presented: AlertRequest?
    private var waiting: [AlertRequest] = []

    init() {}

    func enqueue(_ alert: AlertRequest) {
        if presented == nil, waiting.isEmpty { presented = alert } else { waiting.append(alert) }
    }

    func dismissPresented() {
        guard presented != nil else { return }
        presented = nil
        // The next one a turn later, once this one's dismissal is through.
        DispatchQueue.main.async { [weak self] in
            guard let self, presented == nil, !waiting.isEmpty else { return }
            presented = waiting.removeFirst()
        }
    }
}

/// Shows the queue's alerts on the window or sheet it is in the background of. With one in each,
/// `isInFront` is true for the one in front only.
struct AlertHost: View {
    let queue: AlertQueue
    var isInFront = true

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .alert(Text(queue.presented?.title ?? ""),
                   isPresented: Binding(get: { isInFront && queue.presented != nil }, set: { if !$0 { queue.dismissPresented() } }),
                   presenting: queue.presented) { alert in
                if let primary = alert.primary {
                    Button(alert.dismissTitle, role: .cancel) { alert.onDismiss?() }
                    // macOS gives Return to a plain action and withholds it from a destructive one.
                    // A `.defaultAction` shortcut here would override that.
                    Button(primary.title, role: primary.role) { primary.perform() }
                } else {
                    Button(alert.dismissTitle) { alert.onDismiss?() }.keyboardShortcut(.defaultAction)
                }
            } message: { Text($0.message) }
    }
}

// MARK: - ━━━━━━━━━━ 10. SavePanel ━━━━━━━━━━
///
///   guard let url = await SavePanelPresenter.present(.init(name: "Backup.zip", types: [.zip])) else { return }
///   guard let url = await panel.chooseURL(on: window) else { return }     // a panel set up by hand
///
/// As a sheet, like the open panel, on `window` or the app's own (`SheetHost.window`), and like that one,
/// after an alert that is open.

@MainActor
struct SavePanelConfiguration {
    /// The file name to start from.
    var name: String
    var types: [UTType] = []
    var title: String?
    var message: String?
    var prompt: String?
    /// Nil: wherever the last panel was.
    var directoryURL: URL?
    var canCreateDirectories = true
    /// Nil keeps what the person last chose.
    var showsExtension: Bool?
    /// Views of the app's own in the panel.
    var accessoryView: NSView?

    init(name: String, types: [UTType] = [], title: String? = nil, message: String? = nil, prompt: String? = nil,
         directoryURL: URL? = nil, canCreateDirectories: Bool = true, showsExtension: Bool? = nil, accessoryView: NSView? = nil) {
        self.name = name
        self.types = types
        self.title = title
        self.message = message
        self.prompt = prompt
        self.directoryURL = directoryURL
        self.canCreateDirectories = canCreateDirectories
        self.showsExtension = showsExtension
        self.accessoryView = accessoryView
    }
}

@MainActor
enum SavePanelPresenter {
    /// Where to save, or nil if the person canceled.
    static func present(_ configuration: SavePanelConfiguration, on window: NSWindow? = nil) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = configuration.name
        if !configuration.types.isEmpty { panel.allowedContentTypes = configuration.types }
        if let title = configuration.title { panel.title = title }
        if let message = configuration.message { panel.message = message }
        if let prompt = configuration.prompt { panel.prompt = prompt }
        if let directory = configuration.directoryURL { panel.directoryURL = directory }
        panel.canCreateDirectories = configuration.canCreateDirectories
        if let shows = configuration.showsExtension { panel.isExtensionHidden = !shows }
        panel.accessoryView = configuration.accessoryView
        return await panel.chooseURL(on: window)
    }
}

extension NSSavePanel {
    /// Shows the panel, a save or an open one, and returns the (first) URL chosen.
    func chooseURL(on window: NSWindow? = nil) async -> URL? { await answer(on: window) == .OK ? url : nil }

    /// The panels that are open.
    private static var unanswered: Set<NSSavePanel> = []

    /// Shows the panel as a sheet on `window`, or on the app's own, and waits for the answer. There always is one,
    /// which AppKit alone doesn't see to: it never shows a panel on a window that has a sheet, and never answers for
    /// that one, nor for one whose window goes away. Here, a panel comes after an alert that is open. On top of
    /// another panel, or if its window has gone, it counts as canceled.
    fileprivate func answer(on window: NSWindow?) async -> NSApplication.ModalResponse {
        var host = SheetHost.ready(window)
        while let window = host, let sheet = window.attachedSheet {
            if let panel = sheet as? NSSavePanel, Self.unanswered.contains(panel) { return .cancel }
            // An alert has to be answered first. A sheet of the app's own, on a window just coming out of the Dock,
            // only has to appear: the panel goes on top of it.
            while window.attachedSheet === sheet, sheet is NSPanel || !sheet.isVisible {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return .cancel }
                guard Self.isThere(window) else { return .cancel }
            }
            host = SheetHost.ready(window)
        }
        Self.unanswered.insert(self)
        // First runs when the panel is on its window, which it is at once.
        let watch = host.map { host in
            Task {
                while !Task.isCancelled, Self.unanswered.contains(self) {
                    if sheetParent == nil, !Self.isThere(host) { return cancel(nil) }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        defer { watch?.cancel() }
        return await withCheckedContinuation { continuation in
            // Only the first answer counts, should its window go at that very moment.
            let finish = { (response: NSApplication.ModalResponse) in
                if Self.unanswered.remove(self) != nil { continuation.resume(returning: response) }
            }
            if let host {
                beginSheetModal(for: host, completionHandler: finish)
            } else {
                // Without a window, a panel of its own, which doesn't hold up the rest of the app.
                NSApp.activate()
                begin(completionHandler: finish)
            }
        }
    }

    /// Hidden or in the Dock, a window keeps its sheets.
    private static func isThere(_ window: NSWindow) -> Bool { window.isVisible || window.isMiniaturized || NSApp.isHidden }
}

// MARK: - ━━━━━━━━━━ 11. FilePanels ━━━━━━━━━━
///
///   FilePanels.shared.open(.folder(prompt: "Add")) { urls in add(urls[0]) }
///   FilePanels.shared.save(.init(name: "Backup.zip", types: [.zip])) { url in backUp(to: url) }
///   Button("Choose…") { … }.disabled(FilePanels.shared.isShowing)
///
/// The panels of `OpenPanelPresenter` and `SavePanelPresenter`, for an app that shows one at a time: asked
/// again while one is open (a second click, a shortcut), nothing happens. Views and menus can follow
/// `isShowing`, and turn off what can't go on until the panel is answered.

@MainActor @Observable
final class FilePanels {
    /// For the whole app. A document window that has panels of its own can have one of these, too.
    static let shared = FilePanels()

    /// Whether a panel is open, or waits for an alert to be answered. It is over by the time `use` is called,
    /// which can ask for the next one. Nothing gets in between: all of that is one turn of the main thread.
    private(set) var isShowing = false

    init() {}

    /// `use` is given what was chosen, never an empty list, and isn't called if the person canceled.
    func open(_ configuration: OpenPanelConfiguration, on window: NSWindow? = nil, then use: @escaping @MainActor ([URL]) -> Void) {
        show(then: use) {
            guard case .urls(let urls) = await OpenPanelPresenter.present(configuration: configuration, attachedTo: window), !urls.isEmpty else { return nil }
            return urls
        }
    }

    /// `use` is given where to save, and isn't called if the person canceled.
    func save(_ configuration: SavePanelConfiguration, on window: NSWindow? = nil, then use: @escaping @MainActor (URL) -> Void) {
        show(then: use) { await SavePanelPresenter.present(configuration, on: window) }
    }

    private func show<Answer>(then use: @escaping @MainActor (Answer) -> Void, _ ask: @escaping @MainActor () async -> Answer?) {
        guard !isShowing else { return }
        isShowing = true
        Task {
            let answer = await ask()
            isShowing = false
            if let answer { use(answer) }
        }
    }
}
