// MARK: - MenuKit.swift
// Copyright © 2026 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
/// Menus, both kinds: the main menu bar of a windowed app, and the status item and drop-down of
/// a menu bar applet.
///
/// STANDARDIZED MENUS — one file, in every project. An app hooks in from its own code and never
/// edits this file.
///
/// CONTENTS
/// ────────
///   1. MenuBar     — `Commands` building blocks for a windowed SwiftUI app: standard command
///                    groups, an AppKit-validated Edit menu, and menu-refresh hooks.
///   2. MenuControl — `MenuController`: an NSStatusItem and its menu, described as values and
///                    rebuilt on every open, plus `SymbolCache`, a cached SF Symbol loader.
///   3. PageCommands — the View menu of an app with a sidebar of pages, and `OpenWindowButton`.
///   4. ActionMenuItem — an `NSMenuItem` that runs a closure, for a menu built in AppKit.
///
/// They are independent; an app may use any of them. Each section opens with its own
/// documentation. To jump to one, search for "━ 2." (its number).
///
/// Needs DebugLogKit (`Loggable`) and WindowKit (`AboutPanel`), for section 2.

import AppKit
import Combine
import SwiftUI

// MARK: - ━━━━━━━━━━ 1. MenuBar ━━━━━━━━━━
///
/// The common chrome of a SwiftUI `Commands` menu bar: the application menu's About / Settings… /
/// Hide / Quit items, the emptied system slots, the AppKit-validated Edit menu, the restored
/// Window menu items (Minimize, Zoom, Bring All to Front), the launch-time flags that strip
/// Dictation and Emoji & Symbols, and the refresh-on-open hook several menus use to stay
/// current. Menu CONTENT — the app's own menus and its File and View items — is app logic and
/// stays in each app.
///
/// EVERY PIECE STANDS ALONE
/// ────────────────────────
/// Each `Commands` struct below owns exactly the slots its documentation names and nothing
/// else, so any subset can be dropped into an app's own `Commands` body next to its
/// hand-written groups. Nothing here depends on anything else here except
/// `StandardEditMenu` → `MenuTextFocus` (and `StandardEditCommands` is always paired with
/// `StandardEditMenu`), and nothing in this section depends on the other shared files.
///
///   var body: some Commands {
///       AppInfoCommands(appName: "MyApp")
///       AppSettingsCommands { NotificationCenter.default.post(name: .openMyAppSettings,
///                                                             object: nil) }
///       // no Save/Print/Services empties after .commandsRemoved() — see EmptyCommandGroup
///       StandardEditCommands()      // + StandardEditMenu.install(undoRedo: .suppressed)
///       MinimizeZoomCommands()      // only after .commandsRemoved()
///       BringAllToFrontCommands()
///       // …the app's own File / View / custom menus…
///   }
///
/// ONE RULE: A SLOT HAS ONE OWNER
/// ──────────────────────────────
/// Two `CommandGroup(replacing:)` for the same placement — one here, one in the app — do
/// not merge; which one wins is unspecified and has changed between macOS releases. If an
/// app needs its own version of a slot, it skips the piece that owns it. The slots each
/// piece owns are listed in its doc comment and in the README.
///
/// Every piece is also a single `Commands` value, which counts as one argument against
/// `CommandsBuilder`'s ten-per-block limit, so adopting them shrinks the `Group {}` splitting
/// the hand-written bodies needed.

// MARK: - Application Menu

/// "About <App>" with the ⌘? key equivalent the stock item lacks.
///
/// Owns: `.appInfo`.
///
/// The default action is sent through the responder chain with `target: nil`, as the stock
/// item is, so an app delegate that implements `orderFrontStandardAboutPanel(_:)` (or a
/// custom selector passed via `action`) can still intercept it.
struct AppInfoCommands: Commands {
    let appName: String
    let action: @MainActor () -> Void

    init(appName: String,
         action: @escaping @MainActor () -> Void = {
             NSApp.sendAction(#selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                              to: nil, from: nil)
         }) {
        self.appName = appName
        self.action = action
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(appName)") { action() }
                .keyboardShortcut("?", modifiers: .command)
        }
    }
}

/// "Settings…" ⌘, at the system's own anchor.
///
/// Owns: `.appSettings`.
///
/// Every app here opens a hand-built settings window rather than a SwiftUI `Settings`
/// scene (see WindowKit.swift), and dropping that scene also drops the item it used to
/// inject. This restores it. How the window is reached — a responder-chain selector, a
/// notification, an event bus — is the app's business and goes in `action`.
struct AppSettingsCommands: Commands {
    let action: @MainActor () -> Void
    let isDisabled: @MainActor () -> Bool

    init(isDisabled: @escaping @MainActor () -> Bool = { false },
         action: @escaping @MainActor () -> Void) {
        self.action = action
        self.isDisabled = isDisabled
    }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings\u{2026}") { action() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(isDisabled())
        }
    }
}

/// "Hide <App>" ⌘H, "Hide Others" ⌥⌘H, "Show All".
///
/// Owns: `.appVisibility`.
///
/// Only needed where the stock group is gone — after `.commandsRemoved()` — or where the
/// app wants the group's exact wording pinned. An app that keeps the system's application
/// menu already has these items.
struct AppVisibilityCommands: Commands {
    let appName: String

    var body: some Commands {
        CommandGroup(replacing: .appVisibility) {
            Button("Hide \(appName)") { NSApp.hide(nil) }
                .keyboardShortcut("h", modifiers: .command)
            Button("Hide Others") { NSApp.hideOtherApplications(nil) }
                .keyboardShortcut("h", modifiers: [.command, .option])
            Button("Show All") { NSApp.unhideAllApplications(nil) }
        }
    }
}

/// "Quit <App>" ⌘Q.
///
/// Owns: `.appTermination`.
///
/// `action` defaults to `NSApp.terminate(nil)`. Pass your own to, for example, dismiss
/// an attached sheet first: AppKit silently refuses to terminate while a sheet is attached.
struct AppTerminationCommands: Commands {
    let appName: String
    let action: @MainActor () -> Void

    init(appName: String,
         action: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }) {
        self.appName = appName
        self.action = action
    }

    var body: some Commands {
        CommandGroup(replacing: .appTermination) {
            Button("Quit \(appName)") { action() }
                .keyboardShortcut("q", modifiers: .command)
        }
    }
}

/// Removes the Services submenu from the application menu.
///
/// Owns: `.systemServices`.
///
/// Not needed after `.commandsRemoved()`, which already removes Services; there it only
/// adds an empty section (a doubled separator). See `EmptyCommandGroup`.
struct ServicesSuppressionCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .systemServices) {}
    }
}

// MARK: - Empty Slots

/// Empties one system command slot.
///
/// Owns: whatever placement it is given.
///
/// The bare empty closure is deliberate: `{ EmptyView() }` fails to compile for some
/// placements, and the empty closure is the one spelling that works for all of them.
///
/// Only empty a slot that actually has items. After `.commandsRemoved()` most slots are
/// already empty, and emptying one again still gives it a section of its own — which shows
/// as a stray separator (for example two at the bottom of the File menu from `.saveItem`
/// and `.printItem`, and a doubled one in the application menu from
/// `ServicesSuppressionCommands`). Compare a dump of the menu tree with and without it.
///
/// Common uses, each its own line so an app takes only the ones it means:
///
///     EmptyCommandGroup(.saveItem)        // no document model: Save, Save As, Revert
///     EmptyCommandGroup(.printItem)       // Page Setup, Print
///     EmptyCommandGroup(.undoRedo)        // no undo model (or see StandardEditCommands)
///     EmptyCommandGroup(.toolbar)         // Show/Hide/Customize Toolbar
///     EmptyCommandGroup(.sidebar)         // Show/Hide Sidebar
///     EmptyCommandGroup(.singleWindowList) // single-window apps
///     EmptyCommandGroup(.help)            // see "Help menu" below
///
/// ### The duplicate View menu
/// A `CommandMenu("View")` produces a SECOND View menu beside the system one. To put items
/// in the View menu, empty `.sidebar` and `.toolbar` as needed and inject with
/// `CommandGroup(after: .toolbar)` (or `before: .sidebar` to land above AppKit's tab-bar
/// items). Leave `.windowSize` alone: AppKit re-adds Enter Full Screen and the tab items
/// there every time the menu opens, and emptying it makes the menu visibly snap between two
/// versions as SwiftUI strips them again.
///
/// ### Help menu
/// `EmptyCommandGroup(.help)` removes the Help menu, except in an app whose `Commands`
/// body re-evaluates (on selection changes, say): the emptied menu's title stays in the menu bar and every rebuild re-adds it.
/// Those apps keep `EmptyCommandGroup(.help)` and add `HelpMenuRemover.install()`.
/// (`.commandsRemoved()` on the scene drops the Help menu outright — see
/// `HelpMenuRemover`.)
struct EmptyCommandGroup: Commands {
    let placement: CommandGroupPlacement

    init(_ placement: CommandGroupPlacement) {
        self.placement = placement
    }

    var body: some Commands {
        CommandGroup(replacing: placement) {}
    }
}

// MARK: - Edit Menu

/// Empties SwiftUI's two Edit-menu slots, so SwiftUI builds no Edit menu at all and
/// `StandardEditMenu` can install AppKit's. Always used together with it.
///
/// Owns: `.undoRedo` and `.pasteboard`.
///
/// ### Why the Edit menu is not a SwiftUI `Commands` group
/// A command's `.disabled(_:)` is re-evaluated only when SwiftUI state the `Commands`
/// body observes changes (an `@Observable` property, for example). Keyboard focus is
/// AppKit state SwiftUI never observes, so gating Cut / Copy / Paste / Select All on text
/// focus from SwiftUI reads a stale answer: in practice the items stayed disabled while
/// an Open or Save panel's filename field had focus, and ⌘A/⌘C/⌘V did nothing there.
/// AppKit's own items — nil-targeted standard selectors — are validated against the
/// first responder on every menu open and every key equivalent, which is exactly the
/// "enabled when there is something to act on" rule.
struct StandardEditCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {}
        CommandGroup(replacing: .pasteboard) {}
    }
}

/// Installs and keeps an AppKit Edit menu in a SwiftUI app's menu bar: Undo / Redo (by
/// choice), Cut, Copy, Paste and Select All, all sent through the responder chain and
/// validated by AppKit against whatever holds first responder — a text field, a toolbar
/// search field, an Open or Save panel.
///
/// Pair it with `StandardEditCommands()` in the `Commands` body, then install once the menu
/// bar exists:
///
///     // applicationDidFinishLaunching
///     StandardEditMenu.install()                                  // text only, with undo
///     StandardEditMenu.install(undoRedo: .suppressed)              // no undo
///     StandardEditMenu.install(selectAll: .scoped(                 // app selection too
///         isAvailable: { canSelectAllItems() }, perform: { selectAllItems() }))
///
/// Two AppKit/SwiftUI behaviors it handles:
/// - SwiftUI rebuilds the menu bar whenever command state changes (a file load that
///   changes a submenu, for example) and drops every top-level item it did not create.
///   The installer watches the main menu's item notifications and puts the Edit menu back
///   in the same run-loop pass, before the menu bar redraws or a key equivalent is matched.
///   (Measured: present at every 100 ms sample through a file load.)
/// - AppKit appends AutoFill, Start Dictation… and Emoji & Symbols to anything titled
///   "Edit". The menu rebuilds its own items on every update, so those never appear.
///   (`MenuBarPolicy.suppressInputMenuItems()` remains the belt to this suspenders.)
@MainActor
final class StandardEditMenu: NSObject, NSMenuDelegate {

    /// Where Undo and Redo come from.
    enum UndoRedo {
        /// ⌘Z / ⇧⌘Z as `undo:` / `redo:` through the responder chain — enabled whenever the
        /// first responder's undo manager has something to undo, including in any text
        /// field.
        case responderChain
        /// No Undo or Redo items.
        case suppressed
    }

    /// What Select All does when no text field has focus.
    enum SelectAll {
        /// Text only: the standard nil-targeted `selectAll:` item.
        case text
        /// Text first, then the app's own selection. While a text-entry control has focus
        /// (`MenuTextFocus.isActive()`) `selectAll:` goes to the responder chain; otherwise
        /// `perform` runs. Enabled when either applies — checked live, each time AppKit
        /// validates the item. (A gallery grid's or list's own selection.)
        case scoped(isAvailable: @MainActor () -> Bool, perform: @MainActor () -> Void)
    }

    private static var shared: StandardEditMenu?

    /// Insert the Edit menu after File and keep it there. Call once, after the menu bar
    /// exists (`applicationDidFinishLaunching`); a second call replaces the configuration.
    static func install(undoRedo: UndoRedo = .responderChain, selectAll: SelectAll = .text) {
        shared?.invalidate()
        let menu = StandardEditMenu(undoRedo: undoRedo, selectAll: selectAll)
        shared = menu
        menu.reinstallIfNeeded()
    }

    private let undoRedo: UndoRedo
    private let selectAll: SelectAll
    private let editMenu = NSMenu(title: "Edit")
    /// The main menu `editMenu` was last inserted into. Tracked here, and weakly, rather
    /// than read back from `editMenu.supermenu`, which AppKit declares `unowned(unsafe)`.
    private weak var hostMenu: NSMenu?

    private init(undoRedo: UndoRedo, selectAll: SelectAll) {
        self.undoRedo = undoRedo
        self.selectAll = selectAll
        super.init()
        editMenu.delegate = self
        populate(editMenu)
        /// Any menu's notifications: SwiftUI may also swap in a new main menu object.
        /// `menuDidChange` ignores everything but the current main menu.
        for name in [NSMenu.didAddItemNotification, NSMenu.didRemoveItemNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(menuDidChange(_:)), name: name, object: nil)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func invalidate() {
        NotificationCenter.default.removeObserver(self)
        if let hostMenu, let item = hostMenu.items.first(where: { $0.submenu === editMenu }) {
            hostMenu.removeItem(item)
        }
    }

    @objc private func menuDidChange(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, menu === NSApp.mainMenu else { return }
        reinstallIfNeeded()
    }

    /// Returns at once when the Edit menu is already in the main menu — including for the
    /// notification its own insertion posts.
    private func reinstallIfNeeded() {
        guard let mainMenu = NSApp.mainMenu else { return }
        if mainMenu.items.contains(where: { $0.submenu === editMenu }) {
            hostMenu = mainMenu   /// follow the item should SwiftUI ever carry it over
            return
        }
        /// A menu can have only one supermenu; detach it from a main menu SwiftUI replaced.
        if let old = hostMenu, let item = old.items.first(where: { $0.submenu === editMenu }) {
            old.removeItem(item)
        }
        let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        item.submenu = editMenu
        let fileIndex = mainMenu.items.firstIndex { $0.submenu?.title == "File" }
        mainMenu.insertItem(item, at: fileIndex.map { $0 + 1 } ?? min(1, mainMenu.items.count))
        hostMenu = mainMenu
    }

    // MARK: Items

    func menuNeedsUpdate(_ menu: NSMenu) {
        populate(menu)
    }

    private func populate(_ menu: NSMenu) {
        menu.removeAllItems()
        if case .responderChain = undoRedo {
            menu.addItem(NSMenuItem(title: "Undo", action: #selector(MenuKitUndoActions.undo(_:)), keyEquivalent: "z"))
            menu.addItem(NSMenuItem(title: "Redo", action: #selector(MenuKitUndoActions.redo(_:)), keyEquivalent: "Z"))
            menu.addItem(.separator())
        }
        menu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        menu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        menu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        /// No separator before Select All: the system Edit menu has none.
        switch selectAll {
        case .text:
            menu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)),
                                    keyEquivalent: "a"))
        case .scoped:
            let item = NSMenuItem(title: "Select All", action: #selector(scopedSelectAll(_:)),
                                  keyEquivalent: "a")
            item.target = self
            menu.addItem(item)
        }
    }

    @objc private func scopedSelectAll(_ sender: Any?) {
        guard case let .scoped(_, perform) = selectAll else { return }
        if MenuTextFocus.isActive() {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: sender)
        } else {
            perform()
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(scopedSelectAll(_:)),
              case let .scoped(isAvailable, _) = selectAll else { return true }
        return MenuTextFocus.isActive() || isAvailable()
    }
}

// MARK: - Text Focus

/// Whether typing would currently land in a text-entry control.
///
/// For decisions made at the moment of an action, such as `StandardEditMenu`'s scoped
/// Select All — never for a SwiftUI command's `.disabled(_:)`, which is evaluated too
/// rarely for focus to be current (see `StandardEditCommands`).
///
/// It looks at the key window AND at any sheet attached to the main window, which is where
/// an open/save panel's filename field lives while the key window may still report the
/// parent.
enum MenuTextFocus {

    /// True when the key window's, or the main window's attached sheet's, first responder
    /// is a text-entry control.
    @MainActor
    static func isActive() -> Bool {
        if let key = NSApp.keyWindow, isActive(in: key) { return true }
        if let sheet = NSApp.mainWindow?.attachedSheet, sheet !== NSApp.keyWindow,
           isActive(in: sheet) {
            return true
        }
        return false
    }

    /// True when `window`'s first responder is a text-entry control.
    ///
    /// This asks about the window's RETAINED first responder, which a window keeps while
    /// it is not key; callers that care where typing would actually land should use
    /// `isActive()` instead.
    @MainActor
    static func isActive(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        if responder is NSTextField || responder is NSTextView { return true }
        /// SwiftUI's text inputs are private NSView subclasses; their class names are the
        /// only thing that identifies them.
        return matchesTextClassName(String(describing: type(of: responder)))
    }

    /// True when `name` reads as the class name of a text-entry control. Exposed so the
    /// rule can be exercised without a live window.
    static func matchesTextClassName(_ name: String) -> Bool {
        if name.contains("TextField") || name.contains("TextEditor")
            || name.contains("SearchField") || name.contains("EditableText") {
            return true
        }
        return name.contains("Text")
            && (name.contains("Field") || name.contains("Editor") || name.contains("Input"))
    }
}

// MARK: - Window Menu

/// A divider and "Bring All to Front" at the end of the window-arrangement group.
///
/// Owns: nothing — it inserts `after: .windowArrangement`.
///
/// `.commandsRemoved()` drops SwiftUI's own copy of this item. It is appended rather than
/// restored by replacing `.windowArrangement`, because AppKit rebuilds Minimize, Zoom, the
/// tiling items and the window list every time the Window menu opens; replacing the slot
/// made SwiftUI strip them again a few frames later and the menu visibly snapped.
struct BringAllToFrontCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Divider()
            Button("Bring All to Front") { NSApp.arrangeInFront(nil) }
        }
    }
}

/// Minimize (⌘M) and Zoom at the top of the Window menu, above AppKit's Fill / Center group.
/// Opt-in.
///
/// Owns: nothing — it inserts `before: .windowArrangement`.
///
/// AppKit adds the tiling items (Fill, Center, Move & Resize) and the window list itself,
/// but Minimize and Zoom are SwiftUI's, and `.commandsRemoved()` drops them along with
/// everything else. An app that strips the stock commands therefore needs this to get them
/// back. Inserted beside the slot rather than replacing it, for the same reason as
/// `BringAllToFrontCommands`. Pair the two for a complete Window menu:
///
///     MinimizeZoomCommands()
///     BringAllToFrontCommands()
struct MinimizeZoomCommands: Commands {
    var body: some Commands {
        CommandGroup(before: .windowArrangement) {
            Button("Minimize") { NSApp.keyWindow?.performMiniaturize(nil) }
                .keyboardShortcut("m", modifiers: .command)
            Button("Zoom") { NSApp.keyWindow?.performZoom(nil) }
        }
    }
}

// MARK: - Help Menu Removal

/// Keeps the Help menu out of the menu bar of an app with no help book. Opt-in.
///
/// Owns: nothing in the `Commands` body. Pair it with `EmptyCommandGroup(.help)` there, which
/// stops SwiftUI refilling the menu; this removes the title that remains:
///
///     // applicationDidFinishLaunching
///     HelpMenuRemover.install()
///
/// Needed only where the `Commands` body re-evaluates: SwiftUI
/// rebuilds the menu bar on each re-evaluation and puts the Help item back. The remover
/// takes it out at install time and again from the main menu's own add-item notification —
/// the signal `StandardEditMenu` uses, in the same run-loop pass, before the menu bar
/// redraws — with a menu-tracking backstop for any path that posts no notification.
///
/// An app whose window scene uses `.commandsRemoved()` has no Help menu at all and does
/// not need this. That is the definitive fix, at the cost of
/// rebuilding the application menu's Hide / Quit items (`AppVisibilityCommands`,
/// `AppTerminationCommands`) and anything else the app relied on the stock groups for.
///
/// ### Identifying the menu
/// By identity first: the item whose submenu is `NSApp.helpMenu` — the menu AppKit has
/// designated as the Help menu (it gets the search field), independent of language. Then
/// by title, English "Help", on both the item and its submenu, because AppKit fills the
/// Help menu in late and `NSApp.helpMenu` may not be set yet when a rebuild lands. The
/// title fallback does not work in other localizations.
@MainActor
final class HelpMenuRemover: NSObject {

    private static var shared: HelpMenuRemover?

    /// Start removing the Help menu, now and after every menu-bar rebuild. Call once the
    /// menu bar exists (`applicationDidFinishLaunching`); repeat calls are ignored.
    static func install() {
        guard shared == nil else { return }
        let remover = HelpMenuRemover()
        shared = remover
        remover.removeIfPresent()
    }

    private var trackingBackstop: MenuTrackingObserver?

    private override init() {
        super.init()
        /// Any menu's notifications: SwiftUI may also swap in a new main menu object.
        NotificationCenter.default.addObserver(
            self, selector: #selector(menuDidAddItem(_:)),
            name: NSMenu.didAddItemNotification, object: nil)
        trackingBackstop = MenuTrackingObserver { [weak self] _ in self?.removeIfPresent() }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func menuDidAddItem(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, menu === NSApp.mainMenu else { return }
        removeIfPresent()
    }

    private func removeIfPresent() {
        guard let mainMenu = NSApp.mainMenu,
              let item = mainMenu.items.first(where: Self.isHelpItem) else { return }
        mainMenu.removeItem(item)
    }

    /// True when `item` is the menu bar's Help item. See "Identifying the menu" above.
    static func isHelpItem(_ item: NSMenuItem) -> Bool {
        if let help = NSApp.helpMenu, item.submenu === help { return true }
        return item.title == "Help" || item.submenu?.title == "Help"
    }
}

// MARK: - Launch-Time Policy

/// One-time AppKit settings that shape the menu bar. Each is its own call.
@MainActor
enum MenuBarPolicy {

    /// Turns off automatic window tabbing, which removes the View menu's Show Tab Bar /
    /// Show All Tabs items and the Window menu's tab items. Call before the first window
    /// is created — the `App` initializer or `applicationWillFinishLaunching`.
    ///
    /// Skip it in an app that wants tabs.
    static func disableAutomaticWindowTabbing() {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// Hides the "Start Dictation…" and "Emoji & Symbols" items AppKit appends to the Edit
    /// menu.
    ///
    /// These two `UserDefaults` keys are undocumented and the only known way to do it.
    /// AppKit reads them ONCE while building the Edit menu, so call this from
    /// `applicationWillFinishLaunching`; any later has no effect. They are written to
    /// `.standard` because that is the domain AppKit reads — a suite would do nothing.
    static func suppressInputMenuItems(dictation: Bool = true,
                                       characterPalette: Bool = true) {
        if dictation {
            UserDefaults.standard.set(true, forKey: "NSDisabledDictationMenuItem")
        }
        if characterPalette {
            UserDefaults.standard.set(true, forKey: "NSDisabledCharacterPaletteMenuItem")
        }
    }
}

// MARK: - Refresh on Open

/// Calls `handler` each time a menu — optionally one with a given title — is about to be
/// shown.
///
/// A `Commands` body only picks up state SwiftUI observes, so a title or checkmark that
/// depends on anything else — AppKit state, a file's name on disk — goes stale (as does
/// `.disabled`; see `StandardEditCommands`). `NSMenu.didBeginTrackingNotification`
/// fires immediately before a menu is displayed, which is the moment to push the current
/// value in.
///
/// It observes the notification rather than becoming the menu's `delegate`, which SwiftUI's
/// Commands bridge owns; replacing that would break `.disabled`.
///
/// Selector-based on purpose: the block-based observer API needs an `@Sendable` closure,
/// which drags in "sending risks data races" warnings and a nonisolated-deinit problem for
/// the token. AppKit posts this notification on the main thread.
@MainActor
final class MenuTrackingObserver: NSObject {
    private let menuTitle: String?
    private let handler: @MainActor (NSMenu) -> Void

    /// - Parameters:
    ///   - menuTitle: Only menus with this title trigger `handler` (for example "File").
    ///     `nil` for every menu, the menu bar included.
    ///   - handler: Receives the menu about to open.
    init(menuTitle: String? = nil, handler: @escaping @MainActor (NSMenu) -> Void) {
        self.menuTitle = menuTitle
        self.handler = handler
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(menuDidBeginTracking(_:)),
            name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    /// Releasing the observer is how to stop it.
    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func menuDidBeginTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        if let menuTitle, menu.title != menuTitle { return }
        handler(menu)
    }
}

extension View {
    /// Runs `action` each time any menu is about to be shown — the SwiftUI-side
    /// counterpart of `MenuTrackingObserver`, for a view inside a `Commands` body that
    /// mirrors state into `@State`.
    func onMenuTracking(perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            action()
        }
    }
}

extension NSMenu {
    /// The first item with this key equivalent and exactly these modifiers.
    ///
    /// For finding a SwiftUI-built item to retitle from a `MenuTrackingObserver` — the
    /// title is usually the very thing being changed, so it cannot be used to find it.
    func firstItem(keyEquivalent: String,
                   modifiers: NSEvent.ModifierFlags) -> NSMenuItem? {
        items.first {
            $0.keyEquivalent == keyEquivalent
                && $0.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask)
                    == modifiers.intersection(.deviceIndependentFlagsMask)
        }
    }
}

// MARK: - Undo Actions

/// Declares the responder-chain actions `undo:` and `redo:` so the Edit menu can name them
/// with `#selector`, which the compiler checks, instead of building a `Selector` from a
/// string. AppKit implements them (on NSResponder subclasses and the window's undo
/// manager) without exposing them to Swift. Never instantiated; it only spells
/// the selectors.
private final class MenuKitUndoActions: NSObject {
    @objc func undo(_ sender: Any?) {}
    @objc func redo(_ sender: Any?) {}
}

// MARK: - ━━━━━━━━━━ 2. MenuControl ━━━━━━━━━━
///
/// A `@MainActor NSObject` owning an `NSStatusItem` with a template SF Symbol and an
/// `autoenablesItems = false` menu: action rows, preference-backed checkmark rows, info and
/// detail lines, lazy submenus, custom-view rows, a Settings…/About…/Quit tail, and a
/// synchronous termination path that pulls the status item. Which rows an applet carries,
/// and how dynamic they are, is all in the value it hands over.
///
/// WIRING IT UP
/// ────────────
///   private lazy var menu = MenuController(.init(
///       appName: "MyApp",
///       icon: { .symbol(.menuBar("antenna.radiowaves.left.and.right", weight: .bold),
///                       fallbackTitle: "MyApp") },
///       elements: { [weak self] in
///           guard let self else { return [] }
///           return [
///               .header("Upon Sleep While Undocked:"),
///               .toggle(id: "wifiSleep", title: "Disable Wi-Fi", key: "z",
///                       isOn: { Preferences.disableWiFiDuringSleep },
///                       setOn: { Preferences.disableWiFiDuringSleep = $0 }),
///               .separator,
///               .action(id: "settings", title: "Settings…", key: ",") {
///                   self.settings.open()
///               },
///               .separator,
///               .about(title: "About MyApp…"),
///               .separator,
///               .quit(title: "Quit MyApp"),
///           ]
///       }))
///
///   menu.install()                            // at launch
///   menu.prepareForTerminationSynchronously() // in applicationWillTerminate
///
/// ONE MODEL: REBUILD ON EVERY OPEN
/// ────────────────────────────────
/// `elements` is a closure re-evaluated each time the menu opens, and the menu is rebuilt
/// from what it returns. That single model means a row that appears conditionally, a checkmark that tracks a
/// preference, and a row whose title includes live state are all just the closure returning
/// something different — no insert/remove bookkeeping, no separator-pair tracking, no
/// `updateCheckmarksFromPreferences()`.
///
/// Rebuilding does NOT discard custom views: `.custom` caches its `NSView` by id and
/// reuses it across rebuilds, calling `update` on each open, so a persistent status view is
/// updated in place rather than rebuilt.
///
/// TWO CONSEQUENCES WORTH KNOWING
/// ──────────────────────────────
/// 1. `NSMenuItem` references do not survive a rebuild, so nothing outside the menu can
///    hold an item and reach in to set `isEnabled` or a warning glyph. Express the same thing as `isEnabled:` and `symbolName:` on the
///    element, computed from the permission state inside the `elements` closure, which is
///    re-read on every open. Holding an item and mutating it later would silently affect an
///    object no longer in the menu.
/// 2. Handlers outlive the open. The per-element closures are retained until the next
///    rebuild, so one capturing its owner strongly forms a cycle through this controller —
///    harmless while both live for the app's lifetime, and broken by
///    `prepareForTerminationSynchronously()`, but capture `[weak self]` in `elements` and
///    let the per-element closures inherit that unwrapped reference.

// MARK: - Symbol Cache
///
/// Cached, configured SF Symbol glyphs — system or private (CoreGlyphsPrivate).
///
/// It lives here rather than in a file of its own because every use of it is a menu-bar
/// icon or a glyph inside a menu item. `MenuController` routes every glyph it draws
/// through it, so a menu rebuilt on every open never re-resolves the same symbol.
///
///   SymbolCache.shared.image(named: "ethernet", pointSize: 13, weight: .semibold,
///                            scale: .medium, isPrivate: true)
///   SymbolCache.shared.image(symbol, alpha: 0.25)
///   SymbolCache.shared.prewarm([.menuBar("network"), .menuBar("network.slash")])

/// One symbol's full parameter set — a cache key, a prewarm request, and the argument to
/// `MenuBarIcon`, all in one value.
public struct SymbolSpec: Hashable, Sendable {
    public var name: String
    public var pointSize: CGFloat?
    public var weight: NSFont.Weight?
    /// `NSImage.SymbolScale` is not `Sendable`/`Hashable`, so the raw value is stored.
    public var scaleRawValue: Int?
    /// Resolve from `CoreGlyphsPrivate.bundle` rather than the system symbol set.
    public var isPrivate: Bool

    public var scale: NSImage.SymbolScale? {
        get { scaleRawValue.flatMap(NSImage.SymbolScale.init(rawValue:)) }
        set { scaleRawValue = newValue?.rawValue }
    }

    public init(name: String,
                pointSize: CGFloat? = nil,
                weight: NSFont.Weight? = nil,
                scale: NSImage.SymbolScale? = nil,
                isPrivate: Bool = false) {
        self.name = name
        self.pointSize = pointSize
        self.weight = weight
        self.scaleRawValue = scale?.rawValue
        self.isPrivate = isPrivate
    }

    /// The size/weight/scale combination the menu-bar button uses in every one of these
    /// applets. `weight` differs per app, so it stays a parameter.
    public static func menuBar(_ name: String, weight: NSFont.Weight = .regular,
                               isPrivate: Bool = false) -> SymbolSpec {
        SymbolSpec(name: name, pointSize: NSFont.systemFontSize, weight: weight,
                   scale: .medium, isPrivate: isPrivate)
    }

    /// The size/weight/scale used for glyphs rendered inside menu item titles.
    public static func menuItem(_ name: String, isPrivate: Bool = false) -> SymbolSpec {
        SymbolSpec(name: name, pointSize: NSFont.systemFontSize, weight: .regular,
                   scale: .medium, isPrivate: isPrivate)
    }

    fileprivate var cacheKey: String {
        var key = name
        if let pointSize { key += "|p:\(pointSize)" }
        if let weight { key += "|w:\(weight.rawValue)" }
        if let scaleRawValue { key += "|s:\(scaleRawValue)" }
        if isPrivate { key += "|private" }
        return key
    }
}

/// `@MainActor`: every caller is on the main thread, and the compiler enforces it.
@MainActor
public final class SymbolCache {
    public static let shared = SymbolCache()

    /// A plain dictionary rather than NSCache. The set of symbols an applet uses is small
    /// and entirely known at launch (all of it prewarmed), so eviction is pure downside:
    /// an NSCache can drop a glyph under memory pressure and pay to rebuild it during the
    /// very redraw that pressure made expensive.
    private var cache: [String: NSImage] = [:]

    /// Specs that did not resolve on this system — a private glyph whose bundle moved, a
    /// symbol newer than this OS. Remembered so an icon refreshed on every observed change
    /// does not repeat the failed lookup each time.
    private var missing: Set<String> = []

    /// Separate cache for alpha-composited variants, so `image(_:alpha:)` does not allocate
    /// a new NSImage on every call — e.g. on each network-state update, when the menu-bar
    /// icon is redrawn in its dimmed disconnected state.
    ///
    /// The source image is retained alongside the result. The key incorporates the source's
    /// ObjectIdentifier, which is unique only among LIVE objects: had the cache held the
    /// result alone, a released source image's address could be reused by a different
    /// NSImage, and that unrelated image would then hit this cache and be drawn with the
    /// previous symbol's pixels. Every caller today passes an image owned by `cache` above
    /// and is already safe; retaining the source makes that a property of this type rather
    /// than of its callers' habits.
    private var alphaCache: [String: (source: NSImage, result: NSImage)] = [:]

    private init() {}

    /// The private SF Symbols bundle, for glyphs with no public equivalent (such as
    /// `ethernet`). Resolved once; nil on a system where the path
    /// has moved, in which case `isPrivate` lookups return nil and the caller falls back.
    private static let coreGlyphsBundle: Bundle? = Bundle(
        path: "/System/Library/PrivateFrameworks/SFSymbols.framework/Versions/A/Resources/CoreGlyphsPrivate.bundle")

    /// Obtain, or create and cache, a configured symbol image.
    ///
    /// `SymbolConfiguration(pointSize:weight:)` is only constructed when BOTH are supplied,
    /// since the initializer requires both; `scale` may be supplied alone or composed onto
    /// the point-size configuration.
    public func image(named name: String,
                      pointSize: CGFloat? = nil,
                      weight: NSFont.Weight? = nil,
                      scale: NSImage.SymbolScale? = nil,
                      isPrivate: Bool = false) -> NSImage? {
        image(SymbolSpec(name: name, pointSize: pointSize, weight: weight,
                         scale: scale, isPrivate: isPrivate))
    }

    public func image(_ spec: SymbolSpec) -> NSImage? {
        let key = spec.cacheKey
        if let cached = cache[key] { return cached }
        if missing.contains(key) { return nil }

        let base: NSImage?
        if spec.isPrivate {
            guard let bundle = Self.coreGlyphsBundle else {
                missing.insert(key)
                return nil
            }
            base = NSImage(symbolName: spec.name, bundle: bundle, variableValue: 0.0)
        } else {
            base = NSImage(systemSymbolName: spec.name, accessibilityDescription: nil)
        }
        guard var symbol = base else {
            missing.insert(key)
            return nil
        }

        var configuration: NSImage.SymbolConfiguration?
        if let pointSize = spec.pointSize, let weight = spec.weight {
            configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        }
        if let scale = spec.scale {
            let scaleConfiguration = NSImage.SymbolConfiguration(scale: scale)
            configuration = configuration?.applying(scaleConfiguration) ?? scaleConfiguration
        }
        if let configuration, let configured = symbol.withSymbolConfiguration(configuration) {
            symbol = configured
        }

        /// Template images are tinted by AppKit to match the menu bar's appearance, which is
        /// what makes a status icon follow light/dark mode and the menu's highlight state.
        symbol.isTemplate = true
        cache[key] = symbol
        return symbol
    }

    /// Applies alpha to an existing symbol. The composited result is cached by the source's
    /// pointer identity and the alpha value, so a repeatedly-rendered dimmed icon costs one
    /// allocation rather than one per redraw.
    public func image(_ symbol: NSImage?, alpha: CGFloat) -> NSImage? {
        guard let symbol else { return nil }
        guard alpha < 1.0 else { return symbol }

        /// `ObjectIdentifier` directly, not its `hashValue`: the identifier wraps a pointer
        /// and is unique per live object, whereas a derived hash could collide.
        let key = "\(ObjectIdentifier(symbol))|a:\(alpha)"
        if let cached = alphaCache[key] { return cached.result }

        var size = symbol.size
        if size.width <= 0 || size.height <= 0 { size = NSSize(width: 16, height: 16) }

        /// `NSImage(size:flipped:drawingHandler:)` rather than `lockFocus()`/`unlockFocus()`,
        /// which are deprecated and capture the drawing at a single backing scale factor.
        let output = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            /// For a template mask, white is the opaque region. Filling with white at the
            /// requested alpha and then drawing the symbol with `.destinationIn` uses the
            /// symbol's own alpha as a mask, yielding a faded tint rather than a faded fill.
            NSColor.white.withAlphaComponent(alpha).setFill()
            rect.fill()
            symbol.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1.0)
            return true
        }
        output.isTemplate = true
        alphaCache[key] = (source: symbol, result: output)
        return output
    }

    /// Builds and caches a set of symbols ahead of first use, so the first render of the
    /// menu bar and menu does no symbol construction. Call once at launch.
    public func prewarm(_ specs: [SymbolSpec]) {
        for spec in specs { _ = image(spec) }
    }
}

// MARK: - Menu Bar Icon

/// What the status item's button displays.
@MainActor
public struct MenuBarIcon {
    /// Nil renders `fallbackTitle` as text instead, as does a glyph that cannot be
    /// resolved.
    public var symbol: SymbolSpec?
    /// A second symbol tried when `symbol` fails to resolve — for a primary glyph from
    /// the private CoreGlyphs bundle, which may not exist.
    public var fallbackSymbol: SymbolSpec?
    /// Text shown when no symbol resolves.
    public var fallbackTitle: String?
    /// Dims the glyph. Applied through `SymbolCache`'s alpha cache, so a repeatedly
    /// redrawn dimmed icon costs one allocation, not one per redraw.
    public var alpha: CGFloat
    /// Reads out to assistive technologies, and sets the button's tooltip when
    /// `toolTip` is nil.
    public var accessibilityDescription: String?
    public var toolTip: String?
    /// Text drawn after the glyph, in the same button (a live value such as free disk
    /// space). Nil or empty shows the glyph alone.
    public var label: String?

    public init(symbol: SymbolSpec?,
                fallbackSymbol: SymbolSpec? = nil,
                fallbackTitle: String? = nil,
                alpha: CGFloat = 1.0,
                accessibilityDescription: String? = nil,
                toolTip: String? = nil,
                label: String? = nil) {
        self.label = label
        self.symbol = symbol
        self.fallbackSymbol = fallbackSymbol
        self.fallbackTitle = fallbackTitle
        self.alpha = alpha
        self.accessibilityDescription = accessibilityDescription
        self.toolTip = toolTip
    }

    public static func symbol(_ spec: SymbolSpec,
                              fallbackSymbol: SymbolSpec? = nil,
                              fallbackTitle: String? = nil,
                              alpha: CGFloat = 1.0,
                              accessibilityDescription: String? = nil,
                              toolTip: String? = nil,
                              label: String? = nil) -> MenuBarIcon {
        MenuBarIcon(symbol: spec, fallbackSymbol: fallbackSymbol,
                    fallbackTitle: fallbackTitle, alpha: alpha,
                    accessibilityDescription: accessibilityDescription, toolTip: toolTip,
                    label: label)
    }
}

// MARK: - Menu Elements

/// One row of the menu.
@MainActor
public enum MenuElement {
    /// A plain command row.
    case action(MenuActionSpec)
    /// A checkmark row bound to a preference.
    case toggle(MenuToggleSpec)
    /// A dimmed, non-interactive section label ("Upon Dock/Undock:").
    case header(String)
    /// A dimmed, non-interactive line of live state ("Server name: …").
    case info(MenuInfoSpec)
    /// A submenu whose contents are built lazily, the first time it is expanded.
    case submenu(MenuSubmenuSpec)
    /// A row rendered by a custom `NSView`, created once and reused across rebuilds.
    case custom(MenuCustomSpec)
    case separator
}

/// Where an inline glyph sits relative to the row's text.
public enum MenuGlyphPlacement: Sendable {
    /// Glyph, space, then the text — a status line such as "Actively streaming".
    case leading
    /// Text, space, then the glyph — such as a trailing warning triangle on a row whose
    /// permission has been denied.
    case trailing
}

/// A command row. `symbolName` renders a glyph inline in the title; `leadingSymbolName`
/// sets the item's own image well instead (a leading warning glyph, say).
@MainActor
public struct MenuActionSpec {
    public var id: String
    public var title: String
    public var key: String
    public var modifiers: NSEvent.ModifierFlags?
    public var symbolName: String?
    public var glyphPlacement: MenuGlyphPlacement
    public var glyphColor: NSColor?
    public var leadingSymbolName: String?
    public var isEnabled: Bool
    public var handler: () -> Void
}

/// A checkmark row bound to a preference.
///
/// `isOn` is re-read on every menu open, which is what makes an external change to the
/// preference show up without any explicit reconcile pass. `willChange` runs before the
/// write and can veto it by returning false — to demand a Bluetooth or Automation permission
/// before letting a row turn on, for example.
@MainActor
public struct MenuToggleSpec {
    public var id: String
    public var title: String
    public var key: String
    public var modifiers: NSEvent.ModifierFlags?
    public var symbolName: String?
    public var glyphPlacement: MenuGlyphPlacement
    public var isEnabled: Bool
    public var isOn: () -> Bool
    public var willChange: ((Bool) -> Bool)?
    public var setOn: (Bool) -> Void
}

/// A dimmed, non-interactive line. `symbolName` puts a glyph inline ahead of the text;
/// `indent` shifts it right, for a detail line beneath a heading.
///
/// The indent is a paragraph-style head indent rather than leading spaces, so it is exact
/// and survives truncation. Use it rather than a hand-built `NSView` detail row — see
/// `MenuCustomSpec` for why a custom view is the wrong tool for content that varies per
/// build.
@MainActor
public struct MenuInfoSpec {
    public var text: String
    public var symbolName: String?
    public var glyphPlacement: MenuGlyphPlacement
    public var color: NSColor?
    public var indent: CGFloat
    public var font: NSFont?
}

/// A submenu built lazily on expansion, per `NSMenuDelegate.menuNeedsUpdate`.
///
/// Building on expansion rather than on every open matters when the contents are
/// expensive — an `SCDynamicStore` pass and a `getifaddrs` walk, say — which should not be
/// paid by a user who opens the menu to click Quit.
@MainActor
public struct MenuSubmenuSpec {
    public var id: String
    public var title: String
    public var isEnabled: Bool
    public var elements: () -> [MenuElement]
}

/// A row rendered by a custom `NSView`.
///
/// `make` is called once per id for the controller's lifetime and the view is reused on
/// every rebuild; `update` runs on each menu open. This is what keeps a live status view
/// a single long-lived object that is updated in
/// place, rather than something rebuilt from scratch whenever the menu opens.
///
/// USE A FIXED SET OF IDS. Because views are cached and never evicted, minting an id per
/// item of varying content — one per network interface, say — grows the cache without
/// bound as that content churns. For rows that vary per build, use `.groupHeading` and
/// `.detail`, which render the same heading-plus-indented-detail shape through attributed
/// titles and hold no state at all.
@MainActor
public struct MenuCustomSpec {
    public var id: String
    public var isEnabled: Bool
    public var make: () -> NSView
    public var update: ((NSView) -> Void)?
}

// MARK: - Element Convenience Constructors

public extension MenuElement {

    static func action(id: String, title: String, key: String = "",
                       modifiers: NSEvent.ModifierFlags? = nil,
                       symbolName: String? = nil,
                       glyphPlacement: MenuGlyphPlacement = .leading,
                       glyphColor: NSColor? = nil,
                       leadingSymbolName: String? = nil,
                       isEnabled: Bool = true,
                       handler: @escaping () -> Void) -> MenuElement {
        .action(MenuActionSpec(id: id, title: title, key: key, modifiers: modifiers,
                               symbolName: symbolName, glyphPlacement: glyphPlacement,
                               glyphColor: glyphColor,
                               leadingSymbolName: leadingSymbolName,
                               isEnabled: isEnabled, handler: handler))
    }

    static func toggle(id: String, title: String, key: String = "",
                       modifiers: NSEvent.ModifierFlags? = nil,
                       symbolName: String? = nil,
                       glyphPlacement: MenuGlyphPlacement = .trailing,
                       isEnabled: Bool = true,
                       isOn: @escaping () -> Bool,
                       willChange: ((Bool) -> Bool)? = nil,
                       setOn: @escaping (Bool) -> Void) -> MenuElement {
        .toggle(MenuToggleSpec(id: id, title: title, key: key, modifiers: modifiers,
                               symbolName: symbolName, glyphPlacement: glyphPlacement,
                               isEnabled: isEnabled,
                               isOn: isOn, willChange: willChange, setOn: setOn))
    }

    static func info(_ text: String, symbolName: String? = nil,
                     glyphPlacement: MenuGlyphPlacement = .leading,
                     color: NSColor? = nil, indent: CGFloat = 0,
                     font: NSFont? = nil) -> MenuElement {
        .info(MenuInfoSpec(text: text, symbolName: symbolName,
                           glyphPlacement: glyphPlacement, color: color,
                           indent: indent, font: font))
    }

    /// A prominent, non-interactive heading — the first line of a group in a submenu, with
    /// detail lines indented beneath it.
    static func groupHeading(_ text: String) -> MenuElement {
        .info(text, color: .labelColor,
              font: .systemFont(ofSize: 13, weight: .regular))
    }

    /// An indented detail line beneath a `groupHeading`.
    static func detail(_ text: String, indent: CGFloat = 24) -> MenuElement {
        .info(text, color: .tertiaryLabelColor, indent: indent,
              font: .systemFont(ofSize: 12))
    }

    static func submenu(id: String, title: String, isEnabled: Bool = true,
                        elements: @escaping () -> [MenuElement]) -> MenuElement {
        .submenu(MenuSubmenuSpec(id: id, title: title, isEnabled: isEnabled,
                                 elements: elements))
    }

    static func custom(id: String, isEnabled: Bool = false,
                       make: @escaping () -> NSView,
                       update: ((NSView) -> Void)? = nil) -> MenuElement {
        .custom(MenuCustomSpec(id: id, isEnabled: isEnabled, make: make, update: update))
    }

    /// The About row every applet ends with, above Quit. It opens WindowKit's About panel unless
    /// given something else to do.
    static func about(title: String, key: String = "?",
                      handler: (() -> Void)? = nil) -> MenuElement {
        .action(id: "about", title: title, key: key, handler: handler ?? { AboutPanel.show() })
    }

    /// The Quit row. Targets `NSApp` directly rather than the controller, so ⌘Q works
    /// through AppKit's own termination path.
    static func quit(title: String, key: String = "q") -> MenuElement {
        .action(id: "quit", title: title, key: key) { NSApp.terminate(nil) }
    }
}

// MARK: - Controller Configuration

@MainActor
public struct MenuControllerConfiguration {
    /// Used in log lines and as the status item's default accessibility label.
    public var appName: String

    /// The current menu-bar icon. Re-evaluated whenever `refreshIcon()` is called and on
    /// every menu open, so it can read live state directly.
    public var icon: () -> MenuBarIcon

    /// The menu's contents. Re-evaluated on every `menuWillOpen`. Capture `self` weakly.
    public var elements: () -> [MenuElement]

    /// Observable properties to track. The controller re-reads them under
    /// `withObservationTracking` and calls `refreshIcon()` whenever any of them changes,
    /// re-arming itself each time. Leave nil for an applet whose icon is static.
    ///
    ///     observing: { [weak self] in
    ///         guard let self else { return }
    ///         _ = self.appState.isConnected
    ///         _ = self.appState.ipv4Address
    ///     }
    public var observing: (() -> Void)?

    /// Runs at the start of every `menuWillOpen`, before the elements closure. For the
    /// side effects the applets perform on open — re-enforcing a permission state,
    /// re-resolving a live value that may be stale.
    public var willOpen: (() -> Void)?

    /// Symbols to build ahead of first use, so the first render does no symbol
    /// construction. The icon's own symbols are prewarmed automatically.
    public var prewarmSymbols: [SymbolSpec]

    /// Whether the status item is shown. The controller asks when it is installed and whenever the
    /// app's preferences change, and adds or removes the item to match. Nil always shows it.
    public var isVisible: (() -> Bool)?

    /// Runs when the item has been added (true) or removed (false).
    public var onVisibilityChange: ((Bool) -> Void)?

    /// A click with the right button, or with Control held, on the status item. True means that it
    /// was dealt with; false opens the menu as usual.
    public var onSecondaryClick: (() -> Bool)?

    public init(appName: String,
                icon: @escaping () -> MenuBarIcon,
                elements: @escaping () -> [MenuElement],
                observing: (() -> Void)? = nil,
                willOpen: (() -> Void)? = nil,
                prewarmSymbols: [SymbolSpec] = [],
                isVisible: (() -> Bool)? = nil,
                onVisibilityChange: ((Bool) -> Void)? = nil,
                onSecondaryClick: (() -> Bool)? = nil) {
        self.appName = appName
        self.icon = icon
        self.elements = elements
        self.observing = observing
        self.willOpen = willOpen
        self.prewarmSymbols = prewarmSymbols
        self.isVisible = isVisible
        self.onVisibilityChange = onVisibilityChange
        self.onSecondaryClick = onSecondaryClick
    }
}

// MARK: - Menu Controller

@MainActor
public final class MenuController: NSObject, NSMenuDelegate, Loggable {
    public nonisolated static let logTag = "[MenuController]"

    private let configuration: MenuControllerConfiguration

    private var statusItem: NSStatusItem?
    private var menu: NSMenu?

    /// Custom views, kept alive across rebuilds and keyed by element id — see
    /// `MenuCustomSpec`.
    private var customViews: [String: NSView] = [:]

    /// Handlers for the items currently in the menu, keyed by the item's `representedObject`
    /// id. Rebuilt on every open alongside the items themselves.
    private var handlers: [String: () -> Void] = [:]

    /// Submenu builders for the currently-built menu, keyed by submenu id, so
    /// `menuNeedsUpdate` can populate a submenu lazily on expansion.
    private var submenuBuilders: [String: () -> [MenuElement]] = [:]

    /// Cache of attributed titles that carry an inline glyph. Building one allocates an
    /// `NSTextAttachment` and lays out a symbol; the same handful of titles is rebuilt on
    /// every menu open, so caching them makes an open essentially free.
    private let titleCache: NSCache<NSString, NSAttributedString> = {
        let cache = NSCache<NSString, NSAttributedString>()
        cache.countLimit = 64
        return cache
    }()

    /// `applyIcon` runs on every observed change and every menu open, so a symbol this OS
    /// does not have would otherwise write a line to the log on each one.
    private var didWarnAboutMissingGlyph = false

    /// Cleared by teardown, which stops the observation from re-arming.
    private var isObserving = false

    private var isInstalled = false
    private var isUpdatingVisibility = false
    private var needsVisibilityUpdate = false
    private var defaultsObserver: (any NSObjectProtocol)?
    private var clickMonitor: Any?

    public init(_ configuration: MenuControllerConfiguration) {
        self.configuration = configuration
        super.init()
    }

    // MARK: Installation

    /// Creates the status item and its menu, if it is to be shown, and from then on follows
    /// `isVisible`. Call once, at launch.
    public func install() {
        guard !isInstalled else { return }
        isInstalled = true
        if configuration.isVisible != nil {
            /// Whatever changes the preference (a checkbox, a restored backup, `defaults write`).
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateVisibility() }
            }
        }
        updateVisibility()
    }

    /// Adds or removes the status item, as `isVisible` says. Runs by itself when a preference
    /// changes; call it when anything else that `isVisible` reads does.
    public func updateVisibility() {
        /// AppKit writes preferences of its own as an item is added or removed, and the notification
        /// of that comes back here before the item is in place.
        guard isInstalled else { return }
        guard !isUpdatingVisibility else {
            needsVisibilityUpdate = true
            return
        }
        isUpdatingVisibility = true
        defer { isUpdatingVisibility = false }
        /// Once more if asked meanwhile: `onVisibilityChange` can change what `isVisible` answers.
        /// Not for ever, should the two disagree.
        for _ in 0..<3 {
            needsVisibilityUpdate = false
            let isWanted = configuration.isVisible?() ?? true
            if isWanted, statusItem == nil {
                addStatusItem()
                configuration.onVisibilityChange?(true)
            } else if !isWanted, statusItem != nil {
                removeStatusItem()
                configuration.onVisibilityChange?(false)
            }
            guard needsVisibilityUpdate else { return }
        }
    }

    private func addStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        SymbolCache.shared.prewarm(configuration.prewarmSymbols)
        let icon = configuration.icon()
        SymbolCache.shared.prewarm([icon.symbol, icon.fallbackSymbol].compactMap { $0 })

        let menu = NSMenu()
        /// AppKit's automatic enabling asks the responder chain to validate every item; with
        /// targets wired explicitly here, that only produces spuriously grayed-out rows.
        menu.autoenablesItems = false
        menu.delegate = self
        self.menu = menu

        item.menu = menu
        applyIcon(icon)
        startObserving()
        watchSecondaryClicks()
        log("\(configuration.appName) status item installed.")
    }

    /// Takes the item out of the menu bar. Custom views are kept for its return.
    private func removeStatusItem() {
        guard let item = statusItem else { return }
        statusItem = nil
        isObserving = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        menu?.removeAllItems()
        menu?.delegate = nil
        menu = nil
        handlers.removeAll()
        submenuBuilders.removeAll()
        NSStatusBar.system.removeStatusItem(item)
        log("\(configuration.appName) status item removed.")
    }

    /// An item with a menu gets no action, so its clicks are watched for. A local monitor only hears
    /// this app's events, and the only status bar windows it has are its item's: one on each display.
    private func watchSecondaryClicks() {
        guard let onSecondaryClick = configuration.onSecondaryClick else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            let isSecondary = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
            guard isSecondary, let window = event.window,
                  NSStringFromClass(type(of: window)).contains("StatusBarWindow") else { return event }
            return onSecondaryClick() ? nil : event
        }
    }

    /// Re-reads the icon closure and applies the result. Called automatically on menu open
    /// and whenever an observed property changes.
    public func refreshIcon() {
        applyIcon(configuration.icon())
    }

    // MARK: Icon

    /// The glyph's companion text. Monospaced digits keep a changing number from
    /// shifting the item's width, and the baseline is lowered so the text sits
    /// vertically centered beside the glyph.
    private func applyLabel(_ label: String?, to button: NSStatusBarButton) {
        guard let label, !label.isEmpty else {
            if !button.title.isEmpty { button.title = "" }
            if button.imagePosition != .imageOnly { button.imagePosition = .imageOnly }
            return
        }
        let title = NSAttributedString(string: label, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .baselineOffset: -1.5,
        ])
        if button.imagePosition != .imageLeading { button.imagePosition = .imageLeading }
        if button.attributedTitle != title { button.attributedTitle = title }
    }

    private func applyIcon(_ icon: MenuBarIcon) {
        guard let button = statusItem?.button else { return }

        let resolved = icon.symbol.flatMap { SymbolCache.shared.image($0) }
            ?? icon.fallbackSymbol.flatMap { SymbolCache.shared.image($0) }

        /// Each property is written only when it changes. This runs on every observed
        /// change, and an identical write can still redraw the menu bar item.
        if let resolved {
            let image = SymbolCache.shared.image(resolved, alpha: icon.alpha)
            if button.image !== image { button.image = image }
            applyLabel(icon.label, to: button)
        } else if let fallbackTitle = icon.fallbackTitle {
            /// No glyph resolved — a private-bundle symbol on a system that moved it, or a
            /// system symbol newer than this OS. Text beats an empty status item.
            if button.image != nil { button.image = nil }
            if button.title != fallbackTitle { button.title = fallbackTitle }
        } else if !didWarnAboutMissingGlyph {
            didWarnAboutMissingGlyph = true
            log("No glyph available for the status item.", level: .warning)
        }

        /// The description is set on the BUTTON, not on the image. `SymbolCache` vends one
        /// shared NSImage per configuration — and returns that same instance outright when
        /// alpha is 1.0 — so writing an accessibility description into the image would
        /// stamp this status item's wording onto every other use of that glyph, including
        /// glyphs rendered inside menu item titles.
        let label = icon.accessibilityDescription ?? configuration.appName
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
        let toolTip = icon.toolTip ?? icon.accessibilityDescription
        if button.toolTip != toolTip { button.toolTip = toolTip }
    }

    // MARK: Observation

    /// Watches the properties read by `configuration.observing` and refreshes the icon when
    /// any of them changes.
    ///
    /// `withObservationTracking` fires its `onChange` exactly once, so it is re-armed after
    /// every change. `onChange` runs while the property is mid-write, so the refresh and the
    /// re-arm are deferred to a main-actor task, which reads settled values. The task holds
    /// the controller weakly and stops once teardown clears `isObserving`, so nothing waits
    /// on a controller that is gone.
    private func startObserving() {
        guard configuration.observing != nil else { return }
        isObserving = true
        observe()
    }

    private func observe() {
        guard isObserving, let observing = configuration.observing else { return }
        withObservationTracking {
            observing()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isObserving else { return }
                self.refreshIcon()
                self.observe()
            }
        }
    }

    // MARK: Building

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        handlers.removeAll(keepingCapacity: true)
        submenuBuilders.removeAll(keepingCapacity: true)

        for element in configuration.elements() {
            menu.addItem(makeItem(for: element))
        }
    }

    private func makeItem(for element: MenuElement) -> NSMenuItem {
        switch element {
        case .separator:
            return .separator()

        case .header(let title):
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.font: NSFont.menuFont(ofSize: 0),
                             .foregroundColor: NSColor.secondaryLabelColor])
            return item

        case .info(let spec):
            let item = NSMenuItem(title: spec.text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.attributedTitle = attributedTitle(
                spec.text, symbolName: spec.symbolName, placement: spec.glyphPlacement,
                color: spec.color ?? .secondaryLabelColor,
                indent: spec.indent, font: spec.font)
            /// A menu item carrying only an attributed title is still read out by its
            /// `title`, which the indent and glyph do not reach — so it stays the plain text.
            return item

        case .action(let spec):
            let item = NSMenuItem(title: spec.title,
                                  action: #selector(performItemAction(_:)),
                                  keyEquivalent: spec.key)
            item.target = self
            item.isEnabled = spec.isEnabled
            if let modifiers = spec.modifiers { item.keyEquivalentModifierMask = modifiers }
            if spec.symbolName != nil || spec.glyphColor != nil {
                item.attributedTitle = attributedTitle(spec.title,
                                                       symbolName: spec.symbolName,
                                                       placement: spec.glyphPlacement,
                                                       color: spec.glyphColor)
            }
            if let leading = spec.leadingSymbolName {
                item.image = SymbolCache.shared.image(.menuItem(leading))
            }
            bind(item, id: spec.id, handler: spec.handler)
            return item

        case .toggle(let spec):
            let item = NSMenuItem(title: spec.title,
                                  action: #selector(performItemAction(_:)),
                                  keyEquivalent: spec.key)
            item.target = self
            item.isEnabled = spec.isEnabled
            if let modifiers = spec.modifiers { item.keyEquivalentModifierMask = modifiers }
            if spec.symbolName != nil {
                item.attributedTitle = attributedTitle(spec.title,
                                                       symbolName: spec.symbolName,
                                                       placement: spec.glyphPlacement,
                                                       color: nil)
            }
            item.state = spec.isOn() ? .on : .off
            bind(item, id: spec.id) { [weak self, weak item] in
                let newValue = !spec.isOn()
                /// `willChange` returning false vetoes the write — the permission-gate shape.
                /// The item's state is left untouched, so the row visibly does not move.
                if let willChange = spec.willChange, !willChange(newValue) { return }
                spec.setOn(newValue)
                item?.state = newValue ? .on : .off
                self?.log("\(spec.title) -> \(newValue)")
            }
            return item

        case .submenu(let spec):
            let item = NSMenuItem(title: spec.title, action: nil, keyEquivalent: "")
            item.isEnabled = spec.isEnabled
            let submenu = NSMenu(title: spec.title)
            submenu.autoenablesItems = false
            submenu.delegate = self
            /// The id is stamped on the submenu itself, so `menuNeedsUpdate` — which is
            /// handed only the `NSMenu` — can find the matching builder.
            submenu.identifier = NSUserInterfaceItemIdentifier(spec.id)
            item.submenu = submenu
            submenuBuilders[spec.id] = spec.elements
            return item

        case .custom(let spec):
            let item = NSMenuItem()
            item.isEnabled = spec.isEnabled
            /// Created once per id and reused, so a live view stays a single long-lived
            /// object updated in place rather than rebuilt on every open.
            let view = customViews[spec.id] ?? {
                let made = spec.make()
                customViews[spec.id] = made
                return made
            }()
            spec.update?(view)
            item.view = view
            return item
        }
    }

    private func bind(_ item: NSMenuItem, id: String, handler: @escaping () -> Void) {
        item.representedObject = id
        handlers[id] = handler
    }

    @objc private func performItemAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let handler = handlers[id] else { return }
        handler()
    }

    // MARK: Attributed Titles

    /// A title with an optional SF Symbol rendered inline ahead of it, and an optional
    /// color applied to both.
    ///
    /// Cached by title + symbol + color: the attachment construction and symbol layout
    /// would otherwise be repeated on every menu open for a fixed handful of rows.
    private func attributedTitle(_ text: String, symbolName: String?,
                                 placement: MenuGlyphPlacement = .leading,
                                 color: NSColor?, indent: CGFloat = 0,
                                 font explicitFont: NSFont? = nil) -> NSAttributedString {
        let cacheKey = """
            \(text)|\(symbolName ?? "")|\(placement)|\(color?.description ?? "")|\(indent)|\
            \(explicitFont?.fontName ?? "")|\(explicitFont?.pointSize ?? 0)
            """ as NSString
        if let cached = titleCache.object(forKey: cacheKey) { return cached }

        let font = explicitFont ?? NSFont.menuFont(ofSize: 0)
        let line = NSMutableAttributedString()

        /// The glyph run, or nil when there is no symbol or it does not resolve on this OS.
        func glyphRun() -> NSAttributedString? {
            guard let symbolName,
                  let glyph = SymbolCache.shared.image(
                    SymbolSpec(name: symbolName, pointSize: font.pointSize, weight: .regular))
            else { return nil }
            let attachment = NSTextAttachment()
            attachment.image = glyph
            let size = glyph.size
            /// Centered on the cap height rather than the baseline, so the glyph sits level
            /// with the text instead of hanging below it.
            attachment.bounds = CGRect(x: 0, y: (font.capHeight - size.height) / 2,
                                       width: size.width, height: size.height)
            let run = NSMutableAttributedString(attachment: attachment)
            if let color {
                run.addAttribute(.foregroundColor, value: color,
                                 range: NSRange(location: 0, length: run.length))
            }
            return run
        }

        let glyph = glyphRun()
        if placement == .leading, let glyph {
            line.append(glyph)
            line.append(NSAttributedString(string: " "))
        }

        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let color { attributes[.foregroundColor] = color }
        if indent > 0 {
            /// A head indent rather than leading spaces: exact, and it applies to a wrapped
            /// or truncated second line too.
            let paragraph = NSMutableParagraphStyle()
            paragraph.firstLineHeadIndent = indent
            paragraph.headIndent = indent
            paragraph.lineBreakMode = .byTruncatingTail
            attributes[.paragraphStyle] = paragraph
        }
        line.append(NSAttributedString(string: text, attributes: attributes))

        if placement == .trailing, let glyph {
            line.append(NSAttributedString(string: " "))
            line.append(glyph)
        }

        titleCache.setObject(line, forKey: cacheKey)
        return line
    }

    // MARK: NSMenuDelegate

    /// Populates the root menu, and each submenu the first time it is expanded.
    ///
    /// The root menu is built HERE rather than in `menuWillOpen(_:)`. AppKit calls
    /// `menuNeedsUpdate(_:)` as the designated population point and computes the menu's
    /// geometry from what the delegate leaves behind; `menuWillOpen(_:)` runs afterwards,
    /// which is fine for adjusting an already-populated menu but is late to fill an empty one.
    ///
    /// `willOpen` therefore runs here too, immediately before the elements closure, so a
    /// side effect the app performs on open (re-enforcing a permission state, re-resolving
    /// a value that goes stale between opens) is reflected by the rows this build produces.
    ///
    /// For a submenu the `isEmpty` guard means one already built during this menu session
    /// is not rebuilt on re-expansion; the root rebuild discards it, so the next time the
    /// menu opens it starts fresh.
    public func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === self.menu {
            configuration.willOpen?()
            refreshIcon()
            rebuild(menu)
            return
        }
        guard menu.items.isEmpty,
              let id = menu.identifier?.rawValue,
              let builder = submenuBuilders[id] else { return }
        for element in builder() {
            menu.addItem(makeItem(for: element))
        }
    }

    // MARK: Teardown

    /// Synchronous teardown for `applicationWillTerminate`. Removes the status item so the
    /// menu bar does not hold a stale slot while the process unwinds.
    public func prepareForTerminationSynchronously() {
        isInstalled = false
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        removeStatusItem()
        customViews.removeAll()
        log("\(configuration.appName) menu controller torn down.")
    }
}

// MARK: - ━━━━━━━━━━ 3. PageCommands ━━━━━━━━━━
///
/// The View menu of an app with a sidebar of pages (WindowKit's `SidebarSplitView`): an item for each
/// page, numbered, then Show or Hide Sidebar.
///
///   .commands {
///       PageCommands(pages: Page.allCases, title: \.title, isSidebarVisible: $model.sidebarVisible) { page, openWindow in
///           dock.openWindowAction = { openWindow(id: $0) }
///           model.show(page)
///       }
///       CommandGroup(replacing: .appSettings) {
///           OpenWindowButton("Settings…") { openWindow in … }.keyboardShortcut(",")
///       }
///       EmptyCommandGroup(.newItem)
///   }

/// Owns the `.sidebar` slot, and with it SwiftUI's own sidebar item, whose ⌃⌘S this one's ⌥⌘S
/// takes over from.
struct PageCommands<Page: Hashable>: Commands {
    let pages: [Page]
    let title: (Page) -> String
    /// False for a page that is opened another way (Settings, with ⌘,). It keeps its number, so the
    /// others' don't move.
    var hasShortcut: (Page) -> Bool
    @Binding var isSidebarVisible: Bool
    let open: @MainActor (Page, OpenWindowAction) -> Void

    init(pages: [Page], title: @escaping (Page) -> String, hasShortcut: @escaping (Page) -> Bool = { _ in true },
         isSidebarVisible: Binding<Bool>, open: @escaping @MainActor (Page, OpenWindowAction) -> Void) {
        self.pages = pages
        self.title = title
        self.hasShortcut = hasShortcut
        _isSidebarVisible = isSidebarVisible
        self.open = open
    }

    var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                OpenWindowButton(title(page)) { open(page, $0) }
                    .keyboardShortcut(hasShortcut(page) ? Self.shortcut(index) : nil)
            }
            Divider()
            SidebarButton(isVisible: $isSidebarVisible)
                .keyboardShortcut("s", modifiers: [.command, .option])
        }
    }

    /// ⌘1 to ⌘9 and ⌘0, then the same with Option in place of Command; none past the twentieth.
    static func shortcut(_ index: Int) -> KeyboardShortcut? {
        guard index < 20 else { return nil }
        return KeyboardShortcut(KeyEquivalent(Character(String((index + 1) % 10))), modifiers: index < 10 ? .command : .option)
    }

    /// A view of its own, so that only its title follows the sidebar, not the whole menu bar.
    private struct SidebarButton: View {
        @Binding var isVisible: Bool

        var body: some View {
            Button(isVisible ? "Hide Sidebar" : "Show Sidebar") { withAnimation { isVisible.toggle() } }
        }
    }
}

/// A menu item that can open windows, whether or not the app has ever shown one: a view of the menu
/// has SwiftUI's `openWindow` when no other view does.
struct OpenWindowButton: View {
    let title: String
    let action: @MainActor (OpenWindowAction) -> Void
    @Environment(\.openWindow) private var openWindow

    init(_ title: String, action: @escaping @MainActor (OpenWindowAction) -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View { Button(title) { action(openWindow) } }
}

// MARK: - ━━━━━━━━━━ 4. ActionMenuItem ━━━━━━━━━━
///
///   menu.addItem(ActionMenuItem("Show in Finder", key: "r") { reveal(file) })
///
/// A menu item that carries what it does, for a menu that acts on whatever was clicked, known only
/// as it is built. The item is its own target, and its menu owns it, so the closure lives as long
/// as the menu.

@MainActor
final class ActionMenuItem: NSMenuItem, NSMenuItemValidation {
    private let handler: @MainActor () -> Void
    private let isAvailable: Bool

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, symbol: String? = nil,
         isOn: Bool = false, isEnabled: Bool = true, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        isAvailable = isEnabled
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        target = self
        state = isOn ? .on : .off
        self.isEnabled = isEnabled
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func invoke() { handler() }

    /// A menu that enables its items by itself asks each one's target.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { isAvailable }
}
