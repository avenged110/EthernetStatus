// MARK: - ControlKit.swift
// Copyright © 2026 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
/// Everything an app puts INSIDE a window: settings rows and tables, an NSScrollView-backed
/// scroll view, the edge every boxed surface wears, the path bar, glyph badges, and
/// reorderable list tables.
///
/// STANDARDIZED CONTROLS — one file, in every project. Per-app constants are defaulted
/// parameters; an app hooks in from its own code and never edits this file.
///
/// CONTENTS
/// ────────
///   1. SettingsRows     — `SettingsPage`, `SettingsRow`, `SettingsSection`, `SettingsTable`,
///                         `SettingsDescribedToggle`, `SettingsLoggingSection`,
///                         `LaunchAtLoginToggle` and the rest of a settings tab's content.
///   2. AppKitScrollView — an NSScrollView-backed replacement for SwiftUI's ScrollView, and
///                         `CoastingScrollStopper`, for any NSScrollView.
///   3. FieldEdge        — `FieldEdgeStyle`, `.fieldEdgeChrome(...)` and `FieldEdgeLayers`: the
///                         rounded plate, fading outline and soft shadow of a boxed surface.
///   4. PathBar          — `PathBarView`, `PathBarChrome` and the `.toolTip(_:)` modifier.
///   5. GlyphBadge       — `GlyphBadge`, `SymbolBadge` (animated) and `GlyphBadgeView` (AppKit):
///                         a filled, shadowed circle with a shadowed glyph centered on it.
///   6. ListTables       — `ListTableKit.InlineList` and `ListTableKit.PopoverList`: reorderable
///                         list tables for SwiftUI forms, drawn in AppKit.
///   7. Steppers         — `ValueStepper`, a number with its unit beside its arrows, and the
///                         `StepperArrows` and `.stepperChrome()` for a field of several.
///   8. TextFields       — `FilteredTextField` and its `TextInputFilter`: a field that silently refuses
///                         what it can't hold.
///   9. Pickers          — `MenuPicker`, `PopUpButton` and `SegmentedControl`.
///  10. SearchField      — `FilterField`, a search field anywhere in a window.
///  11. TextBox          — `TextBox`, a multi-line text field.
///  12. Buttons          — `CopyButton` and `HelpButton`.
///  13. EmbeddedList     — `EmbeddedList` and `ListBar`: a list in an outlined box, with "+" and "−" along
///                         its bottom, or without.
///  14. Placeholder      — `Placeholder`, what shows while there is nothing else to.
///  15. FileDrop         — `FileDropView`, a drop target for files.
///  16. StatusLevel      — how something stands, for a `SymbolBadge`.
///
/// Each section opens with its own documentation. To jump to one, search for "━ 3." (its number).
///
/// Needs DebugLogKit (`Loggable`, `Logger`) and UtilityKit (`LogFileMonitor`, `LoginItemManager`),
/// both for section 1.

import AppKit
import SwiftUI

// MARK: - ━━━━━━━━━━ 1. SettingsRows ━━━━━━━━━━
///
/// The content of a settings tab. The window around it is WindowKit's
/// `SettingsWindowController`; nothing here depends on that window, so the rows work as well in
/// a sheet, or in a window an app builds itself.
///
/// `SettingsPage`, `SettingsRow` and `SettingsControlStrip` share the 19 pt
/// `SettingsMetrics.checkboxTitleInset`, so control-less rows line up with checkbox rows.
///
/// TWO ROW STYLES
/// ──────────────
/// The same rows draw in either of two styles, chosen by where they are put:
///
///   • Plain (the default): checkboxes lead their titles, captions sit beneath, and a
///     control-less title is inset to line up with them — Film Tracker's Settings sheet.
///   • Table: inside a `SettingsSection` (or a bare `SettingsTable`), each row is a cell of
///     a grouped table — title and optional caption leading, the row's control (its
///     checkbox included) trailing, a divider between cells — CalShare's Settings.
///
///     SettingsPage(spacing: SettingsMetrics.tableSectionSpacing,
///                  padding: SettingsMetrics.tablePagePadding) {
///         SettingsSection("General", footer: "Shown beneath the table.") {
///             LaunchAtLoginToggle()
///             SettingsDescribedToggle("Play sounds", isOn: $sounds)
///             SettingsRow("Refresh every") { Picker(…) { … }.labelsHidden().fixedSize() }
///             SettingsControlStrip { Button("Reset") { … } }   // trailing buttons
///         }
///         SettingsSection("Troubleshooting") {
///             SettingsLoggingSection(loggingEnabledKey: …)       // two cells
///         }
///     }
///
/// `SettingsSection` sets `\.settingsRowStyle` to `.table` for its rows; set it yourself to
/// draw a row in either style anywhere. The table's measurements and chrome are a
/// `SettingsTableStyle`, set with `.settingsTableStyle(_:)`.

// MARK: - Debug Logging Section

/// The Debug Logging block: a toggle, an explanatory caption, and Reveal/Clear buttons
/// gated on the log file's existence by its own `LogFileMonitor`. Clear asks for
/// confirmation first — the log is the one record of what the app did, and there is no
/// undo — so the button arms an alert rather than clearing outright.
///
/// Drop it into a tab body:
///
///     SettingsLoggingSection(loggingEnabledKey: Preferences.loggingEnabledKey) { enabled in
///         Preferences.loggingEnabled = enabled
///     }
@MainActor
public struct SettingsLoggingSection: View, Loggable {
    public nonisolated static let logTag = "[SettingsLogging]"

    private let title: String
    private let caption: String
    private let onChange: ((Bool) -> Void)?

    @AppStorage private var loggingEnabled: Bool
    @State private var monitor = LogFileMonitor()
    @State private var showClearLogAlert = false

    /// `loggingEnabledKey` must be the same UserDefaults key the project's `Preferences`
    /// uses, so the toggle and the logger's own predicate read one value.
    ///
    /// `onChange` receives the new value and runs BEFORE the logger is torn down, for the
    /// project's own side effects (posting a preferences-changed notification, reconciling
    /// a menu). The shutdown/forced-log handling below is done for you.
    ///
    /// `store` must likewise be the suite the project's `Preferences` reads (a project that
    /// redirects its defaults, as a debug sandbox does, passes that suite here); `.standard`
    /// otherwise.
    public init(loggingEnabledKey: String,
                store: UserDefaults = .standard,
                title: String = "Debug Logging",
                caption: String = "Messages are buffered before being written to disk every ten seconds.",
                onChange: ((Bool) -> Void)? = nil) {
        self._loggingEnabled = AppStorage(wrappedValue: false, loggingEnabledKey, store: store)
        self.title = title
        self.caption = caption
        self.onChange = onChange
    }

    @Environment(\.settingsRowStyle) private var rowStyle

    public var body: some View {
        switch rowStyle {
        case .plain: behavior(plainBody)
        case .table: tableBody
        }
    }

    /// Two cells: the checkbox, then the buttons at the trailing edge. The behavior rides on
    /// the first, so each cell stays a separate subview of the table.
    @ViewBuilder
    private var tableBody: some View {
        behavior(SettingsRow(title, description: caption, leading: .checkbox($loggingEnabled)))
        SettingsControlStrip {
            revealButton
            // Its ellipsis is the confirmation it asks for.
            Button("Clear Log…") { showClearLogAlert = true }
                .disabled(!monitor.logFileExists)
        }
    }

    private var revealButton: some View {
        Button("Reveal Log in Finder") {
            let url = Logger.safeLogFileURL
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
                Self.log("Reveal log triggered.")
            }
        }
        .disabled(!monitor.logFileExists)
    }

    private var plainBody: some View {
        Toggle(isOn: $loggingEnabled) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(caption)
                    .font(.system(size: NSFont.smallSystemFontSize))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    revealButton

                    Button("Clear Log") { showClearLogAlert = true }
                    .disabled(!monitor.logFileExists)

                    Spacer()
                }
                .padding(.top, 8)
            }
        }
    }

    /// What the checkbox does, the monitor that gates the buttons, and Clear's alert.
    private func behavior(_ content: some View) -> some View {
        content
        .onChange(of: loggingEnabled) { oldValue, newValue in
            /// Compared against `oldValue`, NOT the preference: `@AppStorage` commits the
            /// new value before this closure runs, so the preference always equals
            /// `newValue` and a guard against it would suppress the body every time.
            guard newValue != oldValue else { return }
            onChange?(newValue)

            if newValue {
                /// The file now, not at the first flush up to `flushInterval` later, so
                /// Reveal and Clear enable as soon as logging does.
                Logger.prepareLogDirectory()
                monitor.refresh()
                Self.log("Logging toggled -> true")
            } else {
                /// `@AppStorage` has already committed `false`, so an ordinary log would be
                /// dropped and nothing would record why the log goes silent. `logForced` is
                /// the bypass for that one line; `shutdownLogging()` flushes it to disk.
                Logger.logForced("Logging toggled -> false", cName: Self.logTag)
                Logger.shutdownLogging()
            }
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
        .alert("Clear Log File?", isPresented: $showClearLogAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { clearLog() }
        } message: {
            Text("The current contents of the debug log file will be permanently erased. This action cannot be undone.")
        }
    }

    private func clearLog() {
        /// `Logger.clearLog()` rather than writing empty Data at the file: it drains the
        /// pipe and the disk writer first, so the clear cannot land in the middle of an
        /// in-flight append.
        Task {
            let cleared = await Logger.clearLog()
            monitor.refresh()
            Self.log(cleared ? "Log file cleared by user."
                             : "ERROR: Failed to clear log file.",
                     level: cleared ? .info : .error)
        }
    }
}

// MARK: - Launch At Login Toggle

/// The launch-at-login checkbox, kept in sync with the live system state.
///
/// Re-queried on appear and whenever the app regains focus, because the user can change
/// Login Items in System Settings while this window is open. The delay after toggling is
/// because `SMAppService.status` does not reflect a register/unregister immediately.
///
/// Only a click registers or unregisters, through the binding's setter. Re-syncing the
/// checkbox from the system must not, so this does not react to `onChange(of: isOn)`:
/// with the item awaiting approval (`.requiresApproval`, which reads as off), a re-sync to
/// off would unregister it, removing the very entry the user is meant to approve in System
/// Settings — on the check right after enabling, or on returning from System Settings.
@MainActor
public struct LaunchAtLoginToggle: View, Loggable {
    public nonisolated static let logTag = "[LaunchAtLogin]"

    private let title: String
    /// Nil until the first appearance. Not asked for in the initial value, which SwiftUI works out
    /// at every update of whatever contains this: the question goes to a system service, and the
    /// main thread waits a millisecond or more for the answer.
    @State private var isOn: Bool?

    public init(title: String = "Launch at login") {
        self.title = title
    }

    @Environment(\.settingsRowStyle) private var rowStyle

    public var body: some View {
        let current = isOn ?? LoginItemManager.isEnabled
        let binding = Binding(
            get: { current },
            set: { newValue in
                isOn = newValue
                LoginItemManager.setEnabled(newValue)
                Self.log("Launch at Login toggled -> \(newValue)")
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    isOn = LoginItemManager.isEnabled
                }
            })
        Group {
            switch rowStyle {
            case .plain: Toggle(title, isOn: binding)
            case .table: SettingsRow(title, leading: .checkbox(binding))
            }
        }
            .onAppear { isOn = LoginItemManager.isEnabled }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification)
            ) { _ in
                isOn = LoginItemManager.isEnabled
            }
    }
}

// MARK: - Settings Row Factory
///
/// Nearly every Settings row across these apps is the same shape: a title, an optional
/// secondary caption, and sometimes a trailing control on the title line or a strip of
/// buttons beneath it. Some rows are headed by their own checkbox; the rest have to be
/// pushed right by the width of a checkbox-plus-gap so every title lands on one vertical
/// line and the tab reads as a single column.
///
/// `SettingsMetrics.checkboxTitleInset` is that offset (19 pt). `SettingsRow` builds the
/// shared shape and applies the inset for the control-less rows; `SettingsPage` is the
/// outer stack that holds the rows. The genuine outliers stay hand-built — reach for
/// `.settingsCheckboxTitleAligned()` on those so they still line up.

/// Shared layout values for a Settings tab, so every app's rows agree on one grid.
public enum SettingsMetrics {

    /// The leading inset that lines a control-less row's title up with the titles of rows
    /// headed by a checkbox. macOS draws a checkbox roughly 13 pt wide followed by a ~6 pt
    /// gap before its label; 19 pt is that combined width. A row that has its own checkbox
    /// must NOT take this inset — the checkbox already occupies the column.
    public static let checkboxTitleInset: CGFloat = 19

    /// The leading inset for a row that is a genuine child of the row above it — most
    /// often a checkbox whose meaning depends on a parent checkbox being on. Unlike
    /// `checkboxTitleInset`, this is a visible step in from the grid, not a correction
    /// that keeps titles on one line; a child row that has its own checkbox takes this
    /// inset in full.
    public static let childRowInset: CGFloat = 40

    /// Vertical gap between rows in a tab's outer stack.
    public static let sectionSpacing: CGFloat = 16

    /// Vertical gap between a row's title, its caption, and its accessory strip.
    public static let rowContentSpacing: CGFloat = 4

    /// Horizontal gap between the title and a trailing control on the title line.
    public static let titleControlSpacing: CGFloat = 6

    /// Horizontal gap between buttons in a row's accessory strip.
    public static let controlSpacing: CGFloat = 12

    /// In a table cell: the least gap between the title and the trailing control, and
    /// between the trailing buttons of a `SettingsControlStrip`.
    public static let tableControlSpacing: CGFloat = 12
    public static let tableButtonSpacing: CGFloat = 8

    /// How far a table cell's trailing control is drawn below the center it is laid out on.
    /// Measured, a push button or pop-up sits within a quarter point of its cell's center, but
    /// its bezel's shading makes it read as high; this point down makes it read as centered.
    /// Drawn only (an offset), so the cell's height and its title's place don't change.
    public static let trailingControlDrop: CGFloat = 1

    /// Padding from the row's caption down to its accessory strip.
    public static let accessoryTopPadding: CGFloat = 8

    /// A tab's edge padding. Kept in step with `SettingsWindowConfiguration.defaultEdgePadding`
    /// by hand — a stored reference to it cannot be nonisolated, and these values are read
    /// from nonisolated default-argument positions.
    public static let edgePadding: CGFloat = 18

    /// Vertical gap between the sections of a table-style page.
    public static let tableSectionSpacing: CGFloat = 20

    /// A table-style page's edge padding.
    public static let tablePagePadding: CGFloat = 24
}

public extension View {
    /// Insets the view so its leading edge lines up with the titles of checkbox-headed
    /// `SettingsRow`s. For the custom rows the factory does not cover.
    func settingsCheckboxTitleAligned(_ inset: CGFloat = SettingsMetrics.checkboxTitleInset)
    -> some View {
        padding(.leading, inset)
    }

    /// Insets the view by `SettingsMetrics.childRowInset` so it reads as a child of the
    /// row above it. For dependent checkbox rows and other hand-built sub-rows.
    func settingsChildRowInset(_ inset: CGFloat = SettingsMetrics.childRowInset)
    -> some View {
        padding(.leading, inset)
    }
}

/// One Settings row: a title, an optional caption, an optional trailing control on the
/// title line, and an optional accessory strip (usually buttons) beneath.
///
///     // A plain row — inset so its title aligns with the checkbox rows below.
///     SettingsRow("Notes are read and written as .txt files directly in this folder.")
///
///     // A checkbox row — no inset; the checkbox fills the alignment column.
///     SettingsRow("Always use a light background for notes",
///                 leading: .checkbox($preferLightBody))
///
///     // A plain row with a trailing picker and a caption.
///     SettingsRow("Frequency axis scale:",
///                 description: "Force a consistent scale, or let the app decide.") {
///         Picker("", selection: $clamp) { /* … */ }.labelsHidden().frame(width: 120)
///     }
///
/// The `inset` is a parameter, defaulted to `SettingsMetrics.checkboxTitleInset`, so a
/// project that needs a different grid can pass its own without abandoning the factory.
@MainActor
public struct SettingsRow<Trailing: View, Accessory: View>: View {

    /// What sits at the row's leading edge.
    public enum Leading {
        /// The row is headed by its own checkbox, bound to `isOn`. Takes no inset.
        case checkbox(Binding<Bool>)
        /// No control: the title is inset by `inset` so it aligns with the checkbox rows.
        case aligned
        /// No control and no inset — flush to the leading edge, for a row that means to
        /// break the grid.
        case flush
    }

    private let title: String
    private let description: String?
    private let leading: Leading
    private let isEnabled: Bool
    private let inset: CGFloat
    /// Not `public`, as `HelpText` isn't: set with `help(_:)`.
    var helpText: HelpText?
    private let trailing: () -> Trailing
    private let accessory: () -> Accessory

    public init(_ title: String,
                description: String? = nil,
                leading: Leading = .aligned,
                isEnabled: Bool = true,
                inset: CGFloat = SettingsMetrics.checkboxTitleInset,
                @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
                @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }) {
        self.title = title
        self.description = description
        self.leading = leading
        self.isEnabled = isEnabled
        self.inset = inset
        self.trailing = trailing
        self.accessory = accessory
    }

    @Environment(\.settingsRowStyle) private var rowStyle

    public var body: some View {
        switch rowStyle {
        case .plain: plainBody
        case .table: tableBody
        }
    }

    /// The table cell: title and caption leading, the control (a checkbox included)
    /// trailing, and any accessory beneath. `inset` has no column to line up with here.
    private var tableBody: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.rowContentSpacing) {
            HStack(alignment: description == nil ? .firstTextBaseline : .center,
                   spacing: SettingsMetrics.tableControlSpacing) {
                SettingsRowLabel(title, description: description)
                if let helpText { HelpButton(helpText).controlSize(.small) }
                Spacer(minLength: SettingsMetrics.tableControlSpacing)
                trailing().settingsTrailingControl()
                if let checkbox {
                    Toggle(title, isOn: checkbox).labelsHidden().settingsTrailingControl()
                }
            }
            accessory()
        }
        .disabled(!isEnabled)
    }

    private var checkbox: Binding<Bool>? {
        if case .checkbox(let isOn) = leading { return isOn }
        return nil
    }

    @ViewBuilder
    private var plainBody: some View {
        switch leading {
        case .checkbox(let isOn):
            Toggle(isOn: isOn) { label }
                .disabled(!isEnabled)
        case .aligned:
            label
                .padding(.leading, inset)
                .disabled(!isEnabled)
        case .flush:
            label
                .disabled(!isEnabled)
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.rowContentSpacing) {
            /// An `EmptyView` trailing contributes no size and no spacing, so the common
            /// no-trailing-control row still reads as a bare title.
            HStack(alignment: .firstTextBaseline,
                   spacing: SettingsMetrics.titleControlSpacing) {
                Text(title)
                if let helpText { HelpButton(helpText).controlSize(.small) }
                trailing()
            }

            if let description {
                Text(description)
                    .font(.system(size: NSFont.smallSystemFontSize))
                    .foregroundStyle(isEnabled ? AnyShapeStyle(.secondary)
                                               : AnyShapeStyle(.quaternary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            accessory()
        }
    }
}

extension SettingsRow {
    /// Puts a help button beside the row's title.
    func help(_ text: HelpText) -> SettingsRow {
        var row = self
        row.helpText = text
        return row
    }
}

/// A horizontal strip of buttons for a `SettingsRow`'s `accessory`, spaced by
/// `SettingsMetrics.controlSpacing`, trailing `Spacer`, and offset down from the caption.
///
///     SettingsRow("Debug logging", description: "…", leading: .checkbox($enabled)) {
///     } accessory: {
///         SettingsControlStrip {
///             Button("Reveal Log in Finder") { … }
///             Button("Clear Log") { … }
///         }
///     }
@MainActor
public struct SettingsControlStrip<Content: View>: View {
    private let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    @Environment(\.settingsRowStyle) private var rowStyle

    /// Plain: leading, under the caption above. Table: a cell of its own, the buttons at
    /// its trailing edge.
    public var body: some View {
        switch rowStyle {
        case .plain:
            HStack(spacing: SettingsMetrics.controlSpacing) {
                content()
                Spacer()
            }
            .padding(.top, SettingsMetrics.accessoryTopPadding)
        case .table:
            HStack(spacing: SettingsMetrics.tableButtonSpacing) {
                Spacer()
                content()
            }
            .settingsTrailingControl()
        }
    }
}

/// The outer stack of a Settings tab: leading-aligned, `sectionSpacing` between children,
/// `edgePadding` on every side. Put `SettingsRow`s and `Divider()`s inside.
@MainActor
public struct SettingsPage<Content: View>: View {
    private let spacing: CGFloat
    private let padding: CGFloat
    private let content: () -> Content

    public init(spacing: CGFloat = SettingsMetrics.sectionSpacing,
                padding: CGFloat = SettingsMetrics.edgePadding,
                @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.padding = padding
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content()
        }
        .padding(padding)
    }
}

// MARK: - Described Toggle

/// A checkbox with an optional secondary description beneath it (in a table, beside it).
/// Passing `isEnabled: false` dims the caption along with the control, for a row that
/// depends on another setting.
///
/// A thin preset over `SettingsRow(_:description:leading:isEnabled:)` — kept as its own
/// name because call sites already read well.
@MainActor
public struct SettingsDescribedToggle: View {
    private let title: String
    private let description: String?
    private let isEnabled: Bool
    @Binding private var isOn: Bool

    public init(_ title: String, description: String? = nil,
                isOn: Binding<Bool>, isEnabled: Bool = true) {
        self.title = title
        self.description = description
        self._isOn = isOn
        self.isEnabled = isEnabled
    }

    public var body: some View {
        SettingsRow(title,
                    description: description,
                    leading: .checkbox($isOn),
                    isEnabled: isEnabled)
    }
}
// MARK: - Table Style
///
/// The second row style (see TWO ROW STYLES at the top of the file): titled sections, each a
/// grouped table of cells. `SettingsSection` is the usual entry point; `SettingsTable` is
/// the bare table, for a grouping without a title. Inside either, every row factory above
/// draws as a cell, and any other view is a cell as it is.
///
/// Measurements and chrome come from the `SettingsTableStyle` in the environment, so a
/// project can match its own cards without forking the views:
///
///     .settingsTableStyle(SettingsTableStyle(cornerRadius: 12))
///     .settingsTableStyle(SettingsTableStyle(chrome: { AnyView($0.myCardChrome()) }))
///
/// A section's title and footer are inset by the cells' own horizontal padding, on both
/// sides, so they start where the cells' titles do and wrap where the cells' content ends.

/// How the row factories draw.
public enum SettingsRowStyle: Sendable {
    /// Checkbox leading its title, caption beneath — a plain settings tab.
    case plain
    /// A grouped table's cell: title and caption leading, control trailing.
    case table
}

/// A grouped table's measurements and chrome.
public struct SettingsTableStyle: Sendable {
    /// Each cell's inset from the table's sides, and the inset of its dividers, the
    /// section's title and its footer.
    public var rowHorizontalPadding: CGFloat
    /// Each cell's inset from the dividers above and below it.
    public var rowVerticalPadding: CGFloat
    /// Between a section's title, its table and its footer.
    public var titleSpacing: CGFloat
    public var titleFont: Font
    public var footerFont: Font
    /// The plain chrome: a filled rounded rectangle with a hairline border.
    public var cornerRadius: CGFloat
    public var fill: Color
    public var border: Color
    public var borderWidth: CGFloat
    /// Replaces the plain chrome, for a project whose cards are drawn its own way. Given the
    /// table's rows, it returns them dressed.
    public var chrome: (@MainActor @Sendable (AnyView) -> AnyView)?

    public init(rowHorizontalPadding: CGFloat = 12,
                rowVerticalPadding: CGFloat = 9,
                titleSpacing: CGFloat = 6,
                titleFont: Font = .headline,
                footerFont: Font = .caption,
                cornerRadius: CGFloat = 10,
                fill: Color = Color(nsColor: .controlBackgroundColor),
                border: Color = Color(nsColor: .separatorColor),
                borderWidth: CGFloat = 1,
                chrome: (@MainActor @Sendable (AnyView) -> AnyView)? = nil) {
        self.rowHorizontalPadding = rowHorizontalPadding
        self.rowVerticalPadding = rowVerticalPadding
        self.titleSpacing = titleSpacing
        self.titleFont = titleFont
        self.footerFont = footerFont
        self.cornerRadius = cornerRadius
        self.fill = fill
        self.border = border
        self.borderWidth = borderWidth
        self.chrome = chrome
    }

    public static let standard = SettingsTableStyle()

    /// The tables as cards: `FieldEdgeStyle.card`, drawn by Core Animation. A hosted page doesn't
    /// inherit it from the window, so its environment modifier sets it again.
    public static let card = SettingsTableStyle(cornerRadius: FieldEdgeStyle.card.cornerRadius,
                                                chrome: { AnyView($0.layerFieldEdge(.card)) })
}

private struct SettingsRowStyleKey: EnvironmentKey {
    static let defaultValue = SettingsRowStyle.plain
}

private struct SettingsTableStyleKey: EnvironmentKey {
    static let defaultValue = SettingsTableStyle.standard
}

public extension EnvironmentValues {
    /// How the row factories draw. `SettingsTable` sets `.table` for its cells.
    var settingsRowStyle: SettingsRowStyle {
        get { self[SettingsRowStyleKey.self] }
        set { self[SettingsRowStyleKey.self] = newValue }
    }

    var settingsTableStyle: SettingsTableStyle {
        get { self[SettingsTableStyleKey.self] }
        set { self[SettingsTableStyleKey.self] = newValue }
    }
}

public extension View {
    /// Draws a table cell's trailing control `SettingsMetrics.trailingControlDrop` lower, as
    /// `SettingsRow` and `SettingsControlStrip` do. For a cell laid out by hand.
    func settingsTrailingControl() -> some View {
        offset(y: SettingsMetrics.trailingControlDrop)
    }

    /// The measurements and chrome of every `SettingsSection` and `SettingsTable` within.
    func settingsTableStyle(_ style: SettingsTableStyle) -> some View {
        environment(\.settingsTableStyle, style)
    }
}

/// A titled table, the way a grouped Form's sections read, with an optional footer beneath.
@MainActor
public struct SettingsSection<Content: View>: View {
    @Environment(\.settingsTableStyle) private var style
    private let title: String?
    private let detail: String?
    private let footer: String?
    private let content: Content

    /// `detail` is a caption at the end of the title's line, such as a count.
    public init(_ title: String? = nil, detail: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.footer = footer
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: style.titleSpacing) {
            if title != nil || detail != nil {
                HStack(alignment: .firstTextBaseline) {
                    Text(title ?? "")
                        .font(style.titleFont)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Spacer()
                        Text(detail).font(style.footerFont).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, style.rowHorizontalPadding)
            }
            SettingsTable { content }
            if let footer { SettingsSectionFooter(footer) }
        }
    }
}

/// A grouped table: each subview of `content` a cell, with a divider between cells. Its
/// cells draw in the table row style.
@MainActor
public struct SettingsTable<Content: View>: View {
    @Environment(\.settingsTableStyle) private var style
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let rows = VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { cells in
                ForEach(cells) { cell in
                    if cell.id != cells.first?.id {
                        Divider().padding(.horizontal, style.rowHorizontalPadding)
                    }
                    cell
                        .padding(.horizontal, style.rowHorizontalPadding)
                        .padding(.vertical, style.rowVerticalPadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .environment(\.settingsRowStyle, .table)

        if let chrome = style.chrome {
            chrome(AnyView(rows))
        } else {
            let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
            rows
                .background(style.fill, in: shape)
                .overlay(shape.strokeBorder(style.border, lineWidth: style.borderWidth).allowsHitTesting(false))
        }
    }
}

/// A cell's title, and its caption beneath in the footer's style. Both dim with the cell's
/// control. For a cell laid out by hand.
@MainActor
public struct SettingsRowLabel: View {
    @Environment(\.isEnabled) private var isEnabled
    private let title: String
    private let description: String?

    public init(_ title: String, description: String? = nil) {
        self.title = title
        self.description = description
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .foregroundStyle(isEnabled ? AnyShapeStyle(.primary)
                                           : AnyShapeStyle(Color(nsColor: .disabledControlTextColor)))
            if let description {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(isEnabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The note beneath a table, inset to line up with its cells' titles.
@MainActor
public struct SettingsSectionFooter: View {
    @Environment(\.settingsTableStyle) private var style
    private let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .font(style.footerFont)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, style.rowHorizontalPadding)
    }
}

// MARK: - ━━━━━━━━━━ 2. AppKitScrollView ━━━━━━━━━━
///
/// Wiring it up: a thin facade per context that re-injects what the hosted tree needs
/// (an NSHostingView does not inherit the enclosing SwiftUI environment):
///
///   struct PaneScrollView<Content: View>: View {
///       @Environment(AppModel.self) private var model
///       @ViewBuilder let content: Content
///       var body: some View {
///           AppKitScrollView(modifier: PaneEnvironment(model: model)) { content }
///       }
///   }
///
///   AppKitScrollView(modifier: EmptyModifier()) { page }    // nothing to re-inject
///
/// Optional, all off by default: `scrollProxy:` (scroll-to-anchor, viewport tracking,
/// animated-shrink hold), `isActive:` / `activation:` (hit-test gating for tab planes),
/// `onScrollWillStart:`, `contentResetKey:`, `alwaysOverflows:`, and `style:` (the
/// NSScrollView chrome; `.standard` by default).
///
/// Each consumer wraps this view with a thin facade that captures its required
/// environment values and constructs the matching ViewModifier — leaving call sites
/// completely unchanged and keeping context-specific concerns (event-bus
/// broadcasting, environment re-injection) out of the utility layer.
///
/// Architecture
/// ────────────
///   AppKitScrollView<Content, Modifier: ViewModifier>  ← SwiftUI entry point
///     GeometryReader → AppKitScrollNSView               ← NSViewRepresentable
///       NSScrollView
///         AppKitFlippedContainerView (documentView)
///           NSHostingView<AppKitScrollContentWrapper<Content, Modifier>>
///
/// Structural diffing
/// ──────────────────
/// The content wrapper uses two concrete generic parameters (Content + Modifier) so
/// NSHostingView holds a fully typed, stable View value across updateNSView calls,
/// letting SwiftUI diff the hosted subtree incrementally instead of tearing it down
/// on every update. AnyView for either parameter would forfeit this.
///
/// Live-scroll suppression
/// ───────────────────────
/// rootView replacement is deferred during willStartLiveScroll…didEndLiveScroll
/// phases to prevent SwiftUI re-renders from competing with in-flight momentum
/// scroll frames — the primary source of scroll jitter in the SwiftUI ScrollView
/// model. Pending updates flush once the scroll has settled: `kAppKitScrollSettleDelay`
/// after the live-scroll phase ends, unless another scroll begins first. A flush re-measures
/// the whole hosted tree, and deferring it keeps that work out of the gap between two quick
/// gestures in a row.
///
/// Programmatic scrolling
/// ──────────────────────
/// AppKitScrollProxy is a plain (deliberately non-@Observable) reference-type
/// bridge. Consumers that need scroll-to-anchor create one proxy per scroll view, passed to both the scroll view
/// (which wires the implementation) and the content view (which calls scroll(to:)).
/// Anchor y-offsets are reported upward via ScrollAnchorPreferenceKey, stored in
/// the coordinator, and used by scrollToAnchor(_:) to drive the NSScrollView's
/// clip view directly. That preference reader is installed only when a proxy that
/// tracks anchors was supplied (see ScrollAnchorReporter), so consumers that pass
/// none do not pay to collect a key nothing in their tree writes or reads.
/// scrollHandler is (re-)wired from syncCoordinatorState
/// whenever the proxy's identity changes, and cleared in dismantleNSView so a
/// proxy outliving its scroll view never keeps a closure aimed at a torn-down
/// coordinator.
///
/// A proxy made with `tracksViewport` also hears the visible rectangle, on every
/// scroll and resize, and when live scrolls begin and end, through the
/// `viewportHandler` and `liveScrollHandler` its consumer sets — so a long list can mount
/// only the items near the viewport, and change which only when nothing scrolls. Only such a proxy makes the scroll view observe its clip view.
///
/// Content width
/// ─────────────
/// The width proposed to the hosted SwiftUI tree is the GeometryReader's measured
/// width minus Coordinator.contentWidthInset — the gap between the NSScrollView's
/// own width and the clip view's, measured from live AppKit layout (see
/// AppKitFlippedContainerView.onWidthChange). It's 0 under the default overlay
/// scroller style, and equals the legacy scroller's width under "Show scroll bars:
/// Always," where the clip view is genuinely narrower than the GeometryReader's
/// measurement. Without the correction, content in that configuration lays out too
/// wide (clipped along the trailing edge), and text wrapping at the wrong width can
/// measure a document height short of the real one.
///
/// isActive / hit-test isolation
/// ─────────────────────────────
/// When isActive == false, the underlying NSScrollView (a HitTestGatedScrollView;
/// see below) has its hitTest(_:) short-circuited to return nil, removing it and
/// its AppKit subviews from AppKit's hit-test chain without ever setting isHidden
/// — defense in depth alongside any event-shield overlay the consumer adds.
///
/// isHidden is deliberately avoided, even though it also excludes hit testing. Toggling isHidden from true back to
/// false — which happens on every tab activation, not just once — makes AppKit
/// treat the scroll view as newly appearing, triggering its automatic "flash scroll
/// indicators" behavior regardless of whether content actually scrolled. Consumers
/// that reactivate the same scroll view repeatedly (a tab plane, on every tab
/// switch) would flash on every switch instead of only when scrolled content
/// hadn't yet faded. A pure hitTest override sidesteps this: the view is never
/// hidden or re-shown, so nothing looks "newly visible" — only its interactivity toggles.
///
/// The flag can also arrive through an `AppKitScrollActivation` (see below), and the scroll
/// view honors both: it is active only when the parameter AND the activation say so. The
/// activation route exists for cost. A parameter is part of the representable's value, so
/// flipping it rebuilds that value, stamps a new AppKitScrollRevision, and hands the
/// unchanged content to the hosting view again — a full re-measure of the hosted tree on
/// every tab activation. An environment value avoids the revision but is no cheaper: SwiftUI
/// bridges the enclosing environment into a hosted NSHostingView, so a per-tab flag there
/// dirties every environment-reading node of the hosted tree and re-measures it (profiled at
/// about half the cost of a tab switch). The activation is a reference that
/// stays the same object for the scroll view's life, so flipping it changes no SwiftUI value
/// at all: it gates hit-testing directly and flushes anything buffered while inactive.
///
/// onScrollWillStart callback
/// ──────────────────────────
/// An optional callback fired synchronously at the start of every live-scroll
/// phase — to broadcast a notification, say, letting subscribers (e.g. a popover)
/// dismiss themselves before content re-lays out. Kept as a callback, not hard-coded, so the utility
/// stays context-free.
///
/// Scroll view chrome
/// ──────────────────
/// `AppKitScrollStyle` carries the NSScrollView settings applied once, at creation:
/// vertical scroller only, autohiding, no border, no background, vertical elasticity,
/// and no automatic content insets. `.standard` is that set.
///
/// Horizontal swipe recognition (deliberately not in this utility)
/// ───────────────────────────────────────────────────────────────
/// The utility does not subclass the scroll view to override scrollWheel(with:) for horizontal
/// two-finger swipes. That override made scrolling measurably less smooth than a plain
/// NSScrollView. The responsive-scrolling compatibility method such an override would need is an
/// *instance* method on NSClipView, not a class method on NSScrollView, so a class-level
/// declaration would not take effect.
///
/// A consumer that needs swipe recognition installs a standalone NSEvent local monitor
/// instead. A local monitor intercepts events before
/// AppKit's normal dispatch and can consume (return nil) or pass them through (return the
/// event) unchanged; when passed through, AppKit dispatches to the NSScrollView exactly as
/// with no monitor installed. Every consumer of this utility receives a plain NSScrollView
/// from makeNSView, differing only in the hit-test gate.

// MARK: - AppKitScrollProxy

/// Plain reference-type bridge that lets hosted SwiftUI content trigger
/// programmatic scroll-to-anchor operations on the underlying NSScrollView
/// without touching AppKit directly.
///
/// Deliberately NOT `@Observable`. Its single property is pure plumbing — written
/// once by `AppKitScrollNSView` and read only from event callbacks, never from a
/// `View.body`. `@Observable` would buy nothing while costing something real:
/// consumer views hold a proxy as a stored property of a SwiftUI `View` struct, and `@Observable`'s fine-grained tracking
/// opens a subscription for any observable object reachable that way. A plain
/// `final class` is stored and passed by reference identically, works the same
/// inside `@State`, and keeps those subtrees out of the observation graph entirely.
///
/// Usage pattern:
///   1. Create one proxy per scroll-view instance (e.g. `@State private var proxy = AppKitScrollProxy()`).
///   2. Pass it to `AppKitScrollView(scrollProxy: proxy)` — the scroll view wires the implementation.
///   3. Pass it to the content view — the content view calls `proxy.scroll(to: anchorID)`.
///   4. Content views report anchor y-offsets via `ScrollAnchorPreferenceKey`.
@MainActor
final class AppKitScrollProxy {
    /// Whether the hosted tree publishes `ScrollAnchorPreferenceKey` anchors for
    /// `scroll(to:)`. Only then is the preference reader installed (see
    /// `ScrollAnchorReporter`); a proxy used solely for `holdForAnimatedShrink`
    /// passes false and costs the hosted tree nothing.
    let tracksAnchors: Bool

    /// Whether the scroll view reports its visible rectangle to `viewportHandler`. Only then
    /// does it observe the clip view; every other consumer pays nothing for it.
    let tracksViewport: Bool

    init(tracksAnchors: Bool = true, tracksViewport: Bool = false) {
        self.tracksAnchors = tracksAnchors
        self.tracksViewport = tracksViewport
    }

    /// Set by the CONSUMER (unlike the handlers below, which the scroll view wires) when the
    /// proxy `tracksViewport`. Called with the clip view's bounds — the visible rectangle in
    /// document coordinates, top-left origin — whenever the person scrolls or the viewport is
    /// resized, synchronously, so content can respond within the same frame.
    var viewportHandler: (@MainActor (CGRect) -> Void)?

    /// Set by the consumer, alongside `viewportHandler`: true when a live scroll (a
    /// trackpad gesture, its momentum, a scroller drag) begins, false when it ends.
    var liveScrollHandler: (@MainActor (Bool) -> Void)?

    /// Wired and cleared alongside `scrollHandler`; consumers use `requestViewport`.
    var viewportRequestHandler: (@MainActor () -> Void)?

    /// Calls `viewportHandler` now with the current visible rectangle, if the scroll view is
    /// live and laid out — for a consumer that installs its handler after the first report.
    func requestViewport() {
        viewportRequestHandler?()
    }

    /// Assigned by AppKitScrollNSView once the NSScrollView is live, and cleared
    /// again in dismantleNSView so a torn-down scroll view never leaves a stale
    /// closure behind on a proxy that outlives it.
    /// Calling this directly is an internal implementation detail; consumers use scroll(to:).
    var scrollHandler: (@MainActor (String) -> Void)?

    /// Wired and cleared alongside `scrollHandler`; consumers use `holdForAnimatedShrink`.
    var shrinkHandler: (@MainActor (Double, Double) -> ShrinkAnchor)?

    /// Scrolls the NSScrollView to the named anchor, vertically centering it in
    /// the visible area without animation.
    func scroll(to anchorID: String) {
        scrollHandler?(anchorID)
    }

    /// Call immediately BEFORE a state change that makes the hosted content shorter
    /// under a SwiftUI spring with these parameters (an animated row removal). The
    /// document keeps its current height until the spring has settled.
    ///
    /// Returns where the caller must place its content, in the same update as its
    /// change, within the (held, taller) frame: `anchor.lowering(frameHeight:
    /// contentHeight:)` points below the frame's top. The rows above a removal then
    /// give up whatever the viewport could no longer show beneath the shorter content,
    /// on the caller's own spring, and when the hold is released the offset follows the
    /// content back up so that nothing moves on screen. See "Animated shrink" on the
    /// coordinator. Unwired, the anchor never lowers anything.
    func holdForAnimatedShrink(response: Double, dampingFraction: Double) -> ShrinkAnchor {
        shrinkHandler?(response, dampingFraction) ?? .top
    }

    /// Wired and cleared alongside `scrollHandler`; consumers use `shrinkDidBegin`.
    var shrinkBeganHandler: (@MainActor (CFTimeInterval) -> Void)?

    /// Call from the hosted tree's own update that applies the shrinking change (an
    /// `onChange` of the state the removal mutated). That update is when SwiftUI's
    /// spring begins, so the hold's release is timed from it.
    func shrinkDidBegin() {
        shrinkBeganHandler?(CACurrentMediaTime())
    }
}

// MARK: - ScrollAnchorPreferenceKey

/// Accumulates named scroll-anchor y-offsets reported by child views. The
/// dictionary maps anchor IDs to y-positions in the hosted content's coordinate
/// space so the Coordinator can drive the NSScrollView's clip view directly.
///
/// Child views report their position by measuring with
/// `onGeometryChange(for:of:action:)` (macOS 15) and publishing the stored result:
/// ```swift
/// @State private var anchorOffset: CGFloat?
/// ...
/// .onGeometryChange(for: CGFloat.self) { proxy in
///     proxy.frame(in: .named("filmSheetScrollContent")).minY
/// } action: { anchorOffset = $0 }
/// .preference(
///     key: ScrollAnchorPreferenceKey.self,
///     value: anchorOffset.map { [anchorID: $0] } ?? [:]
/// )
/// ```
/// A background `GeometryReader` measuring into `.preference` directly is the
/// older form and works, but it is a greedy, layout-participating view that adds
/// a node to every pass and re-evaluates its content on every geometry change,
/// including purely horizontal ones. `onGeometryChange` reduces to the single
/// value and fires only when that value moves. Publishing an empty dictionary
/// before the first measurement is deliberate: `reduce` merges it away, so an
/// unmeasured anchor is absent rather than reported at a placeholder zero, which
/// would scroll the clip view to the top of the document.
struct ScrollAnchorPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] { [:] }
    static func reduce(value: inout [String: CGFloat],
                       nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - AppKitScrollActivation

/// Out-of-band form of `AppKitScrollView`'s `isActive`, for a consumer that toggles it often
/// (see "isActive / hit-test isolation" above for why it exists). The consumer keeps one
/// instance per scroll view for that view's whole life, passes it as `activation`, and sets it
/// with `.appKitScrollActivation(_:isActive:)` placed outside the scroll view. The scroll view
/// applies a change directly, so nothing SwiftUI compares ever differs.
@MainActor
final class AppKitScrollActivation {
    private(set) var isActive: Bool
    /// The same flag, observable, for the few views that must follow it: `.activeTabHelp(_:)`.
    /// Separate so that flipping it re-runs only those views, never the scroll view's.
    let visibility: AppKitScrollVisibility
    /// The coordinator currently applying changes; a replaced scroll view's teardown must
    /// not unhook its successor's handler.
    private weak var owner: AnyObject?
    private var onChange: (() -> Void)?

    init(isActive: Bool = true) {
        self.isActive = isActive
        visibility = AppKitScrollVisibility(isActive: isActive)
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        visibility.isActive = active
        onChange?()
    }

    fileprivate func attach(_ owner: AnyObject, onChange: @escaping () -> Void) {
        self.owner = owner
        self.onChange = onChange
    }

    fileprivate func detach(_ owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        onChange = nil
    }
}

/// `AppKitScrollActivation.isActive`, observable. See `.activeTabHelp(_:)`.
@MainActor
@Observable
final class AppKitScrollVisibility {
    fileprivate(set) var isActive: Bool
    fileprivate init(isActive: Bool) { self.isActive = isActive }
}

private struct AppKitScrollActivationKey: EnvironmentKey {
    static let defaultValue: AppKitScrollActivation? = nil
}

extension EnvironmentValues {
    /// The activation of the tab plane this view sits in, set by `.appKitScrollActivation(_:isActive:)`;
    /// nil outside one. A constant reference, so setting it never dirties the hosted tree.
    var appKitScrollActivation: AppKitScrollActivation? {
        get { self[AppKitScrollActivationKey.self] }
        set { self[AppKitScrollActivationKey.self] = newValue }
    }
}

/// `.help` that exists only while the enclosing tab plane is active. A hidden tab plane (zero
/// opacity, hit-testing gated off) keeps its hosting view, and SwiftUI's `.help` registers an
/// AppKit tooltip rect there that AppKit shows on hover whatever covers it, so a hidden tab's
/// tooltips appeared over the selected one. Outside a tab plane it is plain `.help`.
private struct ActiveTabHelp: ViewModifier {
    let text: String
    @Environment(\.appKitScrollActivation) private var activation

    func body(content: Content) -> some View {
        content.help(activation?.visibility.isActive ?? true ? text : "")
    }
}

extension View {
    /// `.help(text)` for content in a tab plane that can be hidden. See `ActiveTabHelp`.
    func activeTabHelp(_ text: String) -> some View {
        modifier(ActiveTabHelp(text: text))
    }
}

/// Writes a flag into an `AppKitScrollActivation` from inside a SwiftUI update. Its updateNSView
/// runs in the same update as the change that produced the flag, so a tab that becomes active
/// is unblocked, and any buffered content applied, before that update is laid out and drawn.
private struct AppKitScrollActivationRelay: NSViewRepresentable {
    let activation: AppKitScrollActivation
    let isActive: Bool

    /// Never a click target: the relay sits behind an inactive scroll view, which may lie
    /// over other interactive content.
    final class RelayView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> RelayView {
        activation.setActive(isActive)
        return RelayView()
    }

    func updateNSView(_ nsView: RelayView, context: Context) {
        activation.setActive(isActive)
    }
}

extension View {
    /// Sets `activation` to `isActive` whenever the latter changes, and hands it to the content's
    /// environment (`\.appKitScrollActivation`, for `.activeTabHelp(_:)`). See `AppKitScrollActivation`.
    func appKitScrollActivation(_ activation: AppKitScrollActivation, isActive: Bool) -> some View {
        environment(\.appKitScrollActivation, activation)
            .background(AppKitScrollActivationRelay(activation: activation, isActive: isActive)
                .frame(width: 0, height: 0))
    }
}

// MARK: - AppKitScrollView

/// SwiftUI entry point for the AppKit-backed scroll view.
///
/// - Parameters:
///   - modifier: A `ViewModifier` applied inside the hosted wrapper. Use this to
///     re-inject environment values that NSHostingView does not inherit from the
///     enclosing SwiftUI environment (e.g. an `@Observable` model object). Each
///     consumer context provides its own concrete modifier type, preserving SwiftUI's
///     structural diffing on the hosted content tree.
///   - scrollProxy: Optional programmatic-scroll bridge. Pass `nil` for consumers
///     that never need scroll-to-anchor; doing so also omits the
///     `ScrollAnchorPreferenceKey` reader from the hosted tree entirely.
///   - isActive: When `false`, the underlying NSScrollView's `hitTest(_:)` is
///     short-circuited to return `nil`, removing it from AppKit's hit-test chain
///     without hiding it (see the "isActive / hit-test isolation" note above for
///     why `isHidden` is deliberately not used). Defaults to `true`.
///   - activation: Combined with `isActive`, and far cheaper to toggle. See
///     `AppKitScrollActivation`.
///   - onScrollWillStart: Optional callback fired synchronously at the start of each
///     live-scroll phase. Called on the main actor.
///   - contentResetKey: Opaque token naming which subject the content shows. When it
///     changes, the scroll position returns to the top. `nil` (the default) never
///     touches the scroll position.
///   - alwaysOverflows: See the stored property.
///   - style: The NSScrollView chrome, applied once when the scroll view is made.
///     Defaults to `.standard`. See `AppKitScrollStyle`.
///   - content: The SwiftUI content to host inside the scroll view.
///
/// Concrete consumer facades (one per hosting context) wrap
/// this view, capturing their required environment values and building the appropriate
/// modifier. Direct consumers may also use `AppKitScrollView` with `EmptyModifier` when
/// no environment re-injection is needed.
struct AppKitScrollView<Content: View, Modifier: ViewModifier>: View {

    let modifier: Modifier
    let content: Content
    var scrollProxy: AppKitScrollProxy?
    var isActive: Bool
    var activation: AppKitScrollActivation?
    var onScrollWillStart: (@MainActor () -> Void)?
    var contentResetKey: AnyHashable?
    /// True for content that is always taller than the viewport, so a legacy ("always
    /// shown") vertical scroller is always tiled beside it. Lets the very first layout
    /// of a fresh scroll view use the narrower width instead of correcting to it
    /// afterward. See `AppKitScrollInitialInset`.
    var alwaysOverflows: Bool
    /// See `AppKitScrollStyle`.
    var style: AppKitScrollStyle
    /// Room kept clear below the vertical scroller, for an overlay along the bottom edge (a status bar). Unlike `style`,
    /// it is applied on every update, so it follows the overlay as it shows, hides, or changes height. The content
    /// supplies its own matching bottom headroom.
    var scrollerBottomInset: CGFloat

    init(
        modifier: Modifier,
        scrollProxy: AppKitScrollProxy? = nil,
        isActive: Bool = true,
        activation: AppKitScrollActivation? = nil,
        onScrollWillStart: (@MainActor () -> Void)? = nil,
        contentResetKey: AnyHashable? = nil,
        alwaysOverflows: Bool = false,
        style: AppKitScrollStyle = .standard,
        scrollerBottomInset: CGFloat = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.scrollerBottomInset = scrollerBottomInset
        self.activation = activation
        self.style = style
        self.alwaysOverflows = alwaysOverflows
        self.modifier = modifier
        self.scrollProxy = scrollProxy
        self.isActive = isActive
        self.onScrollWillStart = onScrollWillStart
        self.contentResetKey = contentResetKey
        self.content = content()
    }

    var body: some View {
        GeometryReader { geometry in
            AppKitScrollNSView(
                availableWidth: geometry.size.width,
                modifier: modifier,
                scrollProxy: scrollProxy,
                isActive: isActive,
                activation: activation,
                onScrollWillStart: onScrollWillStart,
                contentResetKey: contentResetKey,
                alwaysOverflows: alwaysOverflows,
                style: style,
                scrollerBottomInset: scrollerBottomInset,
                revision: AppKitScrollRevision.next(),
                content: content
            )
            /// The representable must fill the GeometryReader frame so that
            /// SwiftUI passes correct bounds and Auto Layout inside it receives
            /// the right clip view dimensions.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - AppKitScrollStyle

/// The NSScrollView chrome an `AppKitScrollView` is built with. Read once, when the scroll
/// view is made; changing it on a live view has no effect, as with any creation-time
/// AppKit configuration.
///
/// `.standard` is the default. The rest is fixed, because the utility depends on it: there is never a
/// horizontal scroller or horizontal elasticity (the document is pinned to the clip view's
/// width), and the scroll view and hosting view are always layer-backed with
/// `.onSetNeedsDisplay`.
struct AppKitScrollStyle: Equatable {
    /// Hides the vertical scroller while nothing scrolls. An "always show scroll bars"
    /// system setting still wins, as it does for any NSScrollView.
    var autohidesScrollers: Bool = true
    var verticalScrollElasticity: NSScrollView.Elasticity = .allowed
    var borderType: NSBorderType = .noBorder
    /// `nil` draws no background, so whatever SwiftUI puts behind the scroll view shows
    /// through. A color sets `drawsBackground` and `backgroundColor`.
    var backgroundColor: NSColor? = nil
    /// `false` (the default) turns automatic safe-area-driven content insets off and zeroes
    /// `contentInsets`: right for a scroll view that is not the window's direct content view
    /// under a titlebar, where automatic insets never apply and only their recomputation on
    /// every layout pass would be paid. Pass `true` for a scroll view that IS, so AppKit
    /// insets its content below a transparent titlebar or toolbar. (Bottom headroom for a
    /// SwiftUI overlay is a separate mechanism — `.safeAreaInset` inside the content — and
    /// works under either setting.)
    var automaticallyAdjustsContentInsets: Bool = false

    init(
        autohidesScrollers: Bool = true,
        verticalScrollElasticity: NSScrollView.Elasticity = .allowed,
        borderType: NSBorderType = .noBorder,
        backgroundColor: NSColor? = nil,
        automaticallyAdjustsContentInsets: Bool = false
    ) {
        self.autohidesScrollers = autohidesScrollers
        self.verticalScrollElasticity = verticalScrollElasticity
        self.borderType = borderType
        self.backgroundColor = backgroundColor
        self.automaticallyAdjustsContentInsets = automaticallyAdjustsContentInsets
    }

    /// The default configuration. Computed, not stored: `NSColor` is not `Sendable`.
    static var standard: AppKitScrollStyle { AppKitScrollStyle() }
}

// MARK: - AppKitScrollRevision

/// Stamps each `AppKitScrollNSView` VALUE SwiftUI builds, so `updateNSView` can tell a new
/// value (new content, width, modifier or flags — every one of which reaches the representable
/// only by SwiftUI re-running the GeometryReader closure that builds it) from an update SwiftUI
/// sends for an unchanged value because the surrounding ENVIRONMENT changed.
///
/// The second kind needs no rootView hand-off: a hosted NSHostingView does not inherit the
/// outer SwiftUI environment at all (which is why consumers re-inject what they need through
/// `Modifier`, itself part of the value), so nothing the hosted tree reads has moved. The
/// hand-off is not free — it invalidates the hosting view's intrinsic size, and the next
/// constraint pass re-measures the entire hosted tree. When a page is leaving, such an update to
/// the outgoing page would run a full re-measure (about 100 ms, as measured) in the constraint phase, before the layout phase that removes it.
@MainActor
enum AppKitScrollRevision {
    private static var counter = 0
    static func next() -> Int { counter &+= 1; return counter }
}

#if DEBUG
/// Counts content hand-offs across every AppKitScrollView, for harness measurements:
/// `newRevisions` is how many updates carried a new representable value, `applied` how many
/// actually reassigned a hosting view's rootView (each one a full re-measure of that tree).
@MainActor
enum AppKitScrollHandoffProbe {
    static var newRevisions = 0
    static var applied = 0
}
#endif

// MARK: - Settle Delay

/// How long after a live scroll ends a buffered content hand-off waits before it is applied.
/// Long enough to span the pause between two quick gestures, short enough that an update which
/// arrived mid-scroll still shows as soon as the person stops. See `Coordinator.scrollDidEnd`.
private let kAppKitScrollSettleDelay: TimeInterval = 0.15

// MARK: - DampedSpring

/// SwiftUI's `.spring(response:dampingFraction:)` as a damped oscillator — unit mass,
/// stiffness (2π / response)², damping 4π · dampingFraction / response — for the one
/// thing AppKit needs to know about it: how long it runs. Underdamped fractions only
/// (0 < ζ < 1), which is every spring a shrink hold is used with.
struct DampedSpring {
    let response: Double
    let dampingFraction: Double

    /// When the remaining motion is under 0.1% of the travel for good: the envelope
    /// of the oscillation, not one zero crossing of it.
    var settlingDuration: Double {
        // At 1 and above it doesn't oscillate, and the formula has no answer: just under is as long.
        let dampingFraction = min(dampingFraction, 0.99)
        let naturalFrequency = 2 * .pi / response
        let decay = dampingFraction * naturalFrequency
        let dampedFrequency = naturalFrequency * (1 - dampingFraction * dampingFraction).squareRoot()
        return log((1 + decay / dampedFrequency) / 0.001) / decay
    }
}

// MARK: - ShrinkAnchor

/// Where content shorter than a held document sits within it (see
/// `AppKitScrollProxy.holdForAnimatedShrink`): as low as the viewport's eventual
/// offset requires, and no lower.
struct ShrinkAnchor: Equatable {
    /// How far the held document extends below the viewport's bottom edge.
    var slack: CGFloat
    /// The scroll offset when the hold began — as far as the offset can ever come
    /// back, so as far as the content may be lowered.
    var offset: CGFloat

    /// Never lowers anything: plain top alignment.
    static let top = ShrinkAnchor(slack: .infinity, offset: 0)

    /// Points below the frame's top. The document will end `frameHeight −
    /// contentHeight` shorter; whatever of that the slack beneath the viewport cannot
    /// absorb, the offset must give back — up to all of it, but never past zero.
    func lowering(frameHeight: CGFloat, contentHeight: CGFloat) -> CGFloat {
        min(offset, max(0, frameHeight - slack - contentHeight))
    }
}

// MARK: - AppKitScrollInitialInset

/// The content-width inset (see `Coordinator.contentWidthInset`) a fresh scroll view
/// starts with.
///
/// A fresh scroll view cannot measure its inset until AppKit has tiled its scroller,
/// which happens after the hosted content's first layout — and, with an autohiding
/// scroller, only once that content has proven taller than the viewport. When the person
/// has "Show scroll bars" set to "Always", a tall page is laid out first at the full width
/// and then corrected once the narrower width is known, which shows as a squeeze each time
/// the tab appears. Content that is
/// always taller than the viewport (`alwaysOverflows`) always has the legacy scroller
/// beside it, so it starts with that scroller's width and the first layout is the final
/// one. Everything else starts at 0, as before — its height (and so whether a scroller
/// shows at all) varies, and a wrong guess would squeeze or widen it instead; the width
/// callback corrects either way.
@MainActor
enum AppKitScrollInitialInset {
    static func initialInset(alwaysOverflows: Bool) -> CGFloat {
        guard alwaysOverflows, NSScroller.preferredScrollerStyle == .legacy else { return 0 }
        return NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    }
}

// MARK: - WeakCoordinatorBox

/// Holds a weak reference to the Coordinator so AppKitScrollContentWrapper (a
/// struct, as required by View) can refer to it without extending its lifetime.
/// Swift does not permit `weak var` as a stored property of a struct — `weak`
/// requires a class-type storage location.
///
/// Main-actor isolated, which makes it Sendable without an unchecked promise: it is made by
/// the main-actor Coordinator and read only from the main-actor task the anchor reporter starts.
@MainActor
private final class WeakCoordinatorBox<T: AnyObject> {
    weak var value: T?
    init(_ value: T?) { self.value = value }
}

// MARK: - AppKitScrollContentWrapper

/// Typed wrapper placed as the NSHostingView's rootView. Two concrete generic
/// parameters (Content + Modifier) give NSHostingView a fully stable type across
/// updateNSView calls, enabling incremental SwiftUI diffing of the hosted subtree.
///
/// The modifier parameter re-injects environment values that NSHostingView does not
/// inherit from the enclosing SwiftUI environment. `ScrollAnchorReporter` wires
/// ScrollAnchorPreferenceKey updates back to the coordinator via a
/// WeakCoordinatorBox (avoids retaining the coordinator from within the View
/// value type), and installs itself only when `tracksAnchors` is true.
private struct AppKitScrollContentWrapper<Content: View, Modifier: ViewModifier>: View {
    let content: Content
    let availableWidth: CGFloat
    let modifier: Modifier
    /// Whether this scroll view has a proxy, and therefore whether anything can
    /// ever act on a reported anchor. See `ScrollAnchorReporter`.
    let tracksAnchors: Bool
    /// Weak reference to the coordinator so anchor-offset preference callbacks
    /// can update the coordinator without retaining it.
    let coordinatorBox: WeakCoordinatorBox<AppKitScrollNSView<Content, Modifier>.Coordinator>

    var body: some View {
        content
            /// Explicit width lets NSHostingView resolve maxWidth: .infinity before
            /// Auto Layout runs. Height is never set here — the container/hosting-view
            /// bottom constraint chain drives it via Auto Layout.
            .frame(width: availableWidth)
            /// Re-inject caller-supplied environment values.
            .modifier(modifier)
            /// Collect anchor y-offsets from the hosted tree and forward them to
            /// the coordinator for use in scrollToAnchor(_:) — but only for the one
            /// consumer that can actually use them.
            .modifier(ScrollAnchorReporter<Content, Modifier>(
                isEnabled: tracksAnchors,
                coordinatorBox: coordinatorBox
            ))
    }

    /// Returns a copy of this wrapper laid out at a different width, reusing the
    /// existing content, modifier, and coordinator box. Used when AppKit reports
    /// a clip-view width that differs from the GeometryReader's measurement, so
    /// the width can be corrected without rebuilding anything else.
    func withAvailableWidth(_ width: CGFloat) -> AppKitScrollContentWrapper {
        AppKitScrollContentWrapper(
            content: content,
            availableWidth: width,
            modifier: modifier,
            tracksAnchors: tracksAnchors,
            coordinatorBox: coordinatorBox
        )
    }
}

// MARK: - ScrollAnchorReporter

/// Installs the `ScrollAnchorPreferenceKey` reader that feeds
/// `Coordinator.anchorOffsets` — and only when the enclosing scroll view was
/// given a proxy, because a reported anchor with no proxy to act on it is a
/// measurement nothing can consume.
///
/// `onPreferenceChange` is not free: it makes SwiftUI collect and propagate that
/// key through every node of the hosted tree on each layout pass, whether or not
/// anything in the tree writes it. Consumers that publish no anchors install no reader.
///
/// `isEnabled` is derived from the proxy's `tracksAnchors` on the representable, so
/// it is fixed for the lifetime of any given call site. The `if` therefore never
/// flips, and the branch it selects never causes a structural rebuild of
/// `content`.
///
/// The generic parameters are deliberately named `C`/`M` rather than
/// `Content`/`Modifier`: `ViewModifier` already supplies an associated type
/// named `Content` for the view being modified, and a generic parameter of that
/// name would shadow it in `body(content:)`.
private struct ScrollAnchorReporter<C: View, M: ViewModifier>: ViewModifier {
    let isEnabled: Bool
    let coordinatorBox: WeakCoordinatorBox<AppKitScrollNSView<C, M>.Coordinator>

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .onPreferenceChange(ScrollAnchorPreferenceKey.self) { [coordinatorBox] offsets in
                    Task { @MainActor [coordinatorBox] in
                        coordinatorBox.value?.anchorOffsets = offsets
                    }
                }
        } else {
            content
        }
    }
}

// MARK: - AppKitFlippedContainerView

/// NSView subclass used as the NSScrollView's documentView.
/// isFlipped = true makes y=0 the top-left origin, matching NSClipView's
/// coordinate space and ensuring Auto Layout places content from the top down.
///
/// It also reports its own laid-out width upward. This container is pinned
/// leading/trailing to the clip view, so its width is exactly the width
/// available to hosted content — which is not always the same as the width the
/// SwiftUI `GeometryReader` measures. Under the default overlay scroller style
/// the two are identical, but when the person has System Settings ▸ Appearance ▸
/// "Show scroll bars" set to "Always", NSScrollView tiles a legacy scroller
/// beside the clip view and the clip view is correspondingly narrower. See
/// `Coordinator.contentWidthInset` for how that difference is folded back into
/// the width proposed to the hosted SwiftUI tree.
private final class AppKitFlippedContainerView: NSView {
    override var isFlipped: Bool { true }

    /// Called whenever this view's laid-out width actually changes. Never called
    /// for height-only changes (which happen constantly as content grows), so
    /// this costs nothing on the common path.
    var onWidthChange: (@MainActor (CGFloat) -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.size.width
        super.setFrameSize(newSize)
        if widthChanged { onWidthChange?(newSize.width) }
    }
}

// MARK: - HitTestGatedScrollView

/// `NSScrollView` subclass backing every `AppKitScrollView` instance. Implements
/// the `isActive` parameter's hit-test exclusion by overriding `hitTest(_:)`
/// rather than by toggling `isHidden` — see the "isActive / hit-test isolation"
/// note at the top of this section for why: toggling `isHidden` back to `false` on
/// every reactivation makes AppKit treat the view as newly appearing, which
/// triggers an automatic scroll-indicator flash regardless of whether the
/// content was actually scrolled. A pure `hitTest(_:)` override never hides or
/// re-shows the view, so nothing about it looks "newly visible" to AppKit and no
/// flash is triggered — only its participation in hit-testing toggles.
private final class HitTestGatedScrollView: NSScrollView {
    /// Mirrors `AppKitScrollView`'s `isActive` parameter. `true` (the default)
    /// means normal hit-testing; `false` excludes this view and every one of its
    /// subviews (document view, scrollers, and anything hosted inside) from
    /// AppKit's hit-test chain by short-circuiting to `nil` before `super` is
    /// ever consulted.
    var isHitTestActive: Bool = true

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isHitTestActive else { return nil }
        return super.hitTest(point)
    }

    /// A scroll view nested in the content (a sideways table, a text box scrolled to its end) hands this one the
    /// vertical gestures it has no use for. This is AppKit's own route for nested scroll views, and it is off by
    /// default: without it the inner one keeps every gesture over it and the page stands still.
    override func wantsForwardedScrollEvents(for axis: NSEvent.GestureAxis) -> Bool {
        axis == .vertical
    }
}

// MARK: - AppKitScrollNSView

private struct AppKitScrollNSView<Content: View, Modifier: ViewModifier>: NSViewRepresentable {

    let availableWidth: CGFloat
    let modifier: Modifier
    let scrollProxy: AppKitScrollProxy?
    let isActive: Bool
    let activation: AppKitScrollActivation?
    let onScrollWillStart: (@MainActor () -> Void)?
    /// Opaque token identifying *which* subject the content is showing. When it
    /// changes, the scroll position is returned to the top — see `updateNSView`.
    let contentResetKey: AnyHashable?
    let alwaysOverflows: Bool
    /// Applied once, in makeNSView. See `AppKitScrollStyle`.
    let style: AppKitScrollStyle
    /// See `AppKitScrollView.scrollerBottomInset`.
    let scrollerBottomInset: CGFloat
    /// See `AppKitScrollRevision`.
    let revision: Int
    let content: Content

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject {
        var hostingView: NSHostingView<AppKitScrollContentWrapper<Content, Modifier>>?
        var scrollView: NSScrollView?

        var isLiveScrolling = false

        /// True from the end of a live scroll until `kAppKitScrollSettleDelay` later. Hand-offs
        /// stay buffered meanwhile, as during the scroll itself. See `scrollDidEnd`.
        private var isSettling = false
        /// Bumped on every scroll start and end, so a settle timer from an earlier scroll does
        /// nothing once another has begun.
        private var settleGeneration = 0

        /// Mirrors the representable's `isActive`. Content updates that arrive while
        /// this is `false` are buffered into `pendingRootView` and applied when the
        /// view becomes active again, for the same reason they are buffered during a
        /// live scroll: assigning `NSHostingView.rootView` makes Auto Layout re-measure
        /// the entire hosted tree, and doing that for a scroll view the person cannot
        /// see is pure cost. It matters most for the tabbed consumers that actually pass
        /// this flag, where leaving a tab would otherwise re-measure the whole subtree being hidden,
        /// on the very frame it stopped being visible.
        ///
        /// Nothing is lost by deferring: the buffered tree is applied in updateNSView
        /// before the view is shown again, so a reactivated tab is never displayed
        /// with stale content.
        var isActive = true

        /// The representable's `isActive` parameter, and the activation it was given; the
        /// coordinator is active only when both are. See `AppKitScrollActivation`.
        var parameterIsActive = true
        var activation: AppKitScrollActivation?
        var effectiveIsActive: Bool { parameterIsActive && (activation?.isActive ?? true) }

        /// Applies the current activation: the hit-test gate, the hand-off gate, and anything
        /// buffered while inactive.
        func applyActivation() {
            let active = effectiveIsActive
            (scrollView as? HitTestGatedScrollView)?.isHitTestActive = active
            isActive = active
            flushPendingRootViewIfPossible()
        }

        var pendingRootView: AppKitScrollContentWrapper<Content, Modifier>?
        var willScrollToken: (any NSObjectProtocol)?
        var didScrollToken:  (any NSObjectProtocol)?
        /// Clip-view bounds and frame observers, installed only for a proxy that
        /// `tracksViewport` (see `observeViewport`).
        var viewportTokens: [any NSObjectProtocol] = []

        /// Live copy of the representable's `onScrollWillStart`. Refreshed on
        /// every updateNSView rather than captured once by the notification
        /// closure, so a consumer whose callback closes over changing state
        /// cannot end up firing a version frozen at makeNSView time.
        var onScrollWillStart: (@MainActor () -> Void)?

        /// The proxy whose `scrollHandler` this coordinator currently owns.
        /// Weak: the proxy is owned by the consumer (typically as `@State`) and
        /// routinely outlives the scroll view.
        weak var wiredProxy: AppKitScrollProxy?

        /// Difference between the NSScrollView's own width and the width actually
        /// available to hosted content, measured from the live AppKit layout.
        /// Zero under the default overlay scroller style; equal to the legacy
        /// scroller's width whenever a legacy scroller is tiled beside the clip
        /// view. Subtracted from the GeometryReader width before it is proposed
        /// to the hosted SwiftUI tree, so content is neither laid out too wide
        /// (clipped on the trailing edge) nor measured at a width that yields a
        /// too-short document height.
        var contentWidthInset: CGFloat = 0

        /// The GeometryReader width most recently passed to makeWrappedContent, before
        /// `contentWidthInset` is subtracted. The deferred width correction recomputes
        /// from this (not from the width its layout callback saw) so a representable
        /// update landing between the two cannot be overwritten with a stale width.
        var measuredWidth: CGFloat = 0

        /// The most recent wrapper built by makeWrappedContent. Kept so a
        /// width correction arriving from AppKit layout (see the container's
        /// `onWidthChange`) can re-emit the current content at the corrected
        /// width without needing to reach back into the representable — and
        /// therefore without storing a closure that would have to be
        /// reallocated on every updateNSView pass.
        var lastWrapper: AppKitScrollContentWrapper<Content, Modifier>?

        /// The `contentResetKey` most recently applied. `nil` until the first update,
        /// so the initial pass never counts as a change and a freshly created scroll
        /// view (already at the top) is not redundantly scrolled.
        var appliedResetKey: AnyHashable?

        /// Anchor name → y-offset in document coordinates.
        /// Populated via ScrollAnchorPreferenceKey updates from the hosted tree.
        var anchorOffsets: [String: CGFloat] = [:]

        /// Stable weak-reference box for this coordinator, allocated once in
        /// makeNSView and reused by every makeWrappedContent call. Avoids
        /// allocating a new heap object on every updateNSView pass.
        lazy var coordinatorBox = WeakCoordinatorBox(self)

        /// The `revision` of the representable value whose content was last handed to the
        /// hosting view (or buffered for it). See `AppKitScrollRevision`.
        var appliedRevision: Int?

        /// Ends a coast when the content's subject changes. See `showNewSubject()`.
        private let coastStopper = CoastingScrollStopper()
        /// The subject changed during a scroll that is still ending.
        private var awaitsNewSubject = false

        /// Called with a `contentResetKey`, whose changes can then stop a coast.
        func prepareForNewSubjects() {
            if let scrollView { coastStopper.install(on: scrollView) }
        }

        /// To the top, with the new content there at once. Buffered as any other update during a
        /// scroll is, it would leave the old subject on screen until the coast had run out, and the
        /// coast would carry the new one away from the top.
        func showNewSubject() {
            guard let scrollView else { return }
            coastStopper.stopForReset(to: .zero)
            awaitsNewSubject = isLiveScrolling
            if !isLiveScrolling {
                cancelSettle()
                flushPendingRootViewIfPossible()
            }
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        func removeObservers() {
            coastStopper.remove()
            if let t = willScrollToken { NotificationCenter.default.removeObserver(t) }
            if let t = didScrollToken  { NotificationCenter.default.removeObserver(t) }
            willScrollToken = nil
            didScrollToken  = nil
            viewportTokens.forEach(NotificationCenter.default.removeObserver)
            viewportTokens = []
        }

        /// Reports the visible rectangle to the wired proxy's `viewportHandler` on every scroll
        /// (clip bounds) and resize (clip frame). Both notifications post synchronously on the
        /// main thread, inside the scroll or layout that caused them.
        func observeViewport(of clipView: NSClipView) {
            guard viewportTokens.isEmpty else { return }
            clipView.postsBoundsChangedNotifications = true
            clipView.postsFrameChangedNotifications = true
            viewportTokens = [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: clipView, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reportViewport() }
                }
            }
        }

        func reportViewport() {
            guard let clip = scrollView?.contentView, clip.bounds.height > 0 else { return }
            wiredProxy?.viewportHandler?(clip.bounds)
        }

        /// The enclosing class is already @MainActor-isolated, so its members
        /// inherit that isolation; no per-member annotation is needed.

        /// Whether an update may be handed to the hosting view right now. Both
        /// conditions suppress the same operation — the `rootView` assignment and the
        /// Auto Layout re-measure it forces — so they share one gate.
        private var canApplyRootView: Bool { !isLiveScrolling && !isSettling && isActive }

        func applyRootView(_ view: AppKitScrollContentWrapper<Content, Modifier>) {
            if canApplyRootView {
                #if DEBUG
                AppKitScrollHandoffProbe.applied += 1
                #endif
                hostingView?.rootView = view
                pendingRootView = nil
            } else {
                pendingRootView = view
            }
        }

        /// Applies anything buffered while suppressed, if nothing is suppressing it
        /// any longer. Safe to call unconditionally; a no-op when there is nothing
        /// buffered or when a gate is still closed.
        func flushPendingRootViewIfPossible() {
            guard canApplyRootView, let pending = pendingRootView else { return }
            #if DEBUG
            AppKitScrollHandoffProbe.applied += 1
            #endif
            hostingView?.rootView = pending
            pendingRootView = nil
        }

        /// Drops a pending settle timer; for teardown.
        func cancelSettle() {
            isSettling = false
            settleGeneration &+= 1
        }

        func scrollWillStart() {
            isLiveScrolling = true
            isSettling = false
            settleGeneration &+= 1
            onScrollWillStart?()
            if wiredProxy?.tracksViewport == true { wiredProxy?.liveScrollHandler?(true) }
        }

        /// Applies anything buffered during the scroll once the scroll has settled, not at its
        /// end. A hand-off re-measures the whole hosted tree (about 100 ms on a heavy one), and
        /// gentle scrolling is often a run of short gestures: flushed at once, that work would
        /// land just as the next gesture starts. A scroll that begins within the delay cancels
        /// the flush and carries the buffer through to its own end.
        func scrollDidEnd() {
            isLiveScrolling = false
            if awaitsNewSubject {
                awaitsNewSubject = false
                cancelSettle()
                flushPendingRootViewIfPossible()
                if wiredProxy?.tracksViewport == true { wiredProxy?.liveScrollHandler?(false) }
                return
            }
            isSettling = true
            settleGeneration &+= 1
            let generation = settleGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + kAppKitScrollSettleDelay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.settleGeneration == generation else { return }
                    self.isSettling = false
                    self.flushPendingRootViewIfPossible()
                }
            }
            if wiredProxy?.tracksViewport == true { wiredProxy?.liveScrollHandler?(false) }
        }

        /// Scrolls the NSScrollView so the named anchor is vertically centered in
        /// the visible area, without animation. Matches a ScrollViewReader scroll under a
        /// disablesAnimations transaction.
        ///
        /// Centering is unconditional: a scroll-to-anchor is a deliberate navigation
        /// (often followed by a popover on the row the anchor names), so it must land on a predictable
        /// position rather than leaving the row wherever it already happened to sit.
        func scrollToAnchor(_ anchorID: String) {
            guard let sv = scrollView,
                  let yOffset = anchorOffsets[anchorID] else { return }

            let visibleHeight  = sv.contentView.bounds.height
            let documentHeight = sv.documentView?.frame.height ?? 0
            /// Center the anchor in the visible area; clamp to valid document range.
            let centered = yOffset - visibleHeight / 2
            let clamped = max(0, min(centered, max(0, documentHeight - visibleHeight)))

            sv.contentView.scroll(to: NSPoint(x: 0, y: clamped))
            sv.reflectScrolledClipView(sv.contentView)
        }

        // MARK: Animated shrink
        ///
        /// An animated removal inside the hosted tree changes the content's height in
        /// ONE step: SwiftUI reports the final (shorter) intrinsic size at once and
        /// only the drawing is interpolated, and Auto Layout applies that size to the
        /// document at the next layout pass. When the shorter document can no longer
        /// reach the current scroll offset (the person is scrolled to, or near, the
        /// bottom), NSClipView clamps the offset in that same pass: every row jumps
        /// down by the shortfall in a single frame, and a removed row at the bottom is
        /// pushed out of the viewport before its fade is ever seen. (Measured: the jump lands on the first frame after the removal.)
        ///
        /// The hold answers it with a single clock — SwiftUI's:
        ///
        ///   1. A required minimum-height constraint keeps the document at its current
        ///      height, so nothing clamps, and the caller learns the `slack`: how much
        ///      document lies below the viewport.
        ///   2. The caller lays its content out within the held frame bottom-anchored
        ///      `slack` above the frame's foot (never above its top; see
        ///      `holdForAnimatedShrink`), and makes its change. Whatever the shorter
        ///      content can no longer fill beneath the viewport, the content gives up at
        ///      its TOP instead — the rows above the removal slide down exactly as far
        ///      as the scroll offset will have to come back — and all of it moves in the
        ///      one SwiftUI spring that also fades and closes the removal.
        ///   3. Once that spring has settled, the hold is dropped and the offset shifts
        ///      up by the distance the content was lowered, in the same layout pass that
        ///      shortens the document and lifts the content back to its top. On screen,
        ///      nothing moves.
        ///
        /// The hold uses SwiftUI's own clock, so the start of the motion is known rather than
        /// estimated. A per-frame AppKit copy of the spring would have to estimate that start,
        /// and rows that should stand still could drift by several pixels.

        /// Minimum-height constraint on the document view while a shrink is held.
        private var shrinkHold: NSLayoutConstraint?
        /// The document's height and the slack below the viewport when the hold began.
        /// A second removal inside the hold reuses both: the document has not moved,
        /// so the same anchor places the content for the two changes together.
        private var heldHeight: CGFloat = 0
        private var heldAnchor = ShrinkAnchor.top
        private var shrinkSettling: Double = 0.5
        private var shrinkLink: CADisplayLink?
        private var shrinkRequestedAt: CFTimeInterval = 0
        /// When the hold is dropped: the last spring's start plus its settling time.
        /// nil until the hosted tree reports the change applied (`shrinkDidBegin`), or
        /// until the content is seen to have shrunk, whichever comes first.
        private var shrinkReleaseAt: CFTimeInterval?

        func holdForAnimatedShrink(response: Double, dampingFraction: Double) -> ShrinkAnchor {
            guard let sv = scrollView, let document = sv.documentView else { return .top }
            let clip = sv.contentView
            if shrinkHold == nil {
                heldHeight = document.frame.height
                let offset = max(0, clip.bounds.origin.y)
                heldAnchor = ShrinkAnchor(slack: max(0, heldHeight - clip.bounds.height - offset), offset: offset)
                let hold = document.heightAnchor.constraint(greaterThanOrEqualToConstant: heldHeight)
                hold.isActive = true
                shrinkHold = hold
            }
            shrinkSettling = DampedSpring(response: response, dampingFraction: dampingFraction).settlingDuration
            shrinkRequestedAt = CACurrentMediaTime()
            shrinkReleaseAt = nil
            if shrinkLink == nil {
                let link = sv.displayLink(target: self, selector: #selector(shrinkTick(_:)))
                link.add(to: .main, forMode: .common)
                shrinkLink = link
            }
            return heldAnchor
        }

        func shrinkBegan(at time: CFTimeInterval) {
            guard shrinkHold != nil else { return }
            shrinkReleaseAt = time + shrinkSettling
        }

        @objc private func shrinkTick(_ link: CADisplayLink) {
            guard scrollView != nil, let host = hostingView, shrinkHold != nil else {
                endShrinkHold()
                return
            }
            let now = link.timestamp
            if shrinkReleaseAt == nil {
                if host.intrinsicContentSize.height < heldHeight - 0.5 {
                    /// The change landed without a `shrinkDidBegin` report.
                    shrinkReleaseAt = now + shrinkSettling
                } else if now - shrinkRequestedAt > 1 {
                    /// It never shortened the content; there is nothing to bridge.
                    releaseShrinkHold()
                    return
                }
            }
            /// Released only between scroll gestures, and at the latest a little after
            /// the longest spring could have run, whatever else happens.
            guard !isLiveScrolling else { return }
            if now - shrinkRequestedAt > shrinkSettling + 2 || (shrinkReleaseAt.map { now >= $0 } ?? false) {
                releaseShrinkHold()
            }
        }

        /// Ends a hold that ran its course. The content sits `lift` below the held
        /// frame's top (see step 2 above); dropping the hold returns it to the top of
        /// a document that much shorter, so the offset moves up by the same amount in
        /// the same pass, and is brought into range if anything else left it past the
        /// end (NSClipView does not always re-clamp on a document shrink).
        private func releaseShrinkHold() {
            guard let sv = scrollView, let document = sv.documentView, let host = hostingView else {
                endShrinkHold()
                return
            }
            let lift = heldAnchor.lowering(frameHeight: heldHeight, contentHeight: host.intrinsicContentSize.height)
            let clip = sv.contentView
            /// Read before the release: the layout below may clamp the offset itself.
            let held = clip.bounds.origin.y
            endShrinkHold()
            sv.layoutSubtreeIfNeeded()
            let maxY = max(0, document.frame.height - clip.bounds.height)
            let y = min(max(0, held - lift), maxY)
            if abs(y - clip.bounds.origin.y) > 0.25 {
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
                sv.reflectScrolledClipView(clip)
            }
        }

        /// Drops the hold and stops the display link. Idempotent.
        func endShrinkHold() {
            shrinkLink?.invalidate()
            shrinkLink = nil
            shrinkHold?.isActive = false
            shrinkHold = nil
            shrinkReleaseAt = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    // MARK: - NSViewRepresentable

    func makeNSView(context: Context) -> HitTestGatedScrollView {
        /// Every consumer receives a scroll view whose configuration and scrolling
        /// behavior are identical to a plain, unmodified NSScrollView — horizontal
        /// swipe recognition, where a consumer needs it, is handled entirely outside
        /// this utility via a standalone NSEvent local monitor (see the header
        /// comment above) — so nothing here can affect scrolling responsiveness for
        /// any consumer. The only difference
        /// from a plain NSScrollView is the hitTest(_:) override described in the
        /// "isActive / hit-test isolation" note above and on HitTestGatedScrollView
        /// itself; it changes only click routing, never rendering or scrolling.
        let scrollView = HitTestGatedScrollView()
        configureScrollView(scrollView)

        let container = AppKitFlippedContainerView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layerContentsRedrawPolicy = .onSetNeedsDisplay
        scrollView.documentView = container

        context.coordinator.contentWidthInset = AppKitScrollInitialInset.initialInset(alwaysOverflows: alwaysOverflows)
        let hostingView = NSHostingView(rootView: makeWrappedContent(coordinator: context.coordinator))
        /// Intrinsic size only. The default (.standardBounds) also installs min- and
        /// max-size constraints, and each is its own full measurement of the hosted tree
        /// at a different proposal — every time the constraints are refreshed, i.e. on
        /// every rootView hand-off and every width change. Neither constrains anything
        /// here: the width is pinned to the clip view by the container, and the height is
        /// exactly the content's (see the constraints below).
        hostingView.sizingOptions = [.intrinsicContentSize]
        /// Inherit no safe area from the window. Defensive: content in a scroll view never needs
        /// the window's titlebar or toolbar insets, and none should reach it as it scrolls beneath
        /// them. Measured on macOS 15 (Film Tracker harness `appkit-scroll-settle`), a hosting view
        /// in a clip view already receives none under the default (.all), so this changes nothing
        /// today; it pins that behavior. A `.safeAreaInset` inside the content works either way.
        hostingView.safeAreaRegions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.wantsLayer = true
        hostingView.layerContentsRedrawPolicy = .onSetNeedsDisplay
        container.addSubview(hostingView)

        /// Hosting view fills container. Leading/trailing fix width; top/bottom
        /// let the container grow to the hosting view's intrinsic content height.
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: container.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let clipView = scrollView.contentView
        /// Container width and top are pinned to the clip view. bottomAnchor is
        /// intentionally omitted — height is content-driven via Auto Layout.
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: clipView.trailingAnchor),
            container.topAnchor.constraint(equalTo: clipView.topAnchor),
        ])

        wire(scrollView: scrollView, container: container, hostingView: hostingView,
             coordinator: context.coordinator)
        /// The hosting view was just built from this value's content, so the updateNSView
        /// SwiftUI sends next has nothing to hand off.
        context.coordinator.appliedRevision = revision
        return scrollView
    }

    /// Connects the new scroll view to this mount's coordinator: the coordinator's
    /// references, the width-report callback, and the live-scroll observers.
    private func wire(scrollView: HitTestGatedScrollView, container: AppKitFlippedContainerView,
                      hostingView: NSHostingView<AppKitScrollContentWrapper<Content, Modifier>>,
                      coordinator: Coordinator) {
        coordinator.hostingView = hostingView
        coordinator.scrollView  = scrollView
        syncCoordinatorState(coordinator)
        scrollView.isHitTestActive = coordinator.effectiveIsActive

        /// Fold the real, AppKit-measured content width back into the width this
        /// view proposes to its hosted SwiftUI tree. Fires only when the clip
        /// view's width actually changes relative to the scroll view's own width
        /// — i.e. when a legacy scroller is tiled in or out — so under the default
        /// overlay scroller style the inset stays 0 and this never rebuilds
        /// anything. See Coordinator.contentWidthInset.
        container.onWidthChange = { [weak coordinator] width in
            guard let coordinator, let sv = coordinator.scrollView else { return }
            /// Ignore transient zero-width passes during initial layout: at that
            /// point the scroll view may already have its final width while the
            /// container has not yet been sized, which would read as a huge bogus
            /// inset and lay the content out at (or near) zero width.
            let scrollWidth = sv.bounds.width
            guard width > 0, scrollWidth > 0 else { return }
            let inset = max(0, scrollWidth - width)
            guard abs(inset - coordinator.contentWidthInset) > 0.5 else { return }
            coordinator.contentWidthInset = inset
            /// Deferred out of the Auto Layout pass that produced this callback:
            /// assigning rootView here would mutate the hosted view tree in the
            /// middle of the layout currently sizing it. DispatchQueue.main.async
            /// (not Task) keeps this on the same run-loop turn ordering AppKit
            /// expects for deferred work originating in a layout callback.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let wrapper = coordinator.lastWrapper else { return }
                    /// Recomputed now, exactly as makeWrappedContent would, rather than
                    /// taken from `width`: an updateNSView between the layout callback
                    /// and this block (a live-resize step, say) has already handed off
                    /// content at the newer width, and re-applying the older one would
                    /// leave it laid out wrong until the next update. When that update
                    /// already carries the corrected width, there is nothing to hand off.
                    let corrected = max(0, coordinator.measuredWidth - coordinator.contentWidthInset)
                    guard corrected != wrapper.availableWidth else { return }
                    let fixed = wrapper.withAvailableWidth(corrected)
                    /// Recorded as the latest wrapper, so a second correction before the
                    /// next update compares against what was actually handed off.
                    coordinator.lastWrapper = fixed
                    coordinator.applyRootView(fixed)
                }
            }
        }

        /// queue: nil makes NotificationCenter invoke the block synchronously on
        /// the posting thread, which for NSScrollView's live-scroll notifications
        /// is always the main thread. This matters for correctness: `isLiveScrolling`
        /// becomes true immediately, so no updateNSView pass can push a fresh rootView
        /// into the hosting view at the start of a scroll, where it would compete with
        /// in-flight scroll frames. The same applies at didEndLiveScroll. MainActor.assumeIsolated
        /// is the sanctioned way to enter main-actor isolation synchronously from
        /// a callback AppKit already guarantees is on the main thread.
        let willStart = NotificationCenter.default.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification,
            object: scrollView,
            queue: nil
        ) { [weak coordinator] _ in
            MainActor.assumeIsolated { coordinator?.scrollWillStart() }
        }

        let didEnd = NotificationCenter.default.addObserver(
            forName: NSScrollView.didEndLiveScrollNotification,
            object: scrollView,
            queue: nil
        ) { [weak coordinator] _ in
            MainActor.assumeIsolated { coordinator?.scrollDidEnd() }
        }

        coordinator.willScrollToken = willStart
        coordinator.didScrollToken  = didEnd
    }

    func updateNSView(_ scrollView: HitTestGatedScrollView, context: Context) {
        let coordinator = context.coordinator
        if scrollView.scrollerInsets.bottom != scrollerBottomInset {
            scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: scrollerBottomInset, right: 0)
        }
        /// Keep the live-scroll callback and the wired proxy current. Both are
        /// cheap assignments and are deliberately kept outside the isContinuous
        /// guard below so neither can go stale mid-animation.
        syncCoordinatorState(coordinator)
        /// Gate hit-testing (not visibility) when this tab is not active, removing
        /// this view and all its AppKit subviews from AppKit's hit-test traversal
        /// entirely. Deliberately not `isHidden`: see the "isActive / hit-test
        /// isolation" note above for why toggling `isHidden` back to `false` on
        /// every reactivation would trigger an unwanted scroll-indicator flash.
        scrollView.isHitTestActive = coordinator.effectiveIsActive
        /// Skip rootView replacement during continuous animation transactions.
        ///
        /// SwiftUI calls updateNSView on every interpolation frame of a running
        /// animation (spring, easeIn/Out, etc.) as well as on genuine content
        /// changes. Each call that reaches hostingView.rootView = ... forces Auto
        /// Layout to re-measure all hosted SwiftUI content from scratch, outside
        /// SwiftUI's animation transaction. For content that contains in-flight
        /// SwiftUI animations (e.g. a card collapsing), this causes
        /// sibling views to be re-laid out at each frame — producing visible size
        /// fluctuations (e.g. bottom-padding shrink/expand) on cards that are not
        /// themselves animating.
        ///
        /// context.transaction.isContinuous is true on every interpolation frame
        /// and false on the discrete update that committed the state change. We
        /// apply rootView only on non-continuous updates; the animation already
        /// running inside NSHostingView's own SwiftUI render loop is unaffected.
        ///
        /// The isHitTestActive assignment above is intentionally kept outside this
        /// guard — it is a cheap assignment that must remain current regardless of
        /// animation state.
        guard !context.transaction.isContinuous else {
            /// Taking the early return does not mean nothing needs applying. This view
            /// may have just become active again while carrying content buffered from
            /// the period it was hidden, and returning outright would leave a
            /// now-visible tab showing what it held before. Flushing costs one rootView
            /// assignment only when something is genuinely outstanding — and only when
            /// both gates are open — so at-rest continuous frames remain free.
            coordinator.flushPendingRootViewIfPossible()
            return
        }
        /// Hand off a refreshed content tree (suppressed during live scroll, and while
        /// this view is inactive — see Coordinator.isActive). The fresh tree supersedes
        /// anything buffered, so no separate flush is needed on this path.
        ///
        /// Only for a NEW value, though: an update for the value already handed off comes
        /// from an environment change the hosted tree cannot see, and re-handing it would
        /// only re-measure the whole tree for nothing (see AppKitScrollRevision). Anything
        /// still buffered from a suppressed hand-off is flushed instead.
        if coordinator.appliedRevision != revision {
            coordinator.appliedRevision = revision
            #if DEBUG
            AppKitScrollHandoffProbe.newRevisions += 1
            #endif
            coordinator.applyRootView(makeWrappedContent(coordinator: coordinator))
        } else {
            coordinator.flushPendingRootViewIfPossible()
        }

        /// Return to the top when the content's *subject* changes (a different film in
        /// the right sidebar, say) rather than merely its values. Without this, reusing
        /// one scroll view for successive subjects — which is the whole point of not
        /// giving the hosted content a new SwiftUI identity per subject — would leave
        /// the new subject scrolled to wherever the previous one happened to sit.
        ///
        /// Deliberately keyed on an explicit token rather than inferred from the content:
        /// only the consumer knows which changes are a new subject and which are an
        /// in-place edit of the current one. Consumers that pass no key (the default)
        /// keep the existing behavior — the scroll position is never touched.
        ///
        /// Ordered after the rootView hand-off so the offset applies to the new content,
        /// and skipped on the first update (`appliedResetKey` starts nil) because a
        /// freshly made scroll view is already at the top.
        if contentResetKey != nil { coordinator.prepareForNewSubjects() }
        if let key = contentResetKey, coordinator.appliedResetKey != key {
            let isFirstApplication = coordinator.appliedResetKey == nil
            coordinator.appliedResetKey = key
            if !isFirstApplication { coordinator.showNewSubject() }
        }
    }

    static func dismantleNSView(_ scrollView: HitTestGatedScrollView, coordinator: Coordinator) {
        coordinator.removeObservers()
        coordinator.activation?.detach(coordinator)
        coordinator.activation = nil
        /// Drop the width-report callback before anything else: it is the one
        /// path that could still fire from an AppKit layout pass after teardown.
        (scrollView.documentView as? AppKitFlippedContainerView)?.onWidthChange = nil
        /// Unwire the proxy so a proxy that outlives this scroll view (they are
        /// typically @State on the consumer and do) is not left holding a closure
        /// pointing at a torn-down coordinator.
        coordinator.wiredProxy?.scrollHandler = nil
        coordinator.wiredProxy?.shrinkHandler = nil
        coordinator.wiredProxy?.shrinkBeganHandler = nil
        coordinator.wiredProxy?.viewportRequestHandler = nil
        coordinator.wiredProxy = nil
        coordinator.endShrinkHold()
        coordinator.cancelSettle()
        /// Release strong references so the hosting view's SwiftUI subtree and
        /// the scroll view's AppKit hierarchy are both eligible for deallocation.
        /// pendingRootView is cleared first in case dismantleNSView fires while an
        /// update is buffered — during a live scroll, or while this view is inactive
        /// (applyRootView defers in both cases).
        coordinator.pendingRootView    = nil
        coordinator.lastWrapper        = nil
        coordinator.onScrollWillStart  = nil
        coordinator.anchorOffsets      = [:]
        coordinator.hostingView        = nil
        coordinator.scrollView         = nil
        /// Leave the window NOW rather than when SwiftUI removes this view's host, which it
        /// does in the display cycle's LAYOUT phase — after the CONSTRAINT phase. In between,
        /// the constraint pass still reaches the hosting view, whose graph has been reset by
        /// this teardown, and asks it for its intrinsic size: a full rebuild and measurement of
        /// the entire hosted tree for a view about to be discarded, about 110–125 ms per exit
        /// from a heavy tab, as measured. Removing an already-removed view is a no-op, so
        /// SwiftUI's own removal of the host afterward is unaffected.
        scrollView.removeFromSuperview()
    }

    // MARK: - Helpers

    /// Refreshes the coordinator state that mirrors a value carried on this
    /// (value-type) representable. Called from both makeNSView and updateNSView
    /// so neither the live-scroll callback nor the wired proxy is frozen at
    /// creation time. Both are plain assignments — no allocation per pass.
    @MainActor
    private func syncCoordinatorState(_ coordinator: Coordinator) {
        coordinator.onScrollWillStart = onScrollWillStart
        coordinator.parameterIsActive = isActive
        if coordinator.activation !== activation {
            coordinator.activation?.detach(coordinator)
            coordinator.activation = activation
            activation?.attach(coordinator) { [weak coordinator] in coordinator?.applyActivation() }
        }
        /// Kept in step with the representable so applyRootView can suppress work for a
        /// scroll view that is currently hidden. See Coordinator.isActive.
        coordinator.isActive = coordinator.effectiveIsActive

        /// Re-wire only when the proxy identity actually changes. In practice each
        /// consumer passes a stable @State proxy, so this is a single reference
        /// comparison per update; handling the change case keeps a swapped proxy
        /// from silently pointing at nothing.
        if coordinator.wiredProxy !== scrollProxy {
            coordinator.wiredProxy?.scrollHandler = nil
            coordinator.wiredProxy?.shrinkHandler = nil
            coordinator.wiredProxy?.shrinkBeganHandler = nil
            coordinator.wiredProxy?.viewportRequestHandler = nil
            coordinator.wiredProxy = scrollProxy
            scrollProxy?.scrollHandler = { [weak coordinator] anchorID in
                coordinator?.scrollToAnchor(anchorID)
            }
            scrollProxy?.shrinkHandler = { [weak coordinator] response, dampingFraction in
                coordinator?.holdForAnimatedShrink(response: response, dampingFraction: dampingFraction) ?? .top
            }
            scrollProxy?.shrinkBeganHandler = { [weak coordinator] time in
                coordinator?.shrinkBegan(at: time)
            }
            scrollProxy?.viewportRequestHandler = { [weak coordinator] in
                coordinator?.reportViewport()
            }
            if scrollProxy?.tracksViewport == true, let clipView = coordinator.scrollView?.contentView {
                coordinator.observeViewport(of: clipView)
            }
        }
    }

    @MainActor
    private func makeWrappedContent(
        coordinator: Coordinator
    ) -> AppKitScrollContentWrapper<Content, Modifier> {
        let wrapper = AppKitScrollContentWrapper(
            content: content,
            /// GeometryReader measures the NSScrollView; the hosted tree is laid
            /// out inside the clip view. Subtracting the measured inset makes the
            /// two agree even when a legacy scroller is tiled beside the clip
            /// view. The inset is 0 under the default overlay scroller style, so
            /// this is the identity operation in the common case.
            availableWidth: max(0, availableWidth - coordinator.contentWidthInset),
            modifier: modifier,
            /// Only a consumer that supplied a proxy can act on a reported anchor,
            /// so only that consumer pays for the preference reader that collects
            /// them. See ScrollAnchorReporter.
            tracksAnchors: scrollProxy?.tracksAnchors == true,
            coordinatorBox: coordinator.coordinatorBox
        )
        coordinator.measuredWidth = availableWidth
        coordinator.lastWrapper = wrapper
        return wrapper
    }

    @MainActor
    private func configureScrollView(_ scrollView: NSScrollView) {
        scrollView.hasVerticalScroller        = true
        scrollView.hasHorizontalScroller      = false
        scrollView.autohidesScrollers         = style.autohidesScrollers
        scrollView.borderType                 = style.borderType
        if let backgroundColor = style.backgroundColor {
            scrollView.drawsBackground        = true
            scrollView.backgroundColor        = backgroundColor
        } else {
            scrollView.drawsBackground        = false
        }
        scrollView.verticalScrollElasticity   = style.verticalScrollElasticity
        scrollView.horizontalScrollElasticity = .none
        scrollView.wantsLayer                 = true
        scrollView.layerContentsRedrawPolicy  = .onSetNeedsDisplay
        /// Off by default (see `AppKitScrollStyle.automaticallyAdjustsContentInsets`): a
        /// scroll view that is not the window's direct content view under a titlebar never
        /// receives an automatic inset, so only the recomputation on every layout pass is
        /// being skipped here, not any inset the person would actually see.
        scrollView.automaticallyAdjustsContentInsets = style.automaticallyAdjustsContentInsets
        if !style.automaticallyAdjustsContentInsets {
            scrollView.contentInsets = NSEdgeInsets()
        }
    }
}

// MARK: - CoastingScrollStopper

/// Stops a trackpad scroll that is still coasting, so that a jump, or new content, stays where it
/// is put. For any NSScrollView.
///
///   stopper.install(on: scrollView)
///   stopper.jump { _ in scrollView.contentView.setBoundsOrigin(target) }
///
/// With responsive scrolling, AppKit runs the coast after a flick on a thread of its own. Setting the
/// clip view's origin meanwhile doesn't end it: it carries on from the new origin. The private
/// `_stopGestureScrollTracking` is the only call found that does, after trying the public ones with
/// real flicks. AppKit then writes its last origin and posts didEndLiveScroll, sometimes a few
/// milliseconds later, so a jump waits for that: made at once, it lost to that last write.
///
/// Whatever goes wrong, the jump is made at once, as without this: no scroll under way, a mouse button
/// held (dragging the scroller isn't ours to stop), the method missing or changed in a later macOS,
/// or no didEndLiveScroll in time.
@MainActor
final class CoastingScrollStopper: NSObject, Loggable {
    nonisolated static let logTag = "[CoastingScrollStopper]"

    private static let stopSelector = NSSelectorFromString("_stopGestureScrollTracking")
    /// Objective-C type encoding of `- (void)_stopGestureScrollTracking` on 64-bit macOS. Any other
    /// encoding means the method changed shape, and it must not be called.
    private static let stopEncoding = "v16@0:8"
    /// How long to wait for didEndLiveScroll after stopping, before going ahead anyway.
    private static let endTimeout: TimeInterval = 0.25

    private weak var scrollView: NSScrollView?
    /// Whether a live scroll (a gesture, its coast, or a scroller drag) is in progress.
    private(set) var isLive = false
    /// What waits for didEndLiveScroll. Only the newest is kept.
    private var pending: (@MainActor () -> Void)?
    /// Identifies the current `pending`, so a superseded timeout does nothing.
    private var pendingGeneration = 0

    /// Again for another scroll view, it leaves the first.
    func install(on scrollView: NSScrollView) {
        guard self.scrollView !== scrollView else { return }
        remove()
        self.scrollView = scrollView
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(liveScrollStarted(_:)),
                           name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        center.addObserver(self, selector: #selector(liveScrollEnded(_:)),
                           name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
    }

    /// Idempotent. Drops anything waiting.
    func remove() {
        NotificationCenter.default.removeObserver(self)
        scrollView = nil
        isLive = false
        pending = nil
    }

    /// Runs `move`, which sets the scroll position: at once, or, when a coast had to be stopped
    /// first, as soon as AppKit is done with it. `move` is told whether one was: the end of the
    /// scroll was then announced with the position before the move.
    func jump(_ move: @escaping @MainActor (_ stoppedCoast: Bool) -> Void) {
        if !stopCoast(then: { _ in move(true) }) { move(false) }
    }

    /// Ends a coast because what is shown is about to change, for a caller that goes on at once.
    /// `settled` runs when the coast is really over: before this returns, or later (true). By then
    /// AppKit's last write may have undone the caller's own scrolling, for `settled` to put right.
    /// Returns false, without calling it, if there was nothing to stop.
    @discardableResult
    func stop(settled: @escaping @MainActor (_ endedLater: Bool) -> Void) -> Bool { stopCoast(then: settled) }

    /// Ends a coast because the contents are about to be replaced, and keeps the view at
    /// `origin` afterward. The caller moves there itself at once, without waiting; if the stopped
    /// coast's last write lands after that, this puts `origin` back — unless the user has started
    /// a new scroll since.
    func stopForReset(to origin: CGPoint) {
        _ = stopCoast { [weak self] _ in
            guard let self, !self.isLive, let scrollView = self.scrollView,
                  scrollView.contentView.bounds.origin != origin else { return }
            scrollView.contentView.setBoundsOrigin(origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    /// Returns false when nothing was stopped. Otherwise `then` runs once the coast has ended,
    /// before this returns (false) or later (true).
    private func stopCoast(then: @escaping @MainActor (_ endedLater: Bool) -> Void) -> Bool {
        guard isLive, NSEvent.pressedMouseButtons == 0,
              let scrollView, let behavior = Self.stoppableBehavior(of: scrollView) else { return false }
        _ = unsafe behavior.perform(Self.stopSelector)
        guard isLive else {
            // didEndLiveScroll arrived inside the stop, so AppKit's final write is done.
            then(false)
            return true
        }
        pendingGeneration += 1
        let generation = pendingGeneration
        pending = { then(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.endTimeout) { [weak self] in
            guard let self, generation == self.pendingGeneration, let pending = self.pending else { return }
            self.pending = nil
            self.log("No didEndLiveScroll after stopping a coast; continuing anyway.", level: .warning)
            pending()
        }
        return true
    }

    /// The scroll view's scrolling behavior, if it can be stopped safely. Otherwise nil.
    private static func stoppableBehavior(of scrollView: NSScrollView) -> NSObject? {
        guard let ivar = unsafe class_getInstanceVariable(NSScrollView.self, "_scrollingBehavior"),
              let ivarEncoding = unsafe ivar_getTypeEncoding(ivar),
              unsafe String(cString: ivarEncoding).hasPrefix("@"),
              let behavior = unsafe object_getIvar(scrollView, ivar) as? NSObject,
              let method = unsafe class_getInstanceMethod(type(of: behavior), stopSelector),
              let methodEncoding = unsafe method_getTypeEncoding(method),
              unsafe String(cString: methodEncoding) == stopEncoding else { return nil }
        return behavior
    }

    @objc private func liveScrollStarted(_ notification: Notification) { isLive = true }

    @objc private func liveScrollEnded(_ notification: Notification) {
        isLive = false
        guard let pending else { return }
        self.pending = nil
        // One more turn, so every other didEndLiveScroll observer runs before the jump.
        DispatchQueue.main.async { pending() }
    }
}

// MARK: - ━━━━━━━━━━ 3. FieldEdge ━━━━━━━━━━
///
///   content.fieldEdgeChrome()                                   // plate, outline, shadow
///   list.fieldEdgeChrome(fill: nil, clipsContent: true,         // a list painting its own rows
///                        insetsInterior: true, shadow: .content)
///   card.fieldEdgeChrome(FieldEdgeStyle(cornerRadius: 12))      // a variant of the measures
///   let edge = FieldEdgeLayers()                                // an AppKit view's layers
///
/// The edge every boxed surface wears — a field, a list, a card, a bar: a rounded plate, an
/// outline that holds its strength across the top and fades out toward the bottom, and an
/// understated drop shadow that carries the lower edge in its place.
///
///   • `FieldEdgeStyle` — the measures. `.standard` is the reference; a rounder or stronger
///     variant is a copy with only the differing fields changed.
///   • `.fieldEdgeChrome(_:fill:clipsContent:insetsInterior:shadow:)` — draws it in SwiftUI.
///   • `FieldEdgeLayers` — draws it with Core Animation layers, for AppKit views laid out
///     by hand.
///
/// One definition, so surfaces meant to look alike cannot drift apart.

/// The measures of a field edge.
nonisolated struct FieldEdgeStyle: Equatable, Sendable {
    var cornerRadius: CGFloat = 6
    var borderWidth: CGFloat = 1

    /// Strength of the outline, as a fraction of `separatorColor`'s own alpha; 1 is the
    /// system color at full strength. Low by default because the outline sits on the window
    /// background, not over a fill that would dilute it.
    var borderOpacity: Double = 0.2

    /// Fraction of the height at which the outline begins fading out. Above it the outline
    /// is at `borderOpacity`; at the bottom edge it is gone, so the shadow carries that edge.
    var borderFadeStart: Double = 0.1

    /// Deliberately understated by default — enough to seat the surface without reading as
    /// a raised control.
    var shadowOpacity: Double = 0.16
    var shadowRadius: CGFloat = 1.5
    var shadowOffsetY: CGFloat = 1

    static let standard = FieldEdgeStyle()

    /// A card's edge: the standard one, rounder.
    static let card = FieldEdgeStyle(cornerRadius: 12)

    /// The outline's shape, continuously rounded.
    var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

    var shadowColor: Color { .black.opacity(shadowOpacity) }

    /// The outline's color, top to bottom.
    var borderGradient: LinearGradient {
        let edge = Color(NSColor.separatorColor)
        return LinearGradient(
            stops: [
                .init(color: edge.opacity(borderOpacity), location: 0.0),
                .init(color: edge.opacity(borderOpacity), location: borderFadeStart),
                .init(color: edge.opacity(0), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// What casts a field edge's shadow.
nonisolated enum FieldEdgeShadow: Sendable {
    /// The fill shape alone, behind the content. A solid rounded rect is a single-shape blur
    /// that Core Animation handles cheaply, and the content is never rendered offscreen to
    /// derive a silhouette — the cheaper choice whenever the fill is opaque, which makes the
    /// two look the same. With no fill, nothing is cast.
    case fill
    /// The finished view: clipped content, fill and outline together. For surfaces with no
    /// fill of their own, or whose content must contribute to the silhouette.
    case content
}

extension View {
    /// Draws a field edge around the view.
    ///
    /// - Parameters:
    ///   - style: The measures. `.standard` unless the surface is deliberately different.
    ///   - fill: The plate behind the content, or nil for none (the content paints its own).
    ///   - clipsContent: Clips the content to the shape, so rows scrolled or laid out past
    ///     the corners never paint outside it. Off for content that draws outside its bounds
    ///     on purpose, such as an exterior focus ring.
    ///   - insetsInterior: Stops the fill and the clip one border width inside the outline.
    ///     `strokeBorder` draws inward, so the outline then occupies a ring nothing else
    ///     paints under. `separatorColor` is translucent, so a fill or row background running
    ///     under it would tint the outline from below.
    ///   - shadow: What casts the shadow; see `FieldEdgeShadow`.
    ///
    /// The order is load-bearing and fixed here: clip, then fill, then outline, then (for
    /// `.content`) the shadow, so the shadow is cast by the finished shape. Apply any sizing
    /// before this modifier, so the shape resolves against the final bounds. The outline
    /// never takes a click from the content under it.
    nonisolated func fieldEdgeChrome(_ style: FieldEdgeStyle = .standard,
                                     fill: Color? = Color(NSColor.controlBackgroundColor),
                                     clipsContent: Bool = false,
                                     insetsInterior: Bool = false,
                                     shadow: FieldEdgeShadow = .fill) -> some View {
        modifier(FieldEdgeChrome(style: style, fill: fill, clipsContent: clipsContent,
                                 insetsInterior: insetsInterior, shadow: shadow))
    }
}

/// The modifier behind `.fieldEdgeChrome(...)`.
private struct FieldEdgeChrome: ViewModifier {
    let style: FieldEdgeStyle
    let fill: Color?
    let clipsContent: Bool
    let insetsInterior: Bool
    let shadow: FieldEdgeShadow

    private var interior: some InsettableShape {
        style.shape.inset(by: insetsInterior ? style.borderWidth : 0)
    }

    func body(content: Content) -> some View {
        let edged = clipped(content)
            .background { plate }
            .overlay {
                style.shape
                    .strokeBorder(style.borderGradient, lineWidth: style.borderWidth)
                    .allowsHitTesting(false)
            }
        return Group {
            if shadow == .content {
                edged.shadow(color: style.shadowColor, radius: style.shadowRadius,
                             x: 0, y: style.shadowOffsetY)
            } else {
                edged
            }
        }
    }

    @ViewBuilder
    private func clipped(_ content: Content) -> some View {
        if clipsContent {
            content.clipShape(interior)
        } else {
            content
        }
    }

    @ViewBuilder
    private var plate: some View {
        if let fill {
            if shadow == .fill {
                interior.fill(fill)
                    .shadow(color: style.shadowColor, radius: style.shadowRadius,
                            x: 0, y: style.shadowOffsetY)
            } else {
                interior.fill(fill)
            }
        }
    }
}

/// A field edge drawn with Core Animation layers, for an AppKit view that lays itself out:
/// a shape layer for the fill (which also casts the shadow, along an explicit path) and a
/// gradient layer masked to a stroked outline.
///
/// Usage, from a layer-backed view:
///
///     private let edge = FieldEdgeLayers()
///     init() { …; wantsLayer = true; layer?.masksToBounds = false; edge.install(in: layer!) }
///     override func layout() { super.layout(); edge.layout(in: bounds) }
///     override func updateLayer() { super.updateLayer(); edge.applyColors(appearance: effectiveAppearance) }
///     override func viewDidChangeEffectiveAppearance() { …; edge.applyColors(appearance: effectiveAppearance) }
///
/// Subviews added after `install(in:)` draw above both layers. To keep the outline above
/// them, raise `borderLayer.zPosition`.
@MainActor
final class FieldEdgeLayers {
    let style: FieldEdgeStyle
    /// The plate. Its fill is set by `applyColors`; it casts the shadow.
    let fillLayer = CAShapeLayer()
    /// The outline: the border colors, masked to the stroked shape.
    let borderLayer = CAGradientLayer()
    private let borderMask = CAShapeLayer()

    init(style: FieldEdgeStyle = .standard) {
        self.style = style
        fillLayer.shadowOpacity = Float(style.shadowOpacity)
        fillLayer.shadowRadius = style.shadowRadius
        fillLayer.shadowOffset = CGSize(width: 0, height: style.shadowOffsetY)
        fillLayer.shadowColor = NSColor.black.cgColor
        borderLayer.startPoint = CGPoint(x: 0.5, y: 0)
        borderLayer.endPoint = CGPoint(x: 0.5, y: 1)
        borderLayer.locations = [0, NSNumber(value: style.borderFadeStart), 1]
        borderMask.fillColor = nil
        borderMask.strokeColor = NSColor.black.cgColor
        borderMask.lineWidth = style.borderWidth
        borderLayer.mask = borderMask
    }

    /// The pixels per point to draw at. AppKit only keeps a view's own layer up to date with its
    /// window; a sublayer left at 1 is drawn at half the resolution of a Retina display.
    var contentsScale: CGFloat = 1 {
        didSet { for layer in [fillLayer, borderLayer, borderMask] { layer.contentsScale = contentsScale } }
    }

    /// Adds the fill, then the outline, as sublayers of `layer`. The host's layer must not
    /// mask to bounds, or the shadow is cut off.
    func install(in layer: CALayer) {
        layer.addSublayer(fillLayer)
        layer.addSublayer(borderLayer)
    }

    /// What the layers were last fitted to.
    private var laidOutBounds: CGRect?

    /// Fits both layers to `bounds`, in the host's coordinates. Call from `layout()`, however often
    /// that runs. One that is hidden when this is called is left out.
    func layout(in bounds: CGRect) {
        guard bounds != laidOutBounds else { return }
        laidOutBounds = bounds
        if !fillLayer.isHidden {
            let path = style.shape.path(in: bounds).cgPath
            fillLayer.frame = bounds
            fillLayer.path = path
            fillLayer.shadowPath = path
        }
        guard !borderLayer.isHidden else { return }
        borderLayer.frame = bounds
        borderMask.frame = bounds
        /// The mask strokes centered on its path, so the path runs half a border width in,
        /// and the outline lands inside the bounds as `strokeBorder` draws it.
        let inset = style.borderWidth / 2
        borderMask.path = RoundedRectangle(cornerRadius: style.cornerRadius - inset, style: .continuous)
            .path(in: bounds.insetBy(dx: inset, dy: inset)).cgPath
    }

    /// Resolves the fill and outline colors for `appearance`. Layer colors are fixed
    /// `CGColor`s, so call this again whenever the appearance changes.
    func applyColors(fill: NSColor = .controlBackgroundColor, appearance: NSAppearance) {
        appearance.performAsCurrentDrawingAppearance {
            fillLayer.fillColor = fill.cgColor
            let edge = NSColor.separatorColor
            let strong = edge.withAlphaComponent(edge.alphaComponent * style.borderOpacity).cgColor
            borderLayer.colors = [strong, strong, edge.withAlphaComponent(0).cgColor]
        }
    }
}

// MARK: Layer-drawn edge

extension View {
    /// `fieldEdgeChrome(_:clipsContent:)`'s plate, outline and shadow, drawn with
    /// `FieldEdgeLayers` from the same `FieldEdgeStyle`.
    ///
    /// The SwiftUI form draws its outline gradient on the CPU, and does it again at every new
    /// size: as the sidebar shows or hides, every card and table on the page was repainted
    /// on every frame, almost half of each frame's work. Layers are only moved and resized,
    /// by the GPU. The plate is laid under the content and the outline over it, in the same
    /// order the SwiftUI form draws them.
    ///
    /// For what is resized or moved while it is on screen (cards beside a sidebar). It has no
    /// `fill:` and no content-shaped shadow; those are the SwiftUI form's.
    func layerFieldEdge(_ style: FieldEdgeStyle = .standard, clipsContent: Bool = false) -> some View {
        modifier(LayerFieldEdgeChrome(style: style, clipsContent: clipsContent))
    }
}

private struct LayerFieldEdgeChrome: ViewModifier {
    let style: FieldEdgeStyle
    let clipsContent: Bool

    func body(content: Content) -> some View {
        clipped(content)
            .background { FieldEdgeLayerView(style: style, part: .plate) }
            .overlay { FieldEdgeLayerView(style: style, part: .outline).allowsHitTesting(false) }
    }

    @ViewBuilder
    private func clipped(_ content: Content) -> some View {
        if clipsContent {
            content.clipShape(style.shape)
        } else {
            content
        }
    }
}

/// One half of a layer-drawn field edge.
private struct FieldEdgeLayerView: NSViewRepresentable {
    enum Part { case plate, outline }

    let style: FieldEdgeStyle
    let part: Part

    func makeNSView(context: Context) -> FieldEdgeLayerHost {
        FieldEdgeLayerHost(style: style, part: part)
    }

    func updateNSView(_ view: FieldEdgeLayerHost, context: Context) { view.show(style) }
}

@MainActor
private final class FieldEdgeLayerHost: NSView {
    private var edge: FieldEdgeLayers
    private let part: FieldEdgeLayerView.Part

    init(style: FieldEdgeStyle, part: FieldEdgeLayerView.Part) {
        edge = FieldEdgeLayers(style: style)
        self.part = part
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // The shadow falls outside the bounds.
        layer?.masksToBounds = false
        install()
    }

    private func install() {
        if let layer { edge.install(in: layer) }
        edge.fillLayer.isHidden = part == .outline
        edge.borderLayer.isHidden = part == .plate
    }

    func show(_ style: FieldEdgeStyle) {
        guard style != edge.style else { return }
        edge.fillLayer.removeFromSuperlayer()
        edge.borderLayer.removeFromSuperlayer()
        let scale = edge.contentsScale
        edge = FieldEdgeLayers(style: style)
        edge.contentsScale = scale
        withoutActions { install() }
        fitLayers()
        needsDisplay = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }
    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitLayers()
    }

    override func layout() {
        super.layout()
        fitLayers()
    }

    override func updateLayer() {
        super.updateLayer()
        withoutActions { edge.applyColors(appearance: effectiveAppearance) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        withoutActions { edge.contentsScale = convertToBacking(NSSize(width: 1, height: 1)).width }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Sublayers would otherwise animate each change of size and color over a quarter
    /// second, behind the card they belong to.
    private func fitLayers() {
        withoutActions { edge.layout(in: bounds) }
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

// MARK: Continuous corners

extension CGPath {
    /// A rounded rectangle with the system's continuous corners, as `cornerCurve = .continuous` and
    /// SwiftUI draw them. Core Graphics' own only have circular ones.
    static func continuousRoundedRect(_ rect: CGRect, cornerRadius: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect).cgPath
    }
}

// MARK: - ━━━━━━━━━━ 4. PathBar ━━━━━━━━━━
///
///   PathBarView(url: folder, isUnavailable: !exists)            // a location
///   PathBarView(url: folder, fill: .contrasting)                // in a card or settings-table row
///   PathBarView(pathComponents: parts, icon: Image(systemName: "doc.fill"))   // plain components
///   PathBarChrome { customContent }                             // the shell only
///
/// A folder or file path drawn as a breadcrumb in a bar with the `.standard` field edge, in
/// three forms:
///
///   • `PathBarView(url:isUnavailable:placeholder:icon:fill:)` — a location. The
///     last component (the item itself) is drawn primary and survives truncation; the
///     ancestors are secondary and squeezed first. A nil URL draws a dimmed empty state rather
///     than nothing, so the layout does not change the first time a path is set. The full path
///     shows on hover, and double-clicking the name reveals it in the Finder.
///   • `PathBarView(pathComponents:icon:fill:)` — plain components. The components exactly as given
///     (they may be a message such as "No file selected."), joined and drawn secondary, with
///     no hover text or double-click.
///   • `PathBarChrome { … }` — the shell only. Just the edge, at a fixed height, so a caller can
///     animate its own content without the outline taking part.
///
/// `fill` is a `PathBarFill`: `.standard` by default, `.contrasting` wherever the bar sits on a
/// surface already painted in the standard fill (a card, a settings-style table's row), so the
/// two don't merge, and `.custom(_:)` for anything else.
///
/// `.toolTip(_:)` is public because the bar needs it and so may its callers; see `ToolTipView`.

/// The plate a path bar is drawn on.
enum PathBarFill {
    /// The control background: right on a window's or a sheet's own background.
    case standard
    /// The window background: for a bar on a surface painted in the control background, such as
    /// a card or a row of a settings-style table, which would otherwise swallow the plate.
    case contrasting
    /// Any other color.
    case custom(Color)

    var color: Color {
        switch self {
        case .standard: Color(NSColor.controlBackgroundColor)
        case .contrasting: Color(NSColor.windowBackgroundColor)
        case .custom(let color): color
        }
    }
}

/// The visual shell of a path bar — the `.standard` field edge — at a fixed height,
/// accepting arbitrary content via a `@ViewBuilder` slot.
///
/// Separating chrome from content lets a caller keep the shell permanently visible while
/// animating only the content layer, so the bar outline never flickers during a crossfade.
struct PathBarChrome<Content: View>: View {
    private let height: CGFloat
    private let content: Content

    init(height: CGFloat = 24, @ViewBuilder content: () -> Content) {
        self.height = height
        self.content = content()
    }

    var body: some View {
        /// Content slot — caller controls opacity/animation; the shell around it is always
        /// rendered at full opacity.
        ZStack(alignment: .leading) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .fieldEdgeChrome()
    }
}

/// Displays a path as a breadcrumb, middle-truncated when it does not fit.
struct PathBarView: View {

    private enum Form {
        /// A real location: emphasized last component, hover text, double-click to reveal.
        case location(URL?, isUnavailable: Bool, placeholder: String)
        /// Components as given, drawn plain.
        case components([String])
    }

    private let form: Form
    private let icon: Image?
    private let fill: PathBarFill

    /// A location. A nil `url` draws the empty state with `placeholder`. `isUnavailable` (the
    /// item can't currently be reached) draws its name in red. `icon` defaults to a folder.
    /// `fill` is the bar's plate; `.contrasting` tells the bar apart from a card or table row.
    init(url: URL?, isUnavailable: Bool = false, placeholder: String = "No folder selected",
         icon: Image? = nil, fill: PathBarFill = .standard) {
        form = .location(url, isUnavailable: isUnavailable, placeholder: placeholder)
        self.icon = icon
        self.fill = fill
    }

    /// Path components as given, joined with " › ".
    init(pathComponents: [String], icon: Image, fill: PathBarFill = .standard) {
        form = .components(pathComponents)
        self.icon = icon
        self.fill = fill
    }

    var body: some View {
        switch form {
        case .components(let parts):
            HStack(spacing: 6) {
                iconView(dimmed: false)
                Text(parts.joined(separator: " › "))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(6)
            .fieldEdgeChrome(fill: fill.color)
        case .location(let url, let isUnavailable, let placeholder):
            location(url, isUnavailable: isUnavailable, placeholder: placeholder)
        }
    }

    private func iconView(dimmed: Bool) -> some View {
        (icon ?? Image(systemName: "folder.fill"))
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 14, height: 14)
            /// Dimmed when empty, so the bar does not draw the eye to a value it lacks.
            .foregroundStyle(dimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor))
    }

    private func location(_ url: URL?, isUnavailable: Bool, placeholder: String) -> some View {
        /// Leading "/" dropped. Empty when there is no URL, which draws the empty state.
        let parts = url?.pathComponents.filter { $0 != "/" } ?? []
        /// Everything above the item, carrying its own trailing separator so the two `Text`s
        /// butt together.
        let ancestors = parts.count > 1 ? parts.dropLast().joined(separator: " › ") + " › " : nil
        return HStack(spacing: 6) {
            iconView(dimmed: parts.isEmpty)

            if parts.isEmpty {
                Text(placeholder)
                    .lineLimit(1)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            } else {
                /// spacing 0: `ancestors` supplies its own trailing separator.
                HStack(spacing: 0) {
                    if let ancestors {
                        Text(ancestors)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            /// Lower priority than the name, so the ancestors are squeezed first.
                            .layoutPriority(0)
                    }
                    Text(parts.last ?? "")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(.system(size: 12))
                        .foregroundStyle(isUnavailable ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        .layoutPriority(1)
                        /// Double-click, not single: a one-click target would put a
                        /// Finder-opening hotspot under a pointer just passing over it.
                        .onTapGesture(count: 2) {
                            /// A deleted or unmounted item simply opens no window, which is
                            /// the Finder's own behavior.
                            if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                }
            }

            Spacer()
        }
        .padding(6)
        .fieldEdgeChrome(fill: fill.color)
        /// The full path and the double-click hint on hover, since the breadcrumb is
        /// truncated. `.toolTip` rather than `.help` — see `ToolTipView`.
        /// `url.path`, not the components rejoined: those had the leading "/" filtered out.
        .toolTip(parts.isEmpty ? nil : url.map {
            $0.path + "\nDouble-click the name to reveal it in the Finder."
        })
    }
}

// MARK: Tool Tips

/// A tooltip that actually appears.
///
/// SwiftUI's `.help(_:)` registers a tooltip RECT against the geometry the view had when
/// it was installed, and never re-registers it. Inside a scroll view, the content is
/// re-laid out often enough that the rect and the thing it describes part company, and the
/// tooltip stops appearing on hover.
///
/// This sets a real AppKit tooltip on an `NSView` through its `toolTip` property, which AppKit
/// keeps fitted to the view's bounds through every geometry and window change itself.
/// Attached as a BACKGROUND with `hitTest` returning nil, so it never takes a click from the
/// content it sits behind.
private struct ToolTipView: NSViewRepresentable {
    let text: String?

    func makeNSView(context: Context) -> TipView { TipView() }

    func updateNSView(_ view: TipView, context: Context) {
        let tip = text?.isEmpty == false ? text : nil
        if view.toolTip != tip { view.toolTip = tip }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TipView,
                      context: Context) -> CGSize? {
        /// Takes whatever the thing it is describing takes; it proposes nothing of its own.
        nil
    }

    final class TipView: NSView {
        /// Transparent to the mouse: the content this sits behind owns every click.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// Attaches an AppKit tooltip. A nil or empty string attaches none.
    ///
    /// Use in place of `.help(_:)` wherever the view can be re-laid out after it appears —
    /// see `ToolTipView` for why that distinction matters.
    func toolTip(_ text: String?) -> some View {
        /// `.help` is kept alongside it to carry the string into the accessibility tree,
        /// which a bare tooltip rect does not. Two registrations cannot produce two
        /// tooltips — AppKit asks only the innermost rect under the pointer.
        background(ToolTipView(text: text).accessibilityHidden(true))
            .help(text ?? "")
    }
}

// MARK: - ━━━━━━━━━━ 5. GlyphBadge ━━━━━━━━━━
///
///   GlyphBadge(systemName: "checkmark", color: .green)          // 14pt, no circle shadow
///   GlyphBadge(character: "B", color: .white, ink: .black, inkShadow: nil)
///   SymbolBadge(systemName: glyph, color: color, diameter: 22)  // animated, 16pt default
///   badge.content = .symbol("checkmark"); badge.fillColor = .systemGreen   // GlyphBadgeView
///
/// A filled circle with a glyph (an SF Symbol or a character) centered on it, a drop shadow
/// under the circle and another under the glyph. Unifies Film Tracker's `IndicatorBadge` /
/// `symbolBadge` / `characterBadge` (ReleasesTable) and its AppKit card composition
/// (`RSBShapeView` + `RSBSymbolView` + `RSBViewShadow`, RTabReleases), and CalShare's
/// animated `StatusBadge` (SharedViews).
///
///   GlyphBadge(color: .green) { Image(systemName: "checkmark").font(…) }   // any label
///   GlyphBadge(systemName: "checkmark", color: .green)                     // Film Tracker's table
///   GlyphBadge(character: "A", color: .orange, font: .system(size: 10, weight: .semibold))
///   SymbolBadge(systemName: state.glyph, color: state.color)               // CalShare's, animated
///   let badge = GlyphBadgeView(); badge.content = .symbol("checkmark")     // AppKit
///
/// Defaults are each original's: `GlyphBadge` and `GlyphBadgeView` draw Film Tracker's 14pt
/// circle with no circle shadow and no sheen; `SymbolBadge` draws CalShare's 16pt circle
/// with its soft circle shadow and top sheen. Every one of those is a parameter.

// MARK: - GlyphBadgeShadow

/// A black drop shadow, in SwiftUI's terms: `.shadow(color: .black.opacity(opacity),
/// radius: radius, y: offsetY)`.
struct GlyphBadgeShadow: Hashable, Sendable {
    var opacity: Double
    var radius: CGFloat
    var offsetY: CGFloat
    /// Whether `radius` and `offsetY` are fractions of the badge's diameter rather than points.
    var scalesWithDiameter: Bool

    init(opacity: Double, radius: CGFloat, offsetY: CGFloat, scalesWithDiameter: Bool = false) {
        self.opacity = opacity
        self.radius = radius
        self.offsetY = offsetY
        self.scalesWithDiameter = scalesWithDiameter
    }

    /// This shadow in points, for a badge of this diameter.
    func resolved(diameter: CGFloat) -> GlyphBadgeShadow {
        guard scalesWithDiameter else { return self }
        return GlyphBadgeShadow(opacity: opacity, radius: radius * diameter, offsetY: offsetY * diameter)
    }

    /// The glyph's half-point shadow, which holds a white glyph's edges on any saturated fill.
    static let ink = GlyphBadgeShadow(opacity: 0.5, radius: 0.5, offsetY: 0.5)

    /// CalShare's circle shadow: radius and drop a thirty-second of the diameter.
    static let soft = GlyphBadgeShadow(opacity: 0.2, radius: 1 / 32, offsetY: 1 / 32, scalesWithDiameter: true)

    /// NSShadow's blur radius for a SwiftUI shadow radius. Fitted against SwiftUI's
    /// rendering (Film Tracker): 2 was closest across 0.5–4.
    static let nsBlurScale: CGFloat = 2

    /// This shadow as a view's `NSShadow`. AppKit copies the offset onto the view's layer,
    /// which is geometry-flipped in a flipped view, so positive is down there; every
    /// caller's view should be flipped.
    func nsShadow() -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(opacity)
        shadow.shadowBlurRadius = radius * Self.nsBlurScale
        shadow.shadowOffset = NSSize(width: 0, height: offsetY)
        return shadow
    }
}

// MARK: - GlyphBadge

/// A filled circle with any label centered on it. The circle's shadow goes on the circle
/// alone, so the label's is not doubled.
struct GlyphBadge<Label: View>: View {
    let color: Color
    /// The label's color. White suits every saturated fill; a white fill wants black.
    let ink: Color
    let diameter: CGFloat
    /// The circle's shadow; nil draws none.
    let circleShadow: GlyphBadgeShadow?
    /// The label's shadow; nil draws none (black on white needs none: it only muddies).
    let inkShadow: GlyphBadgeShadow?
    /// A light-to-dark sheen over the fill, as `Color.gradient` draws.
    let sheen: Bool
    let label: () -> Label

    init(color: Color,
         ink: Color = .white,
         diameter: CGFloat = 14,
         circleShadow: GlyphBadgeShadow? = nil,
         inkShadow: GlyphBadgeShadow? = .ink,
         sheen: Bool = false,
         @ViewBuilder label: @escaping () -> Label) {
        self.color = color
        self.ink = ink
        self.diameter = diameter
        self.circleShadow = circleShadow?.resolved(diameter: diameter)
        self.inkShadow = inkShadow
        self.sheen = sheen
        self.label = label
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(color)
                .frame(width: diameter, height: diameter)
                .shadow(color: circleShadow.map { .black.opacity($0.opacity) } ?? .clear,
                        radius: circleShadow?.radius ?? 0, x: 0, y: circleShadow?.offsetY ?? 0)
                .overlay {
                    if sheen { Circle().fill(GlyphBadgeSheen.gradient) }
                }
            label()
                .foregroundStyle(ink)
                .shadow(color: inkShadow.map { .black.opacity($0.opacity) } ?? .clear,
                        radius: inkShadow?.radius ?? 0, x: 0, y: inkShadow?.offsetY ?? 0)
        }
    }
}

extension GlyphBadge where Label == GlyphBadgeSymbol {
    /// An SF Symbol badge. The glyph's point size defaults to Film Tracker's ratio, an 8pt
    /// glyph in a 14pt circle.
    init(systemName: String,
         color: Color,
         ink: Color = .white,
         weight: Font.Weight = .bold,
         diameter: CGFloat = 14,
         glyphSize: CGFloat? = nil,
         circleShadow: GlyphBadgeShadow? = nil,
         inkShadow: GlyphBadgeShadow? = .ink,
         sheen: Bool = false) {
        let size = glyphSize ?? GlyphBadgeSymbol.glyphSize(forDiameter: diameter)
        self.init(color: color, ink: ink, diameter: diameter, circleShadow: circleShadow,
                  inkShadow: inkShadow, sheen: sheen) {
            GlyphBadgeSymbol(systemName: systemName, size: size, weight: weight)
        }
    }
}

extension GlyphBadge where Label == Text {
    /// A single-character badge (a region letter, a count).
    init(character: String,
         color: Color,
         ink: Color = .white,
         font: Font = .system(size: 10, weight: .semibold),
         diameter: CGFloat = 14,
         circleShadow: GlyphBadgeShadow? = nil,
         inkShadow: GlyphBadgeShadow? = .ink,
         sheen: Bool = false) {
        self.init(color: color, ink: ink, diameter: diameter, circleShadow: circleShadow,
                  inkShadow: inkShadow, sheen: sheen) {
            Text(character).font(font)
        }
    }
}

/// The symbol label of `GlyphBadge(systemName:…)`, a named type so the initializer can
/// name its `Label`.
struct GlyphBadgeSymbol: View {
    let systemName: String
    let size: CGFloat
    let weight: Font.Weight

    /// An 8pt glyph in a 14pt circle.
    static func glyphSize(forDiameter diameter: CGFloat) -> CGFloat { diameter * 8 / 14 }

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size, weight: weight))
    }
}

/// The sheen both renderers lay over the fill.
enum GlyphBadgeSheen {
    static let topOpacity: Double = 0.15
    static var gradient: LinearGradient {
        LinearGradient(colors: [.white.opacity(topOpacity), .clear], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - SymbolBadge

/// A symbol badge that animates a change of glyph or color: the new glyph comes in with
/// SwiftUI's SF Symbols replace transition, over the circle's crossfade to the new color.
///
/// It sets its own animations, whatever its surroundings turn off, so it behaves
/// identically wherever it sits; and it takes a new look in an update of its own, so a
/// layout change that comes with it does not slide the badge along too.
struct SymbolBadge: View {
    let glyph: String
    let color: Color
    let ink: Color
    let weight: Font.Weight
    let diameter: CGFloat
    /// The glyph's point size, when not the usual share of the diameter.
    let glyphSize: CGFloat?
    /// The circle's shadow; nil draws none.
    let circleShadow: GlyphBadgeShadow?
    /// The glyph's shadow; nil draws none. Its radius is a blur radius here.
    let inkShadow: GlyphBadgeShadow?
    let sheen: Bool
    /// The duration of the change animation.
    let animationDuration: Double
    /// Whether the badge sits on a text baseline the way an SF Symbol would, centered on
    /// the capitals.
    let alignsToTextBaseline: Bool

    init(systemName: String,
         color: Color,
         ink: Color = .white,
         weight: Font.Weight = .bold,
         diameter: CGFloat = 16,
         glyphSize: CGFloat? = nil,
         circleShadow: GlyphBadgeShadow? = .soft,
         inkShadow: GlyphBadgeShadow? = .ink,
         sheen: Bool = true,
         animationDuration: Double = 0.2,
         alignsToTextBaseline: Bool = true) {
        self.glyph = systemName
        self.color = color
        self.ink = ink
        self.weight = weight
        self.diameter = diameter
        self.glyphSize = glyphSize
        self.circleShadow = circleShadow?.resolved(diameter: diameter)
        self.inkShadow = inkShadow
        self.sheen = sheen
        self.animationDuration = animationDuration
        self.alignsToTextBaseline = alignsToTextBaseline
        _shown = State(initialValue: Look(glyph: systemName, color: color))
    }

    private struct Look: Equatable {
        var glyph: String
        var color: Color
    }

    /// What is on screen. A new look is taken in by `onChange`, in an update of its own.
    @State private var shown: Look

    var body: some View {
        ZStack {
            /// A flat fill (which can blend from one color to the next) under the sheen
            /// (which can't, so it stays put). The shadow is cast by the fill alone: on the
            /// fill and sheen together, each gets one, drawn offscreen on every frame of a scroll.
            Circle()
                .fill(shown.color)
                .shadow(color: circleShadow.map { .black.opacity($0.opacity) } ?? .clear,
                        radius: circleShadow?.radius ?? 0, y: circleShadow?.offsetY ?? 0)
                .overlay {
                    if sheen { Circle().fill(GlyphBadgeSheen.gradient) }
                }
            /// The glyph's shadow is a second copy of the glyph, darkened, blurred and
            /// dropped, playing the same effects at the same moments: a shadow modifier on
            /// the glyph is drawn outside its symbol effects and doesn't turn.
            ZStack {
                if let inkShadow {
                    glyphImage
                        .foregroundStyle(.black.opacity(inkShadow.opacity))
                        .blur(radius: inkShadow.radius)
                        .offset(y: inkShadow.offsetY)
                }
                glyphImage
                    .foregroundStyle(ink)
            }
            /// Flattened into one layer, with room for the blur: left live, the blur is a
            /// filter the compositor redraws on every frame of a scroll. The circle stays
            /// outside, since flattening it clips its shadow and shifts its color.
            .padding(2)
            .drawingGroup()
            .padding(-2)
        }
        .frame(width: diameter, height: diameter)
        /// The outer modifier applies first, so the new look's animation is set after the reset.
        .transaction(value: shown) { transaction in
            transaction.animation = .easeInOut(duration: animationDuration)
        }
        .transaction { transaction in
            transaction.disablesAnimations = false
            transaction.animation = nil
        }
        .onChange(of: Look(glyph: glyph, color: color)) { _, new in shown = new }
        .alignmentGuide(.firstTextBaseline) { dimensions in
            alignsToTextBaseline
                ? dimensions[VerticalAlignment.center] + diameter * 0.3
                : dimensions[.firstTextBaseline]
        }
    }

    private var glyphImage: some View {
        Image(systemName: shown.glyph)
            .font(.system(size: glyphSize ?? GlyphBadgeSymbol.glyphSize(forDiameter: diameter), weight: weight))
            .contentTransition(.symbolEffect(.replace))
    }
}

// MARK: - GlyphBadgeView

/// The AppKit `GlyphBadge`: a layer-drawn circle with its own shadow, and a symbol or
/// character over it with a view shadow. Flipped; sized by `diameter` through its
/// intrinsic content size, and centers the circle in whatever frame it is given.
///
/// Placement follows SwiftUI's, to the device pixel, so an AppKit badge matches a SwiftUI one
/// beside it: the symbol is drawn by `GlyphSymbolView`, and the character's text field is the
/// text's width plus 4 at x − 2 (a field that centers its own text starts the line between
/// pixels), both rounded where the window's pixels are. Give the view a frame on whole
/// pixels, as SwiftUI would.
final class GlyphBadgeView: NSView {
    enum Content: Equatable {
        /// An SF Symbol. A nil point size takes the usual share of the diameter.
        case symbol(String, weight: NSFont.Weight = .bold, pointSize: CGFloat? = nil)
        /// A character (a region letter, a count).
        case character(String, font: NSFont = .systemFont(ofSize: 10, weight: .semibold))
        case none
    }

    /// The fill's outline. A triangle's box is `triangleScale` times the diameter, with its base a
    /// little wider; its rounded corners leave it drawn about 17 pt tall in an 18 pt badge. Its glyph
    /// sits low, where the body is widest.
    enum Shape: Equatable { case circle, triangle }

    var content: Content = .none { didSet { if content != oldValue { applyContent() } } }
    var shape: Shape = .circle { didSet { if shape != oldValue { invalidateIntrinsicContentSize(); needsLayout = true } } }
    /// The fill; nil draws no circle (a bare glyph).
    var fillColor: NSColor? = .systemGreen { didSet { applyColors() } }
    var ink: NSColor = .white { didSet { applyColors() } }
    var diameter: CGFloat = 14 {
        didSet { invalidateIntrinsicContentSize(); applyContent(); applyCircleShadow() }
    }
    var circleShadow: GlyphBadgeShadow? { didSet { applyCircleShadow() } }
    var inkShadow: GlyphBadgeShadow? = .ink { didSet { glyphHost.shadow = inkShadow?.nsShadow() } }
    var sheen = false { didSet { sheenLayer.isHidden = !sheen } }
    /// Whether the symbol centers by its drawn (vector) bounds horizontally, as SwiftUI centers
    /// an Image in a ZStack, rather than by its alignment rectangle. See `GlyphSymbolView`.
    var centersSymbolVectorBounds = true {
        didSet { symbolView.centersVectorBoundsHorizontally = centersSymbolVectorBounds }
    }
    /// The height of the character's line, centered on the circle. Nil takes the text field's
    /// own; pass SwiftUI's measure of the same text to sit where a SwiftUI `Text` would.
    var characterLineHeight: CGFloat? { didSet { needsLayout = true } }

    private let circle = GlyphBadgeFillLayer()
    private let sheenLayer = CAGradientLayer()
    private let sheenMask = CAShapeLayer()
    /// Carries the glyph's view shadow, so the circle's layer shadow is not doubled.
    private let glyphHost = GlyphBadgeFlippedView()
    private let symbolView = GlyphSymbolView()
    private let characterField = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: shapeWidth, height: diameter) }

    /// The triangle's base is this much wider than its height, as in SF Symbols' triangle.fill.
    static let triangleAspect: CGFloat = 1.12
    static let triangleScale: CGFloat = 1.095
    private var shapeHeight: CGFloat { shape == .triangle ? diameter * Self.triangleScale : diameter }
    private var shapeWidth: CGFloat { shape == .triangle ? shapeHeight * Self.triangleAspect : diameter }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        circle.shadowColor = NSColor.black.cgColor
        layer?.addSublayer(circle)
        sheenLayer.colors = [NSColor.white.withAlphaComponent(GlyphBadgeSheen.topOpacity).cgColor,
                             NSColor.white.withAlphaComponent(0).cgColor]
        /// The layer is geometry-flipped with the view, so y = 0 is the top.
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 1)
        sheenLayer.mask = sheenMask
        sheenLayer.isHidden = true
        layer?.addSublayer(sheenLayer)
        glyphHost.wantsLayer = true
        glyphHost.shadow = inkShadow?.nsShadow()
        addSubview(glyphHost)
        symbolView.centersVectorBoundsHorizontally = centersSymbolVectorBounds
        characterField.isBezeled = false
        characterField.drawsBackground = false
        glyphHost.addSubview(symbolView)
        glyphHost.addSubview(characterField)
        applyContent()
        applyCircleShadow()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func layout() {
        super.layout()
        let disc = CGRect(x: (bounds.width - shapeWidth) / 2, y: (bounds.height - shapeHeight) / 2,
                          width: shapeWidth, height: shapeHeight)
        /// A true ellipse, as SwiftUI's `Circle` draws, so it matches the SwiftUI `GlyphBadge`. A continuous
        /// capsule is a hair squarer at the diagonals, which read as an uneven edge on dark bands.
        let path = shape == .triangle
            ? Self.roundedTriangle(in: disc, cornerRadius: shapeHeight * 0.14)
            : { let ellipse = CGMutablePath(); ellipse.addEllipse(in: disc); return ellipse }()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        /// Sublayers added by hand keep a contents scale of 1 and draw blurred, rough edges on a
        /// Retina screen; they take the window's.
        let backingScale = unsafe window?.backingScaleFactor ?? 2
        for layer in [circle, sheenLayer, sheenMask] where layer.contentsScale != backingScale {
            layer.contentsScale = backingScale
            if layer === circle { layer.setNeedsDisplay() }
        }
        /// The fill draws into its own bounds, so it gets a margin for a shape that reaches past the view's.
        let margin: CGFloat = 4
        /// `addPath(_:transform:)` takes the transform by value, unlike `copy(using:)`'s unsafe pointer.
        let fillPath = CGMutablePath()
        fillPath.addPath(path, transform: CGAffineTransform(translationX: margin, y: margin))
        circle.frame = bounds.insetBy(dx: -margin, dy: -margin)
        circle.path = fillPath
        circle.shadowPath = fillPath
        sheenLayer.frame = bounds
        sheenMask.frame = bounds
        sheenMask.path = path
        CATransaction.commit()
        /// On a triangle the glyph drops toward the base (y is down: the view is flipped).
        glyphHost.frame = shape == .triangle ? bounds.offsetBy(dx: 0, dy: (shapeHeight * 0.12).rounded()) : bounds
        symbolView.frame = glyphHost.bounds
        /// The label rule (see the type's notes), rounded in window pixels as SwiftUI rounds.
        let size = characterField.intrinsicContentSize
        let textWidth = min(size.width, bounds.width)
        let height = characterLineHeight ?? size.height
        let scale = unsafe window?.backingScaleFactor ?? 2
        let origin = convert(NSPoint.zero, to: nil)
        let windowHeight = unsafe window?.contentView?.bounds.height ?? 0
        let top = windowHeight - origin.y
        func x(_ v: CGFloat) -> CGFloat { ((origin.x + v) * scale + 0.5).rounded(.down) / scale - origin.x }
        func y(_ v: CGFloat) -> CGFloat { ((top + v) * scale + 0.5).rounded(.down) / scale - top }
        let left = x((bounds.width - textWidth) / 2 - 2), upper = y((bounds.height - height) / 2)
        characterField.frame = CGRect(x: left, y: upper,
                                      width: x((bounds.width - textWidth) / 2 + textWidth + 2) - left,
                                      height: y((bounds.height + height) / 2) - upper)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    /// A triangle, apex up in this flipped view, with its three corners rounded.
    private static func roundedTriangle(in rect: CGRect, cornerRadius r: CGFloat) -> CGPath {
        let apex = CGPoint(x: rect.midX, y: rect.minY)
        let right = CGPoint(x: rect.maxX, y: rect.maxY)
        let left = CGPoint(x: rect.minX, y: rect.maxY)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addArc(tangent1End: right, tangent2End: apex, radius: r)
        path.addArc(tangent1End: apex, tangent2End: left, radius: r)
        path.addArc(tangent1End: left, tangent2End: right, radius: r)
        path.closeSubpath()
        return path
    }

    private func applyContent() {
        switch content {
        case let .symbol(name, weight, pointSize):
            symbolView.pointSize = pointSize ?? GlyphBadgeSymbol.glyphSize(forDiameter: diameter)
            symbolView.weight = weight
            symbolView.symbolName = name
            symbolView.isHidden = false
            characterField.isHidden = true
        case let .character(text, font):
            characterField.stringValue = text
            characterField.font = font
            characterField.isHidden = false
            symbolView.isHidden = true
        case .none:
            symbolView.isHidden = true
            characterField.isHidden = true
        }
        needsLayout = true
        applyColors()
    }

    private func applyCircleShadow() {
        let circleShadow = circleShadow?.resolved(diameter: diameter)
        circle.shadowOpacity = Float(circleShadow?.opacity ?? 0)
        circle.shadowRadius = circleShadow?.radius ?? 0
        circle.shadowOffset = CGSize(width: 0, height: circleShadow?.offsetY ?? 0)
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            circle.fillColor = fillColor?.cgColor
            circle.isHidden = fillColor == nil
        }
        sheenLayer.isHidden = !sheen || fillColor == nil
        symbolView.tint = ink
        characterField.textColor = ink
    }
}

// MARK: - GlyphSymbolView

/// An SF Symbol drawn where SwiftUI would draw `Image(systemName:)` at the same font, to the
/// device pixel. AppKit's own placement (an NSImageView's, or the image's size) lands up to
/// half a point off, which shows beside SwiftUI.
///
/// Vertically it centers the symbol's vector bounds, rounded to the device pixel. Horizontally
/// it centers the alignment rectangle's width, as SwiftUI does for an Image in a frame, or,
/// with `centersVectorBoundsHorizontally`, the vector bounds, as it does in a ZStack.
/// The vector bounds come from an 8× raster of the symbol, rounded out to the half point, and
/// are cached per symbol, size and weight.
class GlyphSymbolView: NSView {
    var symbolName: String? { didSet { if symbolName != oldValue { needsDisplay = true } } }
    /// The font the symbol is drawn at, as `.font(.system(size:weight:))` sets it on an Image.
    var pointSize: CGFloat = 11 { didSet { if pointSize != oldValue { needsDisplay = true } } }
    var weight: NSFont.Weight = .regular { didSet { if weight != oldValue { needsDisplay = true } } }
    var tint: NSColor = .secondaryLabelColor { didSet { needsDisplay = true } }
    /// Centers the symbol's vector bounds horizontally too, as SwiftUI does for an Image
    /// centered in a ZStack (a badge), rather than its alignment rectangle, as it does in a frame.
    var centersVectorBoundsHorizontally = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    private struct Symbol {
        let image: NSImage
        /// The symbol's vector bounds within `image`, top-left origin, in points.
        let bounds: CGRect
    }
    private struct Key: Hashable { let name: String; let pointSize: CGFloat; let weight: CGFloat }
    @MainActor private static var cache: [Key: Symbol] = [:]

    @MainActor private static func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> Symbol? {
        let key = Key(name: name, pointSize: pointSize, weight: weight.rawValue)
        if let cached = cache[key] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        /// The vector bounds, from an 8x raster's coverage, rounded out to the half point.
        let scale: CGFloat = 8
        let w = Int(image.size.width * scale), h = Int(image.size.height * scale)
        guard let context = unsafe CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
              let cg = unsafe image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        /// Read the coverage back as bounds-checked Data rather than through the context's raw
        /// pointer, and step rows by the bitmap's actual bytesPerRow (Core Graphics may pad it).
        guard let raster = context.makeImage(), let cfData = raster.dataProvider?.data else { return nil }
        let data = cfData as Data
        let stride = raster.bytesPerRow
        guard stride >= w, data.count >= stride * (h - 1) + w else { return nil }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where data[y * stride + x] > 64 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        /// Rows are top-down in the context's memory.
        func down(_ v: Int) -> CGFloat { (CGFloat(v) / scale * 2).rounded(.down) / 2 }
        func up(_ v: Int) -> CGFloat { (CGFloat(v) / scale * 2).rounded(.up) / 2 }
        let bounds = CGRect(x: down(minX), y: down(minY), width: up(maxX + 1) - down(minX), height: up(maxY + 1) - down(minY))
        let symbol = Symbol(image: image, bounds: bounds)
        cache[key] = symbol
        return symbol
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let symbolName, let symbol = Self.symbol(symbolName, pointSize: pointSize, weight: weight) else { return }
        let scale = unsafe window?.backingScaleFactor ?? 2
        func pixel(_ v: CGFloat) -> CGFloat { (v * scale + 0.5).rounded(.down) / scale }
        let b = symbol.bounds
        let align = symbol.image.alignmentRect
        let x = centersVectorBoundsHorizontally
            ? pixel((bounds.width - b.width) / 2) - b.minX
            : pixel((bounds.width - align.width) / 2) - align.minX
        let origin = CGPoint(x: x, y: pixel((bounds.height - b.height) / 2) - b.minY)
        let rect = NSRect(origin: origin, size: symbol.image.size)
        /// Replace the black with the tint, keeping its coverage, in an image of its own: a .sourceIn fill
        /// on the view's backing, at a rect off the pixel grid, could leave a dark seam in the glyph.
        Self.tinted(symbol.image, tint).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                                              respectFlipped: true, hints: nil)
    }

    /// Nonisolated so the drawing handler is too: NSImage may run it on whatever thread draws the
    /// image, and a handler inheriting the view's main-actor isolation would trap off the main thread.
    private nonisolated static func tinted(_ image: NSImage, _ tint: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { r in
            image.draw(in: r)
            tint.set()
            r.fill(using: .sourceIn)
            return true
        }
    }
}

/// `GlyphBadgeView`'s fill: a path filled by Core Graphics. A `CAShapeLayer` is filled by the
/// compositor with coarser antialiasing, which left the circle's edge visibly rough.
///
/// `nonisolated`, as `CALayer` itself is, so its overrides match in a project whose default
/// isolation is the main actor — where they would otherwise fail to compile.
nonisolated final class GlyphBadgeFillLayer: CALayer {
    /// Set at every layout, and drawn by the CPU, so only a change draws it again.
    var path: CGPath? { didSet { if path != oldValue { setNeedsDisplay() } } }
    var fillColor: CGColor? { didSet { if fillColor != oldValue { setNeedsDisplay() } } }

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func draw(in ctx: CGContext) {
        guard let path, let fillColor else { return }
        ctx.setShouldAntialias(true)
        ctx.addPath(path)
        ctx.setFillColor(fillColor)
        ctx.fillPath()
    }
}

/// A flipped, otherwise plain view: `GlyphBadgeView`'s glyph host, so its NSShadow's
/// offset points down.
final class GlyphBadgeFlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - ━━━━━━━━━━ 6. ListTables ━━━━━━━━━━
///
/// Reorderable list tables for SwiftUI forms, drawn in AppKit: rounded inset bands on alternating
/// colors, a trailing "Add new…" row, circle buttons, drag to reorder, bulk import, and popovers
/// that edit the rows. The types live in the `ListTableKit` namespace.
///
/// Two kinds of list, one machine underneath:
///   • `ListTableKit.InlineList` — short strings edited in place, in a field inside the row (names, tags).
///   • `ListTableKit.PopoverList<Entry>` — any `Equatable` entry, edited in a popover opened by a click on the row.
///     The app draws the rows (`EntryCell`, or the kit's one-line label) and supplies the popovers' SwiftUI content.
///
/// The app supplies everything that is its own: popover content (editor, bulk import), the row cells of a custom
/// table, the field class and its suggestions, colors and copy. The kit owns the table, its scroll view, the drag,
/// the circle buttons, the popover lifetime, the duplicate prompt, the container chrome, the add-row reveal, and the
/// height animation (with the shrink hold the enclosing scroll view needs).
///
/// Why AppKit. SwiftUI `List` rows are NSHostingViews, each with a full SwiftUI layout pass: profiled in Release,
/// the first scroll into a form with several lists dropped about 25 frames of 12–76 ms. An AppKit row is a few plain
/// views; rows are still built only as they come into view, just cheaply.
///
/// Hosting. Wrap the scroll view's content in `ListTableKit.ShrinkRoot` and settle `ListTableKit.PendingCommits`
/// before saving (a popover's commit lands after its close animation). Without the root the lists work, but a removal
/// near the end of the scroll document jumps instead of sliding.

enum ListTableKit {}

// MARK: - Metrics

extension ListTableKit {
    /// Row geometry every list shares.
    enum Metrics {
        /// Height of a row's content, excluding its vertical insets.
        static let rowContentHeight: CGFloat = 20
        static let rowVerticalInset: CGFloat = 2
        /// The inset style's padding inside the table, split top and bottom.
        static let listPadding: CGFloat = 20
        static let rowTotalHeight: CGFloat = rowContentHeight + rowVerticalInset * 2
        /// A row's insets, for a SwiftUI List laid out to match.
        static let rowInsets = EdgeInsets(top: rowVerticalInset, leading: 0, bottom: rowVerticalInset, trailing: 0)
        /// A circle button's disc; with its 2 pt shadow margin on each side it is exactly `rowContentHeight`.
        static let circleDiameter: CGFloat = 16
        /// Glyph sizes: stroke symbols (pencil, minus), the plus, the xmark, the filled clipboard.
        static let circleGlyphSize: CGFloat = 10
        static let plusGlyphSize: CGFloat = 9.5
        static let xmarkGlyphSize: CGFloat = plusGlyphSize - 1.5
        static let importGlyphSize: CGFloat = 9
        /// One circle button and the 8 pt that follows it.
        static let controlSpan: CGFloat = circleDiameter + 4 + 8
        /// `.squareBezel`'s own text inset, mirrored by a label in the same slot so text doesn't move into editing.
        static let fieldTextInset: CGFloat = 3
        /// Height of a table that encloses `rowCount` rows (entries plus the add row).
        static func listHeight(rowCount: Int) -> CGFloat { CGFloat(rowCount) * rowTotalHeight + listPadding }
        /// The bottom strip revealed after growth: the add row and the table's bottom padding.
        static let addRowRevealHeight: CGFloat = rowTotalHeight + listPadding / 2
        static let addRowRevealClearance: CGFloat = 8
    }

    /// Per-symbol glyph corrections, measured against SwiftUI's drawing of the same buttons. Negative moves left
    /// and up.
    enum GlyphOffset {
        static let standard = CGSize(width: 0, height: -0.5)
        static let plus = CGSize.zero
        static let minus = CGSize(width: -0.25, height: -0.25)
        static let xmark = CGSize.zero
        static let clipboard = CGSize(width: 0, height: -1.0)
    }

    /// Colors and copy a list draws with.
    struct Appearance {
        var addFill: NSColor = .systemGreen
        var deleteFill: NSColor = .systemRed
        var secondaryFill: NSColor = NSColor(Color.gray.opacity(0.5))
        var addPrompt = "Add new…"
        var atCapacity = "Maximum entries reached. Remove some to add more."
        var duplicateTitle = "Add Duplicate?"
        var duplicateMessage = "This exact item already exists in the table and will be added again."
        var duplicateConfirm = "Add Anyway"
    }
}

// MARK: - Pending Commits

extension ListTableKit {
    /// A popover's commit waits out the popover's close animation (an NSPopover tracks its anchor until it is gone,
    /// so a row count changing under it makes it chase the row). The commits are kept here until they run, so a save
    /// can run them first (`settlePending()`).
    @MainActor
    enum PendingCommits {
        /// Slightly longer than NSPopover's close animation.
        private static let closeDuration: Duration = .milliseconds(220)
        private static var pending: [(id: UInt64, commit: @MainActor () -> Void)] = []
        private static var nextID: UInt64 = 0
        private static var promptRaised = false

        /// Runs `commit` once a closing popover has finished animating away.
        static func afterClose(_ commit: @escaping @MainActor () -> Void) { schedule(commit, after: closeDuration) }

        /// Runs `commit` on the next main-actor turn (a write behind an alert's transaction).
        static func nextTurn(_ commit: @escaping @MainActor () -> Void) { schedule(commit, after: nil) }

        private static func schedule(_ commit: @escaping @MainActor () -> Void, after delay: Duration?) {
            nextID &+= 1
            let id = nextID
            pending.append((id, commit))
            Task { @MainActor in
                if let delay { try? await Task.sleep(for: delay) }
                guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
                pending.remove(at: index).commit()
            }
        }

        /// A list whose commit stopped at its duplicate prompt says so; read by `settlePending()`.
        static func noteDeferredPrompt() { promptRaised = true }

        /// Runs every pending commit now, in order. Returns `true` when one raised its duplicate prompt instead of
        /// writing: the value is not in the model yet, so the caller should not save.
        @discardableResult
        static func settlePending() -> Bool {
            promptRaised = false
            while !pending.isEmpty { pending.removeFirst().commit() }
            defer { promptRaised = false }
            return promptRaised
        }

        #if DEBUG
        static var pendingCount: Int { pending.count }
        #endif
    }
}

// MARK: - Height Animation and Shrink Hold

extension ListTableKit {
    /// A list's own writes that change its row count run inside this animation, timed like NSTableView's row insert
    /// and remove, so the content below slides with the rows. Writes from outside (a revert, a switch) stay instant.
    @MainActor
    enum HeightAnimation {
        static let duration = 0.25
        static let animation = Animation.easeInOut(duration: duration)
        /// Until when a list's height animation runs, for hosts that relay a height a pass later and want to animate
        /// that too.
        private(set) static var activeUntil: CFTimeInterval = 0
        static var isActive: Bool { CACurrentMediaTime() < activeUntil }

        static func write(resizing: Bool, _ body: () -> Void) {
            guard resizing else { body(); return }
            activeUntil = CACurrentMediaTime() + duration
            withAnimation(animation, body)
        }
    }

    /// Keeps the enclosing scroll document at its height through an animated removal, so the content below a list
    /// slides up instead of jumping. SwiftUI reports the shorter height at once; the hosted root would then animate
    /// centered in an already-shorter host. A minimum-height constraint holds the document for the animation;
    /// `ShrinkRoot` places the content at the top of the held frame, lowered by the anchor when the person is
    /// scrolled near the end. When the hold ends, the offset moves by the lowering in the same pass.
    @MainActor @Observable
    final class ShrinkHold {
        private(set) var anchor = ShrinkAnchor.top

        @ObservationIgnored private weak var scrollView: NSScrollView?
        @ObservationIgnored private var constraint: NSLayoutConstraint?
        @ObservationIgnored private var heldHeight: CGFloat = 0
        @ObservationIgnored private var generation = 0

        /// Called just before the animated write that removes rows. `list` is any view inside the scroll document.
        func begin(from list: NSView?) {
            guard let sv = list?.enclosingScrollView, let document = sv.documentView else { return }
            if constraint == nil {
                let clip = sv.contentView
                heldHeight = document.frame.height
                let offset = max(0, clip.bounds.origin.y)
                anchor = ShrinkAnchor(slack: max(0, heldHeight - clip.bounds.height - offset), offset: offset)
                let hold = document.heightAnchor.constraint(greaterThanOrEqualToConstant: heldHeight)
                hold.isActive = true
                constraint = hold
                scrollView = sv
            }
            /// A second removal inside the hold extends it.
            generation &+= 1
            let current = generation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(HeightAnimation.duration * 1000) + 60))
                guard let self, self.generation == current else { return }
                self.release()
            }
        }

        private func release() {
            guard let constraint else { return }
            constraint.isActive = false
            self.constraint = nil
            guard let sv = scrollView, let document = sv.documentView else { anchor = .top; return }
            let clip = sv.contentView
            let held = clip.bounds.origin.y
            sv.layoutSubtreeIfNeeded()
            let lift = anchor.lowering(frameHeight: heldHeight, contentHeight: document.frame.height)
            anchor = .top
            let maxY = max(0, document.frame.height - clip.bounds.height)
            let y = min(max(0, held - lift), maxY)
            if abs(y - clip.bounds.origin.y) > 0.25 {
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
                sv.reflectScrolledClipView(clip)
            }
        }
    }

    /// Root of a scroll view's content: top-placed, lowered by the hold's anchor while a removal is held, and the
    /// hold handed to the lists inside.
    struct ShrinkRoot<Content: View>: View {
        let hold: ShrinkHold
        let content: Content

        var body: some View {
            ShrinkAnchoredLayout(anchor: hold.anchor) { content }
                .environment(\.listTableShrinkHold, hold)
        }
    }

    fileprivate struct ShrinkAnchoredLayout: SwiftUI.Layout {
        var anchor: ShrinkAnchor

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
            /// Exactly the height offered: a root taller than its host in an animated growth is centered in it, so
            /// the content jumped down by half the growth. An unspecified height passes the natural one through.
            let height = proposal.height.flatMap { $0.isFinite && $0 < 1e7 ? $0 : nil } ?? ideal.height
            return CGSize(width: proposal.width ?? ideal.width, height: height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard let subview = subviews.first else { return }
            let ideal = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let lowered = anchor.lowering(frameHeight: bounds.height, contentHeight: ideal.height)
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + lowered), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

extension EnvironmentValues {
    /// The shrink hold of the scroll view a list sits in (`ListTableKit.ShrinkRoot`); nil elsewhere.
    @Entry var listTableShrinkHold: ListTableKit.ShrinkHold?
}

// MARK: - Hosted Popover

extension ListTableKit {
    /// A transient, animated popover hosting `content`, sized before it is shown: unsized, it opened small and grew
    /// once SwiftUI laid the content out, and its arrow slid along the anchor during the open animation.
    @MainActor
    static func hostedPopover<Content: View>(_ content: Content,
                                             delegate: any NSPopoverDelegate) -> (NSPopover, NSHostingController<Content>) {
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        host.view.layoutSubtreeIfNeeded()
        let popover = NSPopover()
        popover.contentSize = host.view.fittingSize
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = delegate
        popover.contentViewController = host
        return (popover, host)
    }
}

// MARK: - Table View

extension ListTableKit {
    /// The lists' NSTableView: a drop indicator between rows (an accent line with a ring at its leading end), and
    /// presses in the inset margins beside a row clear the selection and go no further.
    final class TableView: NSTableView {
        private(set) var dropIndicator: DropIndicatorView?

        /// The list's container, whose area the background fills, as the scroll view it replaces did.
        weak var host: NSView?

        /// A table fills past its last row (alternating stripes included) down to the visible area of its enclosing
        /// clip view, which, with no scroll view of the list's own, is the page's. Kept to the container's area: the
        /// table's own frame can end before it, and the padding below the last row keeps the table's fill.
        override func drawBackground(inClipRect clipRect: NSRect) {
            let area = host.map { convert($0.bounds, from: $0) } ?? bounds
            let rect = clipRect.intersection(area)
            if !rect.isEmpty { super.drawBackground(inClipRect: rect) }
        }

        /// Places the drop indicator on the boundary above `row`; `numberOfRows` means below the last row.
        func showDropIndicator(aboveRow row: Int) {
            guard numberOfRows > 0, numberOfColumns > 0 else { hideDropIndicator(); return }
            let y = row < numberOfRows ? rect(ofRow: row).minY : rect(ofRow: numberOfRows - 1).maxY
            let reference = min(row, numberOfRows - 1)
            let minX = frameOfCell(atColumn: 0, row: reference).minX
            let maxX = frameOfCell(atColumn: numberOfColumns - 1, row: reference).maxX
            let height = DropIndicatorView.height
            let frame = NSRect(x: minX - DropIndicatorView.circleDiameter / 2, y: y - height / 2,
                               width: maxX - minX + DropIndicatorView.circleDiameter / 2, height: height)
            let indicator = dropIndicator ?? {
                let view = DropIndicatorView(frame: frame)
                addSubview(view)
                dropIndicator = view
                return view
            }()
            if indicator.frame != frame { indicator.frame = frame }
            /// Row views added while scrolling would otherwise cover it.
            if subviews.last !== indicator { addSubview(indicator, positioned: .above, relativeTo: nil) }
            indicator.isHidden = false
        }

        func hideDropIndicator() { dropIndicator?.isHidden = true }

        /// Modifier keys must not narrow the move-only mask (Option would make it .copy, and the drop be refused).
        override func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            super.draggingExited(sender)
            hideDropIndicator()
        }

        /// No super call: NSTableView does not implement draggingEnded(_:), and calling it raises.
        override func draggingEnded(_ sender: any NSDraggingInfo) {
            hideDropIndicator()
        }

        override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
            super.concludeDragOperation(sender)
            hideDropIndicator()
        }

        #if DEBUG
        /// Full reloads so far, for tests: a drop must animate, not reload.
        private(set) var fullReloadCount = 0
        override func reloadData() {
            fullReloadCount += 1
            super.reloadData()
        }
        #endif

        override func menu(for event: NSEvent) -> NSMenu? { nil }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if row(at: point) >= 0, column(at: point) < 0 {
                if !selectedRowIndexes.isEmpty { deselectAll(nil) }
                return
            }
            super.mouseDown(with: event)
        }
    }

    final class DropIndicatorView: NSView {
        static let circleDiameter: CGFloat = 6
        static let lineWidth: CGFloat = 2
        static let height: CGFloat = circleDiameter + lineWidth

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.controlAccentColor.setStroke()
            let midY = bounds.midY
            let circle = NSRect(x: Self.lineWidth / 2, y: midY - Self.circleDiameter / 2,
                                width: Self.circleDiameter, height: Self.circleDiameter)
            let ring = NSBezierPath(ovalIn: circle)
            ring.lineWidth = Self.lineWidth
            ring.stroke()
            let line = NSBezierPath()
            line.move(to: NSPoint(x: circle.maxX + Self.lineWidth / 2, y: midY))
            line.line(to: NSPoint(x: bounds.maxX, y: midY))
            line.lineWidth = Self.lineWidth
            line.lineCapStyle = .round
            line.stroke()
        }
    }

    /// The row view of a list whose rows open their editor: its selection draws always emphasized (the popover is
    /// the key window), so the accent highlight shows and the cells' text turns white.
    final class SelectedRowView: NSTableRowView {
        static let identifier = NSUserInterfaceItemIdentifier("ListTableKit.SelectedRowView")

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            identifier = Self.identifier
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

        override var isEmphasized: Bool {
            get { true }
            set { super.isEmphasized = true }
        }
    }
}

// MARK: - Host View

extension ListTableKit {
    /// A list's view: the table, at the container's full size (the table is always its rows' full height).
    ///
    /// Deliberately not a scroll view. A list never scrolls itself, and nested inside the page's scroll view a scroll
    /// view of its own took part of every gesture that started over it (measured: an inner scroll view with nothing to
    /// scroll swallowed 70 of 110 pt of a gesture), so it needed a scroll-wheel monitor to pass gestures on. Every such
    /// monitor has to guess where a gesture belongs from the events it happens to see, and each guess that went wrong
    /// left scrolling dead over the lists. With no scroll view here, AppKit delivers the gesture itself: the table
    /// does not handle scroll events, so they travel up the responder chain to the page's scroll view, which takes the
    /// whole gesture (latching included) exactly as it does over any other content on the page.
    final class HostView: NSView {
        var onWindowChange: (() -> Void)?

        override var isFlipped: Bool { true }

        /// Clips, as the scroll view it replaces did. A table fills the space past its last row with its background
        /// (alternating rows included) down to the visible area of its enclosing clip view, which is now the page's;
        /// views do not clip by default since macOS 14, so unclipped, the list's background covered the whole page.
        override init(frame: NSRect) {
            super.init(frame: frame)
            clipsToBounds = true
            /// Layer-backed descendants draw into sublayers that `clipsToBounds` alone does not mask.
            wantsLayer = true
            layer?.masksToBounds = true
        }

        /// The table's base fill, under its whole area. The table's own base stops short of the padding below the last
        /// row, and in Dark Mode the alternate stripe is white at 5% opacity, so a stripe there sat on the sheet's
        /// background instead of the table's. Opaque and the same color as the table's, so doubling it changes nothing.
        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            layer?.backgroundColor = NSColor.alternatingContentBackgroundColors[0].cgColor
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?()
        }

        override func layout() {
            super.layout()
            for subview in subviews where subview.frame != bounds { subview.frame = bounds }
        }
    }
}

// MARK: - Row Text and Layout

extension ListTableKit {
    /// A row's one-line label: 12 pt, truncating at the tail. NSTextField's label cell draws its text 2 pt in from
    /// its frame, which SwiftUI's Text does not, so `place` puts the frame that much further out.
    @MainActor
    enum RowText {
        static let font = NSFont.systemFont(ofSize: 12)
        static let cellInset: CGFloat = 2

        static func label(color: NSColor = .labelColor, font: NSFont = font) -> NSTextField {
            let label = NSTextField(labelWithString: "")
            label.font = font
            label.textColor = color
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.cell?.truncatesLastVisibleLine = true
            return label
        }

        /// Places `label` so its text starts at `x` and may run `width`, centered on `midY`, aligned within the width
        /// by `align` (0 leading, 0.5 center, 1 trailing). `container` is the label's superview.
        static func place(_ label: NSTextField, x: CGFloat, width: CGFloat, midY: CGFloat, align: CGFloat = 0,
                          scale: CGFloat, in container: NSView) {
            func pixel(_ v: CGFloat) -> CGFloat { (v * scale).rounded(.toNearestOrAwayFromZero) / scale }
            let size = label.intrinsicContentSize
            let textWidth = min(size.width, max(0, width))
            let height = size.height
            let frameX = RowLayout.snapX(x + (width - textWidth) * align - cellInset, in: container, scale: scale)
            label.frame = NSRect(x: frameX, y: pixel(midY - height / 2), width: textWidth + 2 * cellInset, height: height)
        }
    }

    @MainActor
    enum RowLayout {
        /// The band a row's content sits in (`Metrics.rowContentHeight`), centered in the row.
        static func band(in bounds: NSRect) -> NSRect {
            NSRect(x: 0, y: (bounds.height - Metrics.rowContentHeight) / 2,
                   width: bounds.width, height: Metrics.rowContentHeight)
        }

        /// `x`, in `view`'s coordinates, moved onto the window's pixel grid (a row can start on a fractional x).
        static func snapX(_ x: CGFloat, in view: NSView?, scale: CGFloat) -> CGFloat {
            let origin = view?.convert(NSPoint.zero, to: nil).x ?? 0
            return ((origin + x) * scale).rounded(.toNearestOrAwayFromZero) / scale - origin
        }

        /// Places `buttons` (trailing first) right to left from `trailing`, `spacing` apart, centered on `midY`;
        /// returns where the leftmost one starts, less `spacing`.
        static func placeTrailing(_ buttons: [CircleButton], from trailing: CGFloat, midY: CGFloat,
                                  spacing: CGFloat = 8) -> CGFloat {
            var x = trailing
            let side = CircleButton.side
            for button in buttons where !button.isHidden {
                x -= side
                button.frame = NSRect(x: x, y: midY - side / 2, width: side, height: side)
                x -= spacing
            }
            return x
        }
    }
}

// MARK: - Circle Button

extension ListTableKit {
    /// A disc over a window-background backing, with a soft drop shadow and a bold white glyph with its own shadow;
    /// darkened while pressed, gray and faded while disabled, accent while active. Its frame keeps a 2 pt shadow
    /// margin on every side.
    @MainActor
    final class CircleButton: NSButton {
        static let diameter = Metrics.circleDiameter
        static let shadowMargin: CGFloat = 2
        static let side = diameter + shadowMargin * 2
        private static let disabledFill = NSColor(Color.gray.opacity(0.5))
        /// SwiftUI's `Color.accentColor`, which is not quite `controlAccentColor`.
        private static var activeFill: NSColor { NSColor(Color.accentColor) }
        private static let pressedDarkening: CGFloat = 0.18
        private static let disabledDarkening: CGFloat = 0.4
        private static let disabledOpacity: CGFloat = 0.6

        /// AppKit sets the cell's highlight while the mouse is down inside the button, and clears it when it leaves.
        private final class PressCell: NSButtonCell {
            override func highlight(_ flag: Bool, withFrame cellFrame: NSRect, in controlView: NSView) {
                super.highlight(flag, withFrame: cellFrame, in: controlView)
                (controlView as? CircleButton)?.pressed = flag
            }
        }

        override class var cellClass: AnyClass? {
            get { PressCell.self }
            set {}
        }

        private let disc = CALayer()
        private let backing = CAShapeLayer()
        private let fillLayer = CAShapeLayer()
        private let glyph = GlyphView()

        private var fill: NSColor = .gray
        private var isActive = false
        private var glyphOffset: CGSize = .zero
        fileprivate var pressed = false { didSet { if pressed != oldValue { applyColors() } } }

        override var isFlipped: Bool { true }
        override var intrinsicContentSize: NSSize { NSSize(width: Self.side, height: Self.side) }

        init() {
            super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
            title = ""
            isBordered = false
            setButtonType(.momentaryChange)
            imagePosition = .noImage
            focusRingType = .none
            wantsLayer = true
            layer?.masksToBounds = false
            disc.shadowColor = NSColor.black.cgColor
            disc.shadowOpacity = 0.35
            disc.shadowRadius = 1.5
            disc.shadowOffset = CGSize(width: 0, height: 1)
            disc.addSublayer(backing)
            disc.addSublayer(fillLayer)
            layer?.addSublayer(disc)
            glyph.weight = .bold
            glyph.tint = .white
            /// Falls 0.5 pt above the glyph, as SwiftUI draws a button's glyph shadow inside a List row.
            glyph.glyphShadow = GlyphBadgeShadow(opacity: 0.7, radius: 0.8, offsetY: 0.5).nsShadow()
            glyph.wantsLayer = true
            addSubview(glyph)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

        func configure(symbol: String, fill: NSColor, glyphSize: CGFloat, glyphOffset: CGSize,
                       isActive: Bool = false, isEnabled: Bool = true, help: String? = nil) {
            glyph.symbolName = symbol
            glyph.pointSize = glyphSize
            self.fill = fill
            self.isActive = isActive
            self.glyphOffset = glyphOffset
            self.isEnabled = isEnabled
            if let help, toolTip != help {
                toolTip = help
                setAccessibilityLabel(help)
            }
            needsLayout = true
            applyColors()
        }

        override var isEnabled: Bool { didSet { if isEnabled != oldValue { applyColors() } } }

        override func layout() {
            super.layout()
            let rect = CGRect(x: Self.shadowMargin, y: Self.shadowMargin, width: Self.diameter, height: Self.diameter)
            let path = CGMutablePath()
            path.addEllipse(in: CGRect(origin: .zero, size: rect.size))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            disc.frame = rect
            disc.shadowPath = path
            backing.frame = disc.bounds
            backing.path = path
            fillLayer.frame = disc.bounds
            fillLayer.path = path
            CATransaction.commit()
            glyph.frame = rect
            glyph.offset = glyphOffset
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyColors()
        }

        private func applyColors() {
            let resolved: NSColor = !isEnabled ? Self.disabledFill : (isActive ? Self.activeFill : fill)
            let dimmed = pressed || !isEnabled
            let darkening = !isEnabled ? Self.disabledDarkening : Self.pressedDarkening
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            effectiveAppearance.performAsCurrentDrawingAppearance {
                backing.fillColor = NSColor.windowBackgroundColor.cgColor
                fillLayer.fillColor = (dimmed ? Self.darkened(resolved, by: darkening) : resolved).cgColor
            }
            CATransaction.commit()
            /// Pressed darkens the glyph with the disc; disabled leaves it white, under the button's fade alone.
            glyph.tint = pressed && isEnabled ? NSColor(white: 1 - Self.pressedDarkening, alpha: 1) : .white
            alphaValue = isEnabled ? 1 : Self.disabledOpacity
        }

        private static func darkened(_ color: NSColor, by amount: CGFloat) -> NSColor {
            guard let srgb = color.usingColorSpace(.sRGB) else { return color }
            let factor = max(0, 1 - amount)
            return NSColor(srgbRed: srgb.redComponent * factor, green: srgb.greenComponent * factor,
                           blue: srgb.blueComponent * factor, alpha: srgb.alphaComponent)
        }
    }

    /// A row's symbol, placed where SwiftUI's Image places it: centered horizontally on its alignment rect and
    /// vertically on its image frame, on the window's pixel grid.
    @MainActor
    final class GlyphView: NSView {
        var symbolName: String? { didSet { if symbolName != oldValue { image = nil; needsDisplay = true } } }
        var pointSize: CGFloat = 10 { didSet { if pointSize != oldValue { image = nil; needsDisplay = true } } }
        var weight: NSFont.Weight = .bold { didSet { if weight != oldValue { image = nil; needsDisplay = true } } }
        var tint: NSColor = .white { didSet { if tint != oldValue { tintedImage = nil; needsDisplay = true } } }
        /// Added to the centered position before it is rounded again toward the top left.
        var offset: CGSize = .zero { didSet { if offset != oldValue { needsDisplay = true } } }
        /// Drawn with the symbol, in device space (positive up) in every hierarchy.
        var glyphShadow: NSShadow? { didSet { needsDisplay = true } }
        private var image: NSImage? { didSet { tintedImage = nil } }
        private var tintedImage: NSImage?

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let symbolName else { return }
            if image == nil {
                image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
            }
            guard let image else { return }
            let scale = unsafe window?.backingScaleFactor ?? 2
            let origin = convert(NSPoint.zero, to: nil)
            let windowHeight = unsafe window?.contentView?.bounds.height ?? 0
            let top = windowHeight - origin.y
            func round(_ v: CGFloat, bias: CGFloat) -> CGFloat { (v * scale - bias).rounded(.toNearestOrAwayFromZero) / scale }
            func pixelX(_ v: CGFloat, offset: CGFloat) -> CGFloat {
                let centered = round(origin.x + v, bias: 0)
                return (offset == 0 ? centered : round(centered + offset, bias: 0.01)) - origin.x
            }
            func pixelY(_ v: CGFloat, offset: CGFloat) -> CGFloat {
                let centered = round(top + v, bias: 0)
                return (offset == 0 ? centered : round(centered + offset, bias: 0.01)) - top
            }
            let size = image.size
            let align = image.alignmentRect
            let rect = NSRect(x: pixelX((bounds.width - align.width) / 2 - align.minX, offset: offset.width),
                              y: pixelY((bounds.height - size.height) / 2, offset: offset.height),
                              width: size.width, height: size.height)
            let tint = self.tint
            let tinted = tintedImage ?? NSImage(size: size, flipped: false) { r in
                image.draw(in: r)
                tint.set()
                r.fill(using: .sourceIn)
                return true
            }
            tintedImage = tinted
            NSGraphicsContext.saveGraphicsState()
            glyphShadow?.set()
            tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

// MARK: - Table Controller

extension ListTableKit {
    /// A list's data source and delegate: `entryCount` entries and the trailing add row. Subclasses supply the cells
    /// and the model writes; this class owns the table, the reorder drag and the one popover a list shows at a time.
    @MainActor
    class TableController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSPopoverDelegate {
        private static let rowType = NSPasteboard.PasteboardType("ListTableKit.row")

        private(set) weak var table: TableView?
        private(set) weak var hostView: HostView?
        private var outerScrollObserver: (any NSObjectProtocol)?
        /// The enclosing scroll view's hold, from the environment.
        var shrinkHold: ShrinkHold?

        /// Called after a write that grew the list, so the add row is scrolled back into view.
        var onGrew: () -> Void = {}
        /// Called when a write stopped at the duplicate prompt.
        var onDuplicatePrompt: (DuplicatePrompt) -> Void = { _ in }

        required override init() { super.init() }

        /// A controller's own write: animated when the row count changes, and held through a removal.
        func writeResizing(from oldCount: Int, to newCount: Int, _ body: () -> Void) {
            HeightAnimation.write(resizing: newCount != oldCount) {
                /// Inside the animation: the anchor lowers the content when scrolled to the end, and that movement
                /// must ride the same animation as the removal.
                if newCount < oldCount { shrinkHold?.begin(from: hostView) }
                body()
            }
        }

        /// What the open popover belongs to, so its button or row shows it.
        enum PopoverOwner: Equatable {
            case entry(Int)
            case add
            case bulkImport
        }
        private(set) var popover: NSPopover?
        private(set) var popoverOwner: PopoverOwner?
        private weak var popoverAnchor: NSView?
        /// While a popover is open: closes it on a press inside the list (the table's tracking loop takes presses a
        /// transient popover would otherwise close on).
        private var pressMonitor: Any?

        // MARK: Subclass hooks

        var entryCount: Int { 0 }
        func cell(for tableView: NSTableView, row: Int) -> NSView? { nil }
        func refresh(_ cell: NSView, row: Int) {}
        /// Moves the entry at `from` to the pre-move index `to` (onMove semantics) and writes it out.
        func moveEntry(from: Int, to: Int) {}
        /// Every open field or popover closes before a move or a scroll of the enclosing view.
        func closeEditors() { closePopover() }
        /// True for a list whose rows open their editor with a click (selected while it is open). Rows are never
        /// selected by the press, so a press still starts a drag; the editor opens on the mouse-up.
        var opensEntryOnClick: Bool { false }
        func openEntry(row: Int, from anchor: NSView) {}

        // MARK: View

        func makeView() -> HostView {
            let hostView = HostView()

            let table = TableView()
            table.headerView = nil
            table.style = .inset
            table.usesAlternatingRowBackgroundColors = true
            table.backgroundColor = NSColor.alternatingContentBackgroundColors[0]
            table.gridStyleMask = []
            table.selectionHighlightStyle = .none
            table.allowsEmptySelection = true
            table.intercellSpacing = .zero
            table.rowHeight = Metrics.rowTotalHeight
            table.usesAutomaticRowHeights = false
            table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            table.focusRingType = .none
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("value"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.registerForDraggedTypes([Self.rowType])
            table.setDraggingSourceOperationMask(.move, forLocal: true)
            /// The indicator marks the drop; rows slide only on the drop.
            table.draggingDestinationFeedbackStyle = .none
            if opensEntryOnClick {
                /// Selection is set only by `presentPopover`. The action is the single click, sent on the mouse-up and
                /// not after a drag.
                table.selectionHighlightStyle = .regular
                table.target = self
                table.action = #selector(tableClicked(_:))
            }
            table.dataSource = self
            table.delegate = self
            table.host = hostView
            hostView.addSubview(table)
            hostView.onWindowChange = { [weak self] in self?.observeOuterScroll() }
            self.hostView = hostView
            self.table = table
            table.reloadData()
            return hostView
        }

        func tearDown() {
            closePopover()
            if let outerScrollObserver { NotificationCenter.default.removeObserver(outerScrollObserver) }
            outerScrollObserver = nil
        }

        /// A popover is pinned to where its anchor was, so a scroll of the enclosing view closes the editors.
        private func observeOuterScroll() {
            if let outerScrollObserver { NotificationCenter.default.removeObserver(outerScrollObserver) }
            outerScrollObserver = nil
            guard let clip = hostView?.enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            outerScrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.outerScrolled() }
            }
        }

        func outerScrolled() {
            if popover?.isShown == true { closeEditors() }
        }

        // MARK: Rows

        var addRow: Int { entryCount }

        func reloadAll() { table?.reloadData() }

        func refreshRows(_ rows: [Int]) {
            guard let table else { return }
            for row in Set(rows) where row >= 0 && row < table.numberOfRows {
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) { refresh(cell, row: row) }
            }
        }

        func insertEntryRow(at row: Int) {
            table?.insertRows(at: IndexSet(integer: row), withAnimation: .effectFade)
            refreshRows(Array(row..<entryCount + 1))
        }

        func removeEntryRow(at row: Int) {
            table?.removeRows(at: IndexSet(integer: row), withAnimation: .effectFade)
            refreshRows(Array(row..<entryCount + 1))
        }

        func row(of view: NSView) -> Int? {
            guard let table else { return nil }
            let row = table.row(for: view)
            return row >= 0 ? row : nil
        }

        // MARK: NSTableViewDataSource / Delegate

        func numberOfRows(in tableView: NSTableView) -> Int { entryCount + 1 }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            cell(for: tableView, row: row)
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard opensEntryOnClick else { return nil }
            return tableView.makeView(withIdentifier: SelectedRowView.identifier, owner: nil) as? SelectedRowView
                ?? SelectedRowView()
        }

        @objc private func tableClicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            /// A row already open is left as it is (a second click, or the second half of a double click).
            guard row >= 0, row < entryCount, popoverOwner != .entry(row) else { return }
            guard let anchor = sender.view(atColumn: 0, row: row, makeIfNecessary: false) else { return }
            openEntry(row: row, from: anchor)
        }

        /// A press on what opened the popover (its row, or its button) keeps it open: AppKit may ask on the press's
        /// mouse-down or its mouse-up, so both count.
        private func pressIsOnOwner(_ event: NSEvent? = NSApp.currentEvent) -> Bool {
            guard let owner = popoverOwner, let table,
                  let event, event.type == .leftMouseDown || event.type == .leftMouseUp
            else { return false }
            guard let content = event.window?.contentView, table.isDescendant(of: content) else { return false }
            switch owner {
            case .entry(let row):
                guard opensEntryOnClick else { return false }
                let point = table.convert(event.locationInWindow, from: nil)
                return table.row(at: point) == row && table.visibleRect.contains(point)
            case .add, .bulkImport:
                guard let anchor = popoverAnchor, anchor.isDescendant(of: content), !anchor.isHiddenOrHasHiddenAncestor
                else { return false }
                /// Within the button's bounds, not only its visible rect: views don't clip to their bounds, and a
                /// small button's visible rect can span the whole row.
                let point = anchor.convert(event.locationInWindow, from: nil)
                return anchor.bounds.contains(point) && anchor.visibleRect.contains(point)
            }
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                       willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            closeEditors()
        }

        // MARK: Reordering

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard row < entryCount else { return nil }
            let item = NSPasteboardItem()
            item.setString(String(row), forType: Self.rowType)
            return item
        }

        func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard (info.draggingSource as? NSTableView) === tableView, row <= entryCount else {
                (tableView as? TableView)?.hideDropIndicator()
                return []
            }
            if dropOperation == .on { tableView.setDropRow(row, dropOperation: .above) }
            (tableView as? TableView)?.showDropIndicator(aboveRow: row)
            return .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            guard let value = info.draggingPasteboard.pasteboardItems?.first?.string(forType: Self.rowType),
                  let from = Int(value) else { return false }
            return move(from: from, to: row)
        }

        /// The drop's effect, in onMove's terms: the row slides to its place, animated, then the model is written.
        @discardableResult
        func move(from: Int, to row: Int) -> Bool {
            guard from >= 0, from < entryCount, row >= 0, row <= entryCount else { return false }
            closeEditors()
            let destination = from < row ? row - 1 : row
            guard destination != from else { return true }
            if let table {
                table.beginUpdates()
                table.moveRow(at: from, to: destination)
                table.endUpdates()
            }
            moveEntry(from: from, to: row)
            refreshRows(Array(min(from, destination)...max(from, destination)))
            return true
        }

        // MARK: Popovers

        /// Shows `content` beside `anchor`, arrow on its trailing side, replacing any other popover of this list. A
        /// press on what opened it does nothing; a press anywhere else closes it.
        func presentPopover<Content: View>(_ content: Content, from anchor: NSView, owner: PopoverOwner) {
            guard popoverOwner != owner else { return }
            closePopover()
            let (popover, _) = ListTableKit.hostedPopover(content, delegate: self)
            self.popover = popover
            popoverOwner = owner
            popoverAnchor = anchor
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
            installPressMonitor()
            if opensEntryOnClick, case .entry(let row) = owner {
                table?.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            refreshOwnerRow(owner)
        }

        /// The owner loses its highlight as the close starts. The popover is let go of first, so its later close
        /// notice is ignored (a notice arriving after a second popover opened would clear the new owner).
        func closePopover() {
            guard let popover else { return }
            release(ObjectIdentifier(popover))
            if popover.isShown { popover.close() }
        }

        private func release(_ popover: ObjectIdentifier) {
            guard let current = self.popover, ObjectIdentifier(current) == popover else { return }
            let owner = popoverOwner
            self.popover = nil
            popoverOwner = nil
            popoverAnchor = nil
            if let pressMonitor { NSEvent.removeMonitor(pressMonitor) }
            pressMonitor = nil
            if opensEntryOnClick, let table, !table.selectedRowIndexes.isEmpty { table.deselectAll(nil) }
            if let owner { refreshOwnerRow(owner) }
        }

        private func installPressMonitor() {
            guard pressMonitor == nil else { return }
            pressMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.pressedInWindow(event)
                return event
            }
        }

        private func pressedInWindow(_ event: NSEvent) {
            guard popover != nil, let hostView else { return }
            /// In the host's own window: that window's content holds the host view. Asked that way
            /// rather than through `hostView.window`, which strict memory safety marks unsafe.
            guard let pressWindow = event.window, let content = pressWindow.contentView,
                  hostView.isDescendant(of: content),
                  hostView.visibleRect.contains(hostView.convert(event.locationInWindow, from: nil)),
                  !pressIsOnOwner(event) else { return }
            closePopover()
        }

        nonisolated func popoverShouldClose(_ popover: NSPopover) -> Bool {
            MainActor.assumeIsolated { !pressIsOnOwner() }
        }

        nonisolated func popoverWillClose(_ notification: Notification) {
            guard let closing = (notification.object as? NSPopover).map(ObjectIdentifier.init) else { return }
            MainActor.assumeIsolated { release(closing) }
        }

        private func refreshOwnerRow(_ owner: PopoverOwner) {
            switch owner {
            case .entry(let row): refreshRows([row])
            case .add, .bulkImport: refreshRows([addRow])
            }
        }
    }
}

// MARK: - Duplicates and Import

extension ListTableKit {
    /// A write waiting on the duplicate prompt.
    struct DuplicatePrompt: Identifiable {
        let id = UUID()
        let confirm: () -> Void
    }

    /// The cap-and-replace rule of a bulk import: an empty or over-cap batch is refused whole (never truncated);
    /// otherwise it replaces or appends. Returns the array to write, or nil.
    static func importResult<Entry>(_ incoming: [Entry], into current: [Entry], replacing: Bool,
                                    cap: Int) -> [Entry]? {
        guard !incoming.isEmpty else { return nil }
        if replacing { return incoming.count <= cap ? incoming : nil }
        return current.count + incoming.count <= cap ? current + incoming : nil
    }

    /// What a bulk-import popover is given, and answers through.
    struct ImportRequest<Entry> {
        let itemLabel: String
        let maxItems: Int
        let currentCount: Int
        /// The mode it opens in: replacing at the cap, where appending can do nothing.
        let replaces: Bool
        /// Closes the popover; once it is gone, `resolve` maps the current entries to the imported ones (nil leaves
        /// the list as it is).
        let complete: (_ resolve: @escaping ([Entry]) -> [Entry]?) -> Void
        let cancel: () -> Void
    }

    /// What an entry editor popover is given, and answers through.
    struct EditorRequest<Entry> {
        enum Mode {
            /// A new entry; `number` is its 1-based position.
            case add(number: Int)
            case edit(row: Int, entry: Entry)
        }
        let mode: Mode
        let itemLabel: String
        let confirm: (Entry) -> Void
        let cancel: () -> Void
        /// Present for an edit.
        let delete: (() -> Void)?
    }
}

/// A list's frame: the container chrome, the add-row reveal, the duplicate prompt, and an optional confirmation.
private struct ListContainer<Table: View>: View {
    let rowCount: Int
    let revealToken: Int
    @Binding var duplicatePrompt: ListTableKit.DuplicatePrompt?
    let appearance: ListTableKit.Appearance
    let table: Table

    var body: some View {
        table
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: ListTableKit.Metrics.listHeight(rowCount: rowCount + 1))
            .fieldEdgeChrome(fill: nil, clipsContent: true, insetsInterior: true, shadow: .content)
            .background(AddRowRevealer(token: revealToken))
            .alert(appearance.duplicateTitle,
                   isPresented: Binding(get: { duplicatePrompt != nil },
                                        set: { if !$0 { duplicatePrompt = nil } }),
                   presenting: duplicatePrompt) { pending in
                Button("Cancel", role: .cancel) { duplicatePrompt = nil }
                Button(appearance.duplicateConfirm) {
                    duplicatePrompt = nil
                    pending.confirm()
                }
            } message: { _ in
                Text(appearance.duplicateMessage)
            }
    }
}

// MARK: - Add Row Reveal

/// Scrolls the enclosing scroll view just far enough to bring the list's add row (its container's bottom strip)
/// back into view after the list grows. Paced by a display link, since the growth lands over the following frames;
/// ends when the geometry holds, after about a second, or when something else scrolls.
private struct AddRowRevealer: NSViewRepresentable {
    let token: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        /// Seeded, so a list's first appearance never scrolls.
        context.coordinator.lastToken = token
        return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard context.coordinator.lastToken != token else { return }
        context.coordinator.lastToken = token
        context.coordinator.begin(nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor
    final class Coordinator: NSObject {
        var lastToken: Int?
        private static let steadyFrames = 4
        private static let maxFrames = 60
        private weak var view: NSView?
        private var link: CADisplayLink?
        private var framesLeft = 0
        private var steadyCount = 0
        private var lastGeometry: [CGFloat]?
        private var leftAt: NSPoint?

        func begin(_ view: NSView) {
            self.view = view
            framesLeft = Self.maxFrames
            steadyCount = 0
            lastGeometry = nil
            leftAt = nil
            guard link == nil else { return }
            let link = view.displayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        /// The outermost scroll view: the page's, past any scroll view nested inside it.
        private static func outermostScrollView(of view: NSView) -> NSScrollView? {
            var result: NSScrollView?
            var current: NSView = view
            while let next = current.enclosingScrollView, next !== current {
                result = next
                current = next
            }
            return result
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let view, unsafe view.window != nil,
                  let scrollView = Self.outermostScrollView(of: view),
                  let document = scrollView.documentView else {
                stop()
                return
            }
            let clip = scrollView.contentView
            if let leftAt, clip.bounds.origin != leftAt {
                stop()
                return
            }
            scrollView.layoutSubtreeIfNeeded()
            let container = view.convert(view.bounds, to: document)
            guard container.width > 0, container.height > 0 else {
                stop()
                return
            }
            let strip = min(ListTableKit.Metrics.addRowRevealHeight, container.height)
            let clearance = ListTableKit.Metrics.addRowRevealClearance
            let target = document.isFlipped
                ? CGRect(x: container.minX, y: container.maxY - strip, width: container.width, height: strip + clearance)
                : CGRect(x: container.minX, y: container.minY - clearance, width: container.width, height: strip + clearance)
            document.scrollToVisible(target)
            leftAt = clip.bounds.origin
            let geometry = [container.minY, container.height, document.bounds.height]
            steadyCount = geometry == lastGeometry ? steadyCount + 1 : 0
            lastGeometry = geometry
            framesLeft -= 1
            if steadyCount >= Self.steadyFrames || framesLeft <= 0 { stop() }
        }
    }
}

// MARK: - Table Host

/// A controller configured from a SwiftUI value on every update.
@MainActor
protocol ListTableConfigurable: ListTableKit.TableController {
    associatedtype Input
    func configure(from input: Input)
}

private struct TableHost<Controller: ListTableConfigurable>: NSViewRepresentable {
    let input: Controller.Input

    func makeCoordinator() -> Controller { Controller() }

    func makeNSView(context: Context) -> ListTableKit.HostView {
        context.coordinator.shrinkHold = context.environment.listTableShrinkHold
        context.coordinator.configure(from: input)
        return context.coordinator.makeView()
    }

    func updateNSView(_ nsView: ListTableKit.HostView, context: Context) {
        context.coordinator.shrinkHold = context.environment.listTableShrinkHold
        context.coordinator.configure(from: input)
    }

    static func dismantleNSView(_ nsView: ListTableKit.HostView, coordinator: Controller) {
        coordinator.tearDown()
    }
}

// MARK: - Inline List

extension ListTableKit {
    /// A list of short strings edited in place. Double-click or the pencil edits a row; Return or the pencil saves;
    /// Escape, a click outside the row, or focus leaving discards; Option-Delete or the minus deletes the row (or
    /// cancels an add); a blank save removes the row; a duplicate is confirmed; rows drag to reorder.
    struct InlineList: View {
        @Binding var items: [String]
        let configuration: InlineConfiguration

        @State private var duplicatePrompt: DuplicatePrompt?
        @State private var revealToken = 0

        init(items: Binding<[String]>, configuration: InlineConfiguration) {
            _items = items
            self.configuration = configuration
        }

        var body: some View {
            ListContainer(
                rowCount: items.count, revealToken: revealToken, duplicatePrompt: $duplicatePrompt,
                appearance: configuration.appearance,
                table: TableHost<InlineController>(input: InlineController.Input(
                    items: $items, configuration: configuration,
                    onDuplicatePrompt: { prompt in
                        duplicatePrompt = prompt
                        PendingCommits.noteDeferredPrompt()
                    },
                    onGrew: { revealToken &+= 1 })))
        }
    }

    /// What an inline list is made of.
    struct InlineConfiguration {
        var itemLabel = "Item"
        var maxItems = 30
        var appearance = Appearance()
        /// Folds a value for the duplicate check (nil compares exactly).
        var duplicateKey: ((String) -> String)?
        /// The text a row shows for its value.
        var displayText: (String) -> String = { $0 }
        /// The edit field: the kit's, or a subclass of it.
        var makeField: @MainActor () -> EditField = { EditField(frame: .zero) }
        /// Suggestions on the edit field, if any.
        var companion: FieldCompanionSource?
        var addHelp: (String) -> String = { "Add \($0.lowercased())" }
        var importHelp: (String) -> String = { "Add multiple \($0.lowercased())s from a comma-separated list" }
        /// The bulk-import popover, if the list offers one.
        var importer: ((ImportRequest<String>) -> AnyView)?
    }

    /// The edit field's companion (suggestions): attached when a field opens, told when it closes.
    @MainActor
    protocol FieldCompanion: AnyObject {
        func attach(to field: NSTextField)
        func detach(from field: NSTextField)
        /// The field is about to stop editing.
        func closeMenu(editing field: NSTextField)
        /// Whether the companion takes this command (Escape or Return closing its menu).
        func consumesClosingCommand(_ selector: Selector) -> Bool
        /// The value the field's text stands for: a menu may show a highlighted row as something other than its value.
        func value(of text: String) -> String
    }

    /// Makes a field's companion. `identity` changes when the source changes (the cells rebuild theirs).
    struct FieldCompanionSource {
        let identity: AnyHashable
        let make: @MainActor (_ textChanged: @escaping (String) -> Void,
                              _ chose: @escaping (NSTextField, String) -> Void) -> any FieldCompanion
    }

    /// A field that takes the keyboard when its `focusToken` changes, retrying until it has it: a request made before
    /// the field is in a window, or during a window transition, is dropped silently.
    class EditField: NSTextField {
        private static let maxAttempts = 12

        /// Assigning a new value starts a claim; re-assigning the same value does nothing.
        var focusToken: Int = .min {
            didSet {
                guard focusToken != oldValue else { return }
                beginFocusClaim()
            }
        }

        private var satisfiedToken: Int?
        private var attemptsRemaining = 0
        private var retryScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard unsafe window != nil else { return }
            beginFocusClaim()
        }

        private func beginFocusClaim() {
            guard satisfiedToken != focusToken else { return }
            attemptsRemaining = Self.maxAttempts
            attemptFocus()
        }

        private func attemptFocus() {
            guard satisfiedToken != focusToken, attemptsRemaining > 0 else { return }
            attemptsRemaining -= 1
            guard let window = unsafe window else {
                scheduleRetry()
                return
            }
            if isFirstResponderOrEditing(in: window) {
                satisfiedToken = focusToken
                return
            }
            if window.makeFirstResponder(self), isFirstResponderOrEditing(in: window) {
                satisfiedToken = focusToken
                /// The value is selected, so typing replaces it.
                currentEditor()?.selectAll(nil)
                return
            }
            scheduleRetry()
        }

        private func scheduleRetry() {
            guard !retryScheduled, attemptsRemaining > 0 else { return }
            retryScheduled = true
            /// A run-loop hop, to land after the insertion or window work that made the attempt fail.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.retryScheduled = false
                    self.attemptFocus()
                }
            }
        }

        func isFirstResponderOrEditing(in window: NSWindow) -> Bool {
            if window.firstResponder === self { return true }
            if let editor = currentEditor(), window.firstResponder === editor { return true }
            return false
        }
    }

    /// The inline list's state (which row is open, the draft, the import mode) lives here, so a keystroke touches no
    /// SwiftUI state; only a write to the array goes through the binding.
    @MainActor
    final class InlineController: TableController, ListTableConfigurable {
        struct Input {
            let items: Binding<[String]>
            let configuration: InlineConfiguration
            let onDuplicatePrompt: (DuplicatePrompt) -> Void
            let onGrew: () -> Void
        }

        private(set) var items: [String] = []
        private var writeItems: ([String]) -> Void = { _ in }
        private(set) var configuration = InlineConfiguration()
        private var companionIdentity: AnyHashable?

        private(set) var editingIndex: Int?
        private(set) var isAdding = false
        /// One edit session: the field claims focus once per token.
        private(set) var editSession = 0
        var draftCurrent = ""
        private var draftOriginal = ""
        private var draftResolved = true
        private var clickMonitor: Any?

        var maxItems: Int { configuration.maxItems }
        var canAdd: Bool { items.count < maxItems }
        override var entryCount: Int { items.count }

        func configure(from input: Input) {
            let binding = input.items
            writeItems = { [weak self] new in
                let old = binding.wrappedValue.count
                guard let self else { binding.wrappedValue = new; return }
                self.writeResizing(from: old, to: new.count) { binding.wrappedValue = new }
            }
            configuration = input.configuration
            onDuplicatePrompt = input.onDuplicatePrompt
            onGrew = input.onGrew
            let identity = input.configuration.companion?.identity
            if companionIdentity != identity {
                companionIdentity = identity
                reloadAll()
            }
            let incoming = binding.wrappedValue
            guard incoming != items else { return }
            /// A change from outside (a revert, a restore): open fields close.
            draftResolved = true
            editingIndex = nil
            isAdding = false
            removeClickMonitor()
            closePopover()
            items = incoming
            reloadAll()
        }

        override func tearDown() {
            super.tearDown()
            removeClickMonitor()
        }

        // MARK: Cells

        override func cell(for tableView: NSTableView, row: Int) -> NSView? {
            let cell = (tableView.makeView(withIdentifier: InlineCell.identifier, owner: nil) as? InlineCell)
                ?? InlineCell(controller: self)
            refresh(cell, row: row)
            return cell
        }

        override func refresh(_ cell: NSView, row: Int) {
            guard let cell = cell as? InlineCell else { return }
            if row < items.count {
                cell.showEntry(configuration.displayText(items[row]), raw: items[row], isEditing: editingIndex == row,
                               session: editSession)
            } else {
                cell.showAddRow(isAdding: isAdding, canAdd: canAdd, session: editSession,
                                importIsShown: popoverOwner == .bulkImport)
            }
        }

        private func commit(_ updated: [String]) {
            items = updated
            writeItems(updated)
        }

        // MARK: Editing

        func beginEdit(at index: Int) {
            guard items.indices.contains(index) else { return }
            let previous = openRows()
            draftResolved = true
            isAdding = false
            editingIndex = index
            editSession &+= 1
            seedDraft(items[index])
            refreshRows(previous + [index, addRow])
            installClickMonitor()
        }

        func beginAdd() {
            guard canAdd, !isAdding else { return }
            let previous = openRows()
            draftResolved = true
            editingIndex = nil
            isAdding = true
            editSession &+= 1
            seedDraft("")
            refreshRows(previous + [addRow])
            installClickMonitor()
        }

        private func seedDraft(_ value: String) {
            draftOriginal = value
            draftCurrent = value
            draftResolved = false
        }

        /// Return or the pencil.
        func submit(session: Int) {
            guard session == editSession, !draftResolved else { return }
            draftResolved = true
            if isAdding {
                closeFields()
                commitAdd(draftCurrent)
            } else if let index = editingIndex {
                let original = draftOriginal
                closeFields()
                commitEdit(at: index, expecting: original, to: draftCurrent)
            }
        }

        /// Escape, a click outside, focus leaving: the draft is discarded.
        func cancel(session: Int) {
            guard session == editSession, !draftResolved else { return }
            draftResolved = true
            if isAdding {
                closeFields()
            } else if let index = editingIndex {
                let original = draftOriginal
                closeFields()
                cancelEdit(at: index, expecting: original)
            }
        }

        /// The minus or Option-Delete: deletes the row being edited, or cancels the add.
        func deleteOrCancel(session: Int) {
            guard session == editSession else { return }
            if isAdding { cancel(session: session); return }
            guard let index = editingIndex else { return }
            draftResolved = true
            closeFields()
            removeItem(at: index)
        }

        private func openRows() -> [Int] {
            var rows: [Int] = []
            if let editingIndex { rows.append(editingIndex) }
            if isAdding { rows.append(addRow) }
            return rows
        }

        private func closeFields() {
            let rows = openRows()
            editingIndex = nil
            isAdding = false
            removeClickMonitor()
            refreshRows(rows + [addRow])
        }

        override func closeEditors() {
            super.closeEditors()
            if editingIndex != nil || isAdding {
                draftResolved = true
                closeFields()
            }
        }

        /// A scroll of the enclosing view closes the import popover only; an open field stays.
        override func outerScrolled() {
            if popover?.isShown == true { closePopover() }
        }

        private func isDuplicate(_ candidate: String, excluding index: Int?) -> Bool {
            let key = configuration.duplicateKey ?? { $0 }
            let wanted = key(candidate)
            return items.indices.contains { $0 != index && key(items[$0]) == wanted }
        }

        private func confirmingDuplicate(_ candidate: String, excluding index: Int?, write: @escaping () -> Void) {
            if isDuplicate(candidate, excluding: index) {
                onDuplicatePrompt(DuplicatePrompt(confirm: write))
            } else {
                write()
            }
        }

        private func commitAdd(_ newValue: String) {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, items.count < maxItems else { return }
            confirmingDuplicate(trimmed, excluding: nil) { [weak self] in self?.appendCommitted(trimmed) }
        }

        private func appendCommitted(_ trimmed: String) {
            guard items.count < maxItems else { return }
            commit(items + [trimmed])
            insertEntryRow(at: items.count - 1)
            onGrew()
        }

        private func commitEdit(at index: Int, expecting original: String, to newValue: String) {
            guard items.indices.contains(index), items[index] == original else { return }
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                removeItem(at: index)
            } else if items[index] != trimmed {
                confirmingDuplicate(trimmed, excluding: index) { [weak self] in
                    self?.applyEdit(at: index, expecting: original, to: trimmed)
                }
            }
        }

        private func applyEdit(at index: Int, expecting original: String, to trimmed: String) {
            guard items.indices.contains(index), items[index] == original else { return }
            var updated = items
            updated[index] = trimmed
            commit(updated)
            refreshRows([index])
        }

        /// An entry that was blank to begin with does not survive being opened and dismissed.
        private func cancelEdit(at index: Int, expecting original: String) {
            guard items.indices.contains(index), items[index] == original,
                  original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            removeItem(at: index)
        }

        private func removeItem(at index: Int) {
            guard items.indices.contains(index) else { return }
            var updated = items
            updated.remove(at: index)
            commit(updated)
            removeEntryRow(at: index)
        }

        override func moveEntry(from: Int, to: Int) {
            var updated = items
            updated.move(fromOffsets: IndexSet(integer: from), toOffset: to)
            commit(updated)
        }

        func doubleClicked(row: Int) {
            if row < items.count {
                if editingIndex != row { beginEdit(at: row) }
            } else if !isAdding, canAdd {
                beginAdd()
            }
        }

        // MARK: Click outside

        /// While a field is open, a click outside its row discards the draft. The click is never consumed.
        private func installClickMonitor() {
            guard clickMonitor == nil else { return }
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.handleClick(event)
                return event
            }
        }

        private func removeClickMonitor() {
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
        }

        private func handleClick(_ event: NSEvent) {
            guard let table, let content = event.window?.contentView, table.isDescendant(of: content) else { return }
            guard let row = editingIndex ?? (isAdding ? addRow : nil),
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) else {
                cancel(session: editSession)
                return
            }
            if !cell.bounds.contains(cell.convert(event.locationInWindow, from: nil)) { cancel(session: editSession) }
        }

        // MARK: Bulk import

        func showImport(from button: NSView) {
            guard let importer = configuration.importer else { return }
            presentPopover(importer(ImportRequest(
                itemLabel: configuration.itemLabel, maxItems: maxItems, currentCount: items.count, replaces: !canAdd,
                complete: { [weak self] resolve in
                    self?.closePopover()
                    PendingCommits.afterClose { self?.commitImport(resolve) }
                },
                cancel: { [weak self] in self?.closePopover() })), from: button, owner: .bulkImport)
        }

        /// Imports what `resolve` makes of the current entries (nil leaves them as they are).
        func commitImport(_ resolve: ([String]) -> [String]?) {
            guard let updated = resolve(items) else { return }
            if editingIndex != nil || isAdding {
                draftResolved = true
                closeFields()
            }
            let grew = updated.count > items.count
            commit(updated)
            reloadAll()
            if grew { onGrew() }
        }

        #if DEBUG
        /// For tests: drives the list as its controls would.
        func testCommitAdd(_ value: String) { beginAdd(); draftCurrent = value; submit(session: editSession) }
        func testEdit(_ index: Int, to value: String) { beginEdit(at: index); draftCurrent = value; submit(session: editSession) }
        func testCancelEdit(_ index: Int, typed value: String) { beginEdit(at: index); draftCurrent = value; cancel(session: editSession) }
        func testDelete(_ index: Int) { beginEdit(at: index); deleteOrCancel(session: editSession) }
        #endif
    }

    /// One inline row: an entry (its text, or its field while editing, then the minus while editing and the pencil)
    /// or the add row (its prompt, or its field while adding, then the import button or the minus, then the plus or
    /// the pencil). Buttons 8 pt apart in a 20 pt band, the text 3 pt in.
    @MainActor
    final class InlineCell: NSTableCellView, NSTextFieldDelegate {
        static let identifier = NSUserInterfaceItemIdentifier("ListTableKit.InlineCell")

        private weak var controller: InlineController?
        private let label = RowText.label()
        private var field: EditField?
        private let minusButton = CircleButton()
        private let middleButton = CircleButton()
        private let primaryButton = CircleButton()

        private var isAddRow = false
        private var isOpen = false
        private var session = 0
        private var companion: (any FieldCompanion)?
        private var companionIdentity: AnyHashable?

        init(controller: InlineController) {
            self.controller = controller
            super.init(frame: .zero)
            identifier = Self.identifier
            addSubview(label)
            for button in [minusButton, middleButton, primaryButton] {
                button.target = self
                addSubview(button)
            }
            minusButton.action = #selector(minusPressed)
            middleButton.action = #selector(middlePressed)
            primaryButton.action = #selector(primaryPressed)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

        private var style: Appearance { controller?.configuration.appearance ?? Appearance() }

        func showEntry(_ text: String, raw: String, isEditing: Bool, session: Int) {
            isAddRow = false
            self.session = session
            label.stringValue = text
            label.textColor = .labelColor
            minusButton.configure(symbol: "minus", fill: style.deleteFill, glyphSize: Metrics.circleGlyphSize,
                                  glyphOffset: GlyphOffset.minus, help: "Delete this entry")
            middleButton.isHidden = true
            primaryButton.configure(symbol: "pencil", fill: style.secondaryFill, glyphSize: Metrics.circleGlyphSize,
                                    glyphOffset: GlyphOffset.standard, isActive: isEditing,
                                    help: isEditing ? "Save this entry" : "Edit this entry")
            setOpen(isEditing, seed: raw)
            needsLayout = true
        }

        func showAddRow(isAdding: Bool, canAdd: Bool, session: Int, importIsShown: Bool) {
            isAddRow = true
            self.session = session
            let configuration = controller?.configuration ?? InlineConfiguration()
            label.stringValue = canAdd ? style.addPrompt : style.atCapacity
            label.textColor = .tertiaryLabelColor
            minusButton.configure(symbol: "minus", fill: style.deleteFill, glyphSize: Metrics.circleGlyphSize,
                                  glyphOffset: GlyphOffset.minus, help: "Cancel this entry")
            middleButton.isHidden = isAdding || configuration.importer == nil
            middleButton.configure(symbol: "list.clipboard.fill", fill: style.secondaryFill,
                                   glyphSize: Metrics.importGlyphSize, glyphOffset: GlyphOffset.clipboard,
                                   isActive: importIsShown, help: configuration.importHelp(configuration.itemLabel))
            primaryButton.configure(symbol: isAdding ? "pencil" : "plus",
                                    fill: isAdding ? style.secondaryFill : style.addFill,
                                    glyphSize: isAdding ? Metrics.circleGlyphSize : Metrics.plusGlyphSize,
                                    glyphOffset: isAdding ? GlyphOffset.standard : GlyphOffset.plus,
                                    isActive: isAdding, isEnabled: isAdding || canAdd,
                                    help: isAdding ? "Save this entry" : configuration.addHelp(configuration.itemLabel))
            setOpen(isAdding, seed: "")
            needsLayout = true
        }

        private func setOpen(_ open: Bool, seed: String) {
            isOpen = open
            minusButton.isHidden = !open
            label.isHidden = open
            if open {
                let field = self.field ?? makeField()
                field.isHidden = false
                if field.focusToken != session {
                    field.stringValue = seed
                    attachCompanion(to: field)
                    field.focusToken = session
                }
            } else if let field, !field.isHidden {
                /// Editing ends before the field hides, so the window's field editor is released with it. The focus
                /// token is left alone: a claim on a hidden field kept the field editor attached to it.
                if field.currentEditor() != nil {
                    companion?.closeMenu(editing: field)
                    field.abortEditing()
                    unsafe window?.makeFirstResponder(nil)
                }
                field.isHidden = true
            }
        }

        /// SwiftUI's `.squareBorder` field.
        private func makeField() -> EditField {
            let field = controller?.configuration.makeField() ?? EditField(frame: .zero)
            field.delegate = self
            field.isBordered = false
            field.isBezeled = true
            field.bezelStyle = .squareBezel
            field.drawsBackground = true
            field.isEditable = true
            field.isSelectable = true
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.focusRingType = .default
            field.font = .systemFont(ofSize: 12)
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            addSubview(field)
            self.field = field
            return field
        }

        private func attachCompanion(to field: NSTextField) {
            guard let source = controller?.configuration.companion else {
                if let companion { companion.detach(from: field) }
                companion = nil
                companionIdentity = nil
                return
            }
            if companion == nil || companionIdentity != source.identity {
                companion?.detach(from: field)
                companion = source.make(
                    { [weak self] value in self?.controller?.draftCurrent = value },
                    { [weak self] field, value in
                        guard let self, let controller = self.controller else { return }
                        field.stringValue = value
                        controller.draftCurrent = value
                        controller.submit(session: self.session)
                    })
                companionIdentity = source.identity
            }
            companion?.attach(to: field)
        }

        override func layout() {
            super.layout()
            let band = RowLayout.band(in: bounds)
            let scale = unsafe window?.backingScaleFactor ?? 2
            var buttons = [primaryButton]
            if isAddRow { buttons.append(middleButton) }
            buttons.append(minusButton)
            let textEnd = RowLayout.placeTrailing(buttons, from: band.maxX, midY: band.midY)
            let textWidth = max(0, textEnd - band.minX)
            RowText.place(label, x: Metrics.fieldTextInset, width: textWidth - Metrics.fieldTextInset,
                          midY: band.midY, scale: scale, in: self)
            if let field, !field.isHidden {
                let height = field.intrinsicContentSize.height
                field.frame = NSRect(x: 0, y: band.midY - height / 2, width: textWidth, height: height)
            }
        }

        #if DEBUG
        var testPrimaryButton: NSButton { primaryButton }
        var testFieldIsEditing: Bool {
            guard let field, !field.isHidden, let window = unsafe window else { return false }
            return field.isFirstResponderOrEditing(in: window)
        }
        #endif

        /// A double-click edits the row (or opens the add row); a single click passes to the table (a drag).
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2, !isOpen, let controller, let row = controller.row(of: self) {
                controller.doubleClicked(row: row)
                return
            }
            super.mouseDown(with: event)
        }

        @objc private func minusPressed() { controller?.deleteOrCancel(session: session) }

        @objc private func middlePressed() { controller?.showImport(from: middleButton) }

        @objc private func primaryPressed() {
            guard let controller else { return }
            if isOpen {
                if let field, let editor = field.currentEditor() { controller.draftCurrent = value(of: editor.string) }
                controller.submit(session: session)
            } else if isAddRow {
                controller.beginAdd()
            } else if let row = controller.row(of: self) {
                controller.beginEdit(at: row)
            }
        }

        private func value(of text: String) -> String { companion?.value(of: text) ?? text }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            controller?.draftCurrent = field.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            if let field { companion?.closeMenu(editing: field) }
            /// Deferred a turn: a commit or a close has usually resolved the session already.
            let session = self.session
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.controller?.cancel(session: session) }
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if companion?.consumesClosingCommand(commandSelector) == true { return true }
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                controller?.draftCurrent = value(of: textView.string)
                controller?.submit(session: session)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                controller?.cancel(session: session)
                return true
            case #selector(NSResponder.deleteWordBackward(_:))
                where NSApp.currentEvent?.modifierFlags.contains(.option) == true:
                controller?.deleteOrCancel(session: session)
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - Popover List

extension ListTableKit {
    /// A list of entries edited in popovers: a click on a row (on the mouse-up, so a press still drags) selects it
    /// and opens its editor; the add row's plus opens the editor empty; a duplicate is confirmed; rows drag to
    /// reorder; bulk import; an optional Clear button (confirmed); a scroll of the enclosing view closes any popover.
    struct PopoverList<Entry: Equatable>: View {
        @Binding var entries: [Entry]
        let configuration: PopoverConfiguration<Entry>

        @State private var duplicatePrompt: DuplicatePrompt?
        @State private var revealToken = 0
        @State private var clearAction: (() -> Void)?

        init(entries: Binding<[Entry]>, configuration: PopoverConfiguration<Entry>) {
            _entries = entries
            self.configuration = configuration
        }

        var body: some View {
            let container = ListContainer(
                rowCount: entries.count, revealToken: revealToken, duplicatePrompt: $duplicatePrompt,
                appearance: configuration.appearance,
                table: TableHost<PopoverController<Entry>>(input: PopoverController<Entry>.Input(
                    entries: $entries, configuration: configuration,
                    onDuplicatePrompt: { prompt in
                        duplicatePrompt = prompt
                        PendingCommits.noteDeferredPrompt()
                    },
                    onGrew: { revealToken &+= 1 },
                    onClearRequest: { clearAction = $0 })))
            if let clear = configuration.clear {
                container.alert(clear.title, isPresented: Binding(get: { clearAction != nil },
                                                                   set: { if !$0 { clearAction = nil } })) {
                    Button("Cancel", role: .cancel) { clearAction = nil }
                    Button(clear.confirmTitle, role: .destructive) {
                        clearAction?()
                        clearAction = nil
                    }
                } message: {
                    Text(clear.message)
                }
            } else {
                container
            }
        }
    }

    /// What a popover list is made of.
    struct PopoverConfiguration<Entry: Equatable> {
        var itemLabel = "Item"
        var maxItems = 30
        var appearance = Appearance()
        /// The entry rows.
        var entryCell: EntryCell<Entry>
        /// The editor popover's content.
        var editor: (EditorRequest<Entry>) -> AnyView
        /// The bulk-import popover, if the list offers one.
        var importer: ((ImportRequest<Entry>) -> AnyView)?
        var addHelp: (String) -> String = { "Add \($0.lowercased())" }
        var importHelp: (String) -> String = { "Add multiple \($0.lowercased())s from a comma-separated list" }
        /// A confirmed Clear button in the add row.
        var clear: Clear?
        var addRowLayout = AddRowLayout()
        /// The value an editor's result is written as; nil rejects it (a blank).
        var normalize: (Entry) -> Entry? = { $0 }
        /// Whether an update that changes nothing still goes through (it may raise the duplicate prompt).
        var commitsUnchangedUpdate = false
        /// Whether `candidate` repeats an entry other than the one at `excluding`.
        var isDuplicate: (_ candidate: Entry, _ entries: [Entry], _ excluding: Int?) -> Bool = { candidate, entries, excluding in
            entries.indices.contains { $0 != excluding && entries[$0] == candidate }
        }
        /// Whether two entries are the same one, for a delete whose row moved meanwhile.
        var isSameEntry: (Entry, Entry) -> Bool = { $0 == $1 }
        /// Every array the list writes passes through here (a table that keeps its entries in a canonical form).
        var canonical: ([Entry]) -> [Entry] = { $0 }

        struct Clear {
            /// The button shows from this many entries on.
            var minimumCount = 2
            var help = "Clear all entries"
            var title = "Clear Table?"
            var message: String
            var confirmTitle = "Clear Table"
        }

        /// Where the add row's prompt sits, and where the Clear button goes (a table with columns lines them up).
        struct AddRowLayout {
            /// The prompt's leading edge, given the entry count.
            var textLeading: (Int) -> CGFloat = { _ in Metrics.fieldTextInset }
            /// Space kept free before the buttons while the list can grow.
            var trailingReserve: CGFloat = 0
            /// The Clear button's leading edge.
            var clearButtonX: CGFloat = 0
        }
    }

    /// How a popover list draws its entry rows.
    struct EntryCell<Entry> {
        let identifier: NSUserInterfaceItemIdentifier
        let make: @MainActor () -> NSView
        /// Shows `entry` at `row`. Selected rows have an emphasized background style (white text).
        let show: @MainActor (_ cell: NSView, _ entry: Entry, _ row: Int) -> Void

        /// A one-line label of `text(entry)`.
        @MainActor static func label(_ text: @escaping @MainActor (Entry) -> String) -> Self {
            EntryCell(identifier: LabelCell.identifier, make: { LabelCell() },
                      show: { cell, entry, _ in (cell as? LabelCell)?.show(text(entry)) })
        }
    }

    /// A one-line entry row.
    @MainActor
    final class LabelCell: NSTableCellView {
        static let identifier = NSUserInterfaceItemIdentifier("ListTableKit.LabelCell")
        private let label = RowText.label()

        init() {
            super.init(frame: .zero)
            identifier = Self.identifier
            addSubview(label)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

        func show(_ text: String) {
            if label.stringValue != text { label.stringValue = text }
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let band = RowLayout.band(in: bounds)
            let scale = unsafe window?.backingScaleFactor ?? 2
            RowText.place(label, x: Metrics.fieldTextInset, width: max(0, band.maxX - Metrics.fieldTextInset),
                          midY: band.midY, scale: scale, in: self)
        }
    }

    @MainActor
    protocol AddRowActions: AnyObject {
        func addPressed(from button: NSView)
        func importPressed(from button: NSView)
        func clearPressed()
    }

    /// The popover list's add row: its prompt, an optional leading Clear button, the import button and the plus.
    @MainActor
    final class AddRowCell: NSTableCellView {
        static let identifier = NSUserInterfaceItemIdentifier("ListTableKit.AddRowCell")

        weak var actions: (any AddRowActions)?
        private let label = RowText.label(color: .tertiaryLabelColor)
        private let importButton = CircleButton()
        private let primaryButton = CircleButton()
        private var clearButton: CircleButton?
        private var textLeading: CGFloat = Metrics.fieldTextInset
        private var trailingReserve: CGFloat = 0
        private var clearButtonX: CGFloat = 0
        private var canAdd = true

        init() {
            super.init(frame: .zero)
            identifier = Self.identifier
            addSubview(label)
            for (button, action) in [(importButton, #selector(importTapped)), (primaryButton, #selector(addTapped))] {
                button.target = self
                button.action = action
                addSubview(button)
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

        func show(canAdd: Bool, appearance: Appearance, addHelp: String,
                  importHelp: String?, clear: (help: String, shown: Bool)?, layout: (textLeading: CGFloat,
                  trailingReserve: CGFloat, clearButtonX: CGFloat), addIsShown: Bool, importIsShown: Bool) {
            self.canAdd = canAdd
            textLeading = layout.textLeading
            trailingReserve = layout.trailingReserve
            clearButtonX = layout.clearButtonX
            let text = canAdd ? appearance.addPrompt : appearance.atCapacity
            if label.stringValue != text { label.stringValue = text }
            if let clear {
                let button = clearButton ?? {
                    let button = CircleButton()
                    button.target = self
                    button.action = #selector(clearTapped)
                    addSubview(button)
                    clearButton = button
                    return button
                }()
                button.configure(symbol: "xmark", fill: appearance.deleteFill, glyphSize: Metrics.xmarkGlyphSize,
                                 glyphOffset: GlyphOffset.xmark, help: clear.help)
                button.isHidden = !clear.shown
            } else {
                clearButton?.isHidden = true
            }
            importButton.isHidden = importHelp == nil
            if let importHelp {
                importButton.configure(symbol: "list.clipboard.fill", fill: appearance.secondaryFill,
                                       glyphSize: Metrics.importGlyphSize, glyphOffset: GlyphOffset.clipboard,
                                       isActive: importIsShown, help: importHelp)
            }
            primaryButton.configure(symbol: "plus", fill: appearance.addFill, glyphSize: Metrics.plusGlyphSize,
                                    glyphOffset: GlyphOffset.plus, isActive: addIsShown, isEnabled: canAdd,
                                    help: addHelp)
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let band = RowLayout.band(in: bounds)
            let scale = unsafe window?.backingScaleFactor ?? 2
            let midY = band.midY
            var textEnd = RowLayout.placeTrailing([primaryButton, importButton], from: band.maxX, midY: midY)
            if canAdd { textEnd -= trailingReserve }
            let side = CircleButton.side
            clearButton?.frame = NSRect(x: RowLayout.snapX(clearButtonX, in: self, scale: scale),
                                        y: midY - side / 2, width: side, height: side)
            let textX = textLeading
            RowText.place(label, x: textX, width: max(0, textEnd - textX), midY: midY, scale: scale, in: self)
        }

        @objc private func addTapped() { actions?.addPressed(from: primaryButton) }
        @objc private func importTapped() { actions?.importPressed(from: importButton) }
        @objc private func clearTapped() { actions?.clearPressed() }
    }

    @MainActor
    final class PopoverController<Entry: Equatable>: TableController, ListTableConfigurable, AddRowActions {
        struct Input {
            let entries: Binding<[Entry]>
            let configuration: PopoverConfiguration<Entry>
            let onDuplicatePrompt: (DuplicatePrompt) -> Void
            let onGrew: () -> Void
            let onClearRequest: (@escaping () -> Void) -> Void
        }

        private(set) var entries: [Entry] = []
        private var writeEntries: ([Entry]) -> Void = { _ in }
        private(set) var configuration: PopoverConfiguration<Entry>?
        private var onClearRequest: (@escaping () -> Void) -> Void = { _ in }

        var maxItems: Int { configuration?.maxItems ?? 0 }
        var canAdd: Bool { entries.count < maxItems }
        override var entryCount: Int { entries.count }
        override var opensEntryOnClick: Bool { true }

        func configure(from input: Input) {
            let binding = input.entries
            writeEntries = { binding.wrappedValue = $0 }
            configuration = input.configuration
            onDuplicatePrompt = input.onDuplicatePrompt
            onGrew = input.onGrew
            onClearRequest = input.onClearRequest
            let incoming = binding.wrappedValue
            guard incoming != entries else { return }
            let oldCount = entries.count
            closePopover()
            entries = incoming
            if oldCount != entries.count { reloadAll() } else { refreshRows(Array(0...entries.count)) }
        }

        // MARK: Cells

        override func cell(for tableView: NSTableView, row: Int) -> NSView? {
            guard let configuration else { return nil }
            if row >= entries.count {
                let cell = (tableView.makeView(withIdentifier: AddRowCell.identifier, owner: nil) as? AddRowCell)
                    ?? AddRowCell()
                cell.actions = self
                refresh(cell, row: row)
                return cell
            }
            let spec = configuration.entryCell
            let cell = tableView.makeView(withIdentifier: spec.identifier, owner: nil) ?? spec.make()
            refresh(cell, row: row)
            return cell
        }

        override func refresh(_ cell: NSView, row: Int) {
            guard let configuration else { return }
            if row < entries.count {
                configuration.entryCell.show(cell, entries[row], row)
            } else if let cell = cell as? AddRowCell {
                let layout = configuration.addRowLayout
                cell.show(canAdd: canAdd, appearance: configuration.appearance,
                          addHelp: configuration.addHelp(configuration.itemLabel),
                          importHelp: configuration.importer == nil ? nil : configuration.importHelp(configuration.itemLabel),
                          clear: configuration.clear.map { ($0.help, entries.count >= $0.minimumCount) },
                          layout: (layout.textLeading(entries.count), layout.trailingReserve, layout.clearButtonX),
                          addIsShown: popoverOwner == .add, importIsShown: popoverOwner == .bulkImport)
            }
        }

        // MARK: Writes

        /// Whether what was written has the rows of `requested`, so that the table can animate to it. A
        /// `canonical` that adds or drops rows leaves nothing to animate, and the table is reloaded.
        @discardableResult
        private func write(_ requested: [Entry]) -> Bool {
            let updated = configuration?.canonical(requested) ?? requested
            let oldCount = entries.count
            entries = updated
            writeResizing(from: oldCount, to: updated.count) { writeEntries(updated) }
            guard updated.count != requested.count else { return true }
            reloadAll()
            return false
        }

        private func confirmingDuplicate(_ candidate: Entry, excluding index: Int?, write: @escaping () -> Void) {
            if configuration?.isDuplicate(candidate, entries, index) == true {
                onDuplicatePrompt(DuplicatePrompt(confirm: write))
            } else {
                write()
            }
        }

        func commitAdd(_ entry: Entry) {
            guard canAdd, let entry = configuration?.normalize(entry) else { return }
            confirmingDuplicate(entry, excluding: nil) { [weak self] in
                guard let self, self.canAdd else { return }
                if self.write(self.entries + [entry]) { self.insertEntryRow(at: self.entries.count - 1) }
                self.onGrew()
            }
        }

        /// Writes `entry` at `index` if the row still holds `original`.
        func commitUpdate(at index: Int, expecting original: Entry, to entry: Entry) {
            guard entries.indices.contains(index), entries[index] == original else { return }
            confirmingDuplicate(entry, excluding: index) { [weak self] in
                guard let self, self.entries.indices.contains(index), self.entries[index] == original else { return }
                var updated = self.entries
                updated[index] = entry
                self.write(updated)
                self.refreshRows([index])
            }
        }

        /// Removes the row if it still holds `original`, else the first row that does (it moved meanwhile).
        func delete(at index: Int, expecting original: Entry) {
            let target: Int
            if entries.indices.contains(index), entries[index] == original {
                target = index
            } else if let configuration, let moved = entries.firstIndex(where: { configuration.isSameEntry($0, original) }) {
                target = moved
            } else {
                return
            }
            var updated = entries
            updated.remove(at: target)
            if write(updated) { removeEntryRow(at: target) }
        }

        override func moveEntry(from: Int, to: Int) {
            var updated = entries
            updated.move(fromOffsets: IndexSet(integer: from), toOffset: to)
            write(updated)
        }

        func clear() {
            closePopover()
            PendingCommits.nextTurn { [weak self] in
                /// Through `write`, so the removal animates and the shrink hold keeps the content below steady.
                guard let self, !self.entries.isEmpty else { return }
                self.write([])
                self.reloadAll()
            }
        }

        func commitImport(_ resolve: ([Entry]) -> [Entry]?) {
            guard let updated = resolve(entries) else { return }
            closePopover()
            let grew = updated.count > entries.count
            write(updated)
            reloadAll()
            if grew { onGrew() }
        }

        // MARK: Popovers

        override func openEntry(row: Int, from anchor: NSView) {
            guard let configuration, entries.indices.contains(row) else { return }
            let original = entries[row]
            presentPopover(configuration.editor(EditorRequest(
                mode: .edit(row: row, entry: original), itemLabel: configuration.itemLabel,
                confirm: { [weak self] entry in
                    self?.closePopover()
                    guard let self, let entry = configuration.normalize(entry),
                          configuration.commitsUnchangedUpdate || entry != original else { return }
                    PendingCommits.afterClose { [weak self] in
                        self?.commitUpdate(at: row, expecting: original, to: entry)
                    }
                },
                cancel: { [weak self] in self?.closePopover() },
                delete: { [weak self] in
                    self?.closePopover()
                    PendingCommits.afterClose { self?.delete(at: row, expecting: original) }
                })), from: anchor, owner: .entry(row))
        }

        func addPressed(from button: NSView) {
            guard let configuration else { return }
            presentPopover(configuration.editor(EditorRequest(
                mode: .add(number: entries.count + 1), itemLabel: configuration.itemLabel,
                confirm: { [weak self] entry in
                    self?.closePopover()
                    PendingCommits.afterClose { self?.commitAdd(entry) }
                },
                cancel: { [weak self] in self?.closePopover() },
                delete: nil)), from: button, owner: .add)
        }

        func importPressed(from button: NSView) {
            guard let configuration, let importer = configuration.importer else { return }
            presentPopover(importer(ImportRequest(
                itemLabel: configuration.itemLabel, maxItems: maxItems, currentCount: entries.count, replaces: !canAdd,
                complete: { [weak self] resolve in
                    self?.closePopover()
                    PendingCommits.afterClose { self?.commitImport(resolve) }
                },
                cancel: { [weak self] in self?.closePopover() })), from: button, owner: .bulkImport)
        }

        func clearPressed() {
            onClearRequest { [weak self] in self?.clear() }
        }
    }
}

// MARK: - ━━━━━━━━━━ 7. Steppers ━━━━━━━━━━
///
///   ValueStepper(value: $discs, in: 1...10)                                  // the number alone
///   ValueStepper(value: $years, in: 1...20, unit: .years)                    // "3 years"
///   ValueStepper(value: $days, in: 7...365, step: 7, unit: .days, aligningWith: [.years, .days])
///   ValueStepper(value: $delay, stops: [1, 2, 5, 10, 30, 60]) { "\($0) s" }  // uneven steps
///   ValueStepper(value: $rating, in: 0...10, clearing: .init(placeholder: "None", isUnset: rating == 0,
///                                                            clear: { rating = 0 }))
///   StepperArrows(onStep: { move(by: $0) }, onDelete: { clear() })           // the arrows alone
///   HStack { … }.stepperChrome()                                             // the box alone
///
/// `ValueStepper` steps by a fixed amount within a range, or from stop to stop. A stepper never
/// wraps and never leaves its range; a value from outside it is brought in by the first step.
/// The label's space is reserved for the widest value it can show, so nothing moves as it steps.
///
/// A field made of several steppers (a date, a time) puts `StepperArrows` beside its own labels,
/// decides in `onStep` what a step does (wrapping included), and wears `stepperChrome`.

// MARK: Chrome

/// The fill of every stepper: the under-page color in dark mode, where the lighter fill would
/// leave placeholder text illegible, and the unemphasized selection color in light mode. Resolved
/// each time it is drawn, so it follows the appearance.
let stepperFillColor = Color(NSColor(name: nil) { appearance in
    var resolved = NSColor.underPageBackgroundColor
    appearance.performAsCurrentDrawingAppearance {
        // Pinned here: a semantic color otherwise resolves against whatever is current later.
        let color = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.underPageBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor
        resolved = color.usingColorSpace(.sRGB) ?? color
    }
    return resolved
})

private let stepperBorderColor = Color(nsColor: .quaternaryLabelColor)

extension View {
    /// The box a stepper sits in: `stepperFillColor` when `filled`, inside a 1 pt border.
    ///
    /// A caller that unfills it while disabled should pass a `@State` copy of `isEnabled` that it
    /// changes without animation, not the environment's value: read directly, the change is
    /// animated along with whatever else the surrounding transaction animates.
    func stepperChrome(filled: Bool = true) -> some View {
        background(RoundedRectangle(cornerRadius: 8).fill(filled ? stepperFillColor : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(stepperBorderColor, lineWidth: 1))
    }
}

// MARK: Units

/// A stepper's unit, singular and plural.
struct StepperUnit: Hashable, Sendable {
    let singular: String
    let plural: String

    init(_ singular: String, _ plural: String) {
        self.singular = singular
        self.plural = plural
    }

    /// The same for every value ("pt").
    init(_ unit: String) { self.init(unit, unit) }

    static let seconds = StepperUnit("second", "seconds")
    static let minutes = StepperUnit("minute", "minutes")
    static let hours = StepperUnit("hour", "hours")
    static let days = StepperUnit("day", "days")
    static let years = StepperUnit("year", "years")
    static let points = StepperUnit("pt")

    func label(for value: Int) -> String { value == 1 ? singular : plural }

    /// "1 second", "5 seconds".
    func text(_ value: Int) -> String { "\(value) \(label(for: value))" }
}

// MARK: ValueStepper

/// A number stepped by the arrows beside it, in the stepper chrome.
struct ValueStepper: View {
    /// A stepper whose value can be missing: what shows then, and how it comes and goes.
    struct Clearing {
        /// Shown while the value is unset.
        let placeholder: String
        let isUnset: Bool
        /// Whether the placeholder is dimmed, as a field nobody has filled in yet.
        let dimsPlaceholder: Bool
        /// The value that the first step on an unset field commits, in place of stepping. Nil
        /// steps from the value as it is.
        let activation: Int?
        /// Unsets the value: the Delete key while the arrows have the focus.
        let clear: () -> Void

        init(placeholder: String, isUnset: Bool, dimsPlaceholder: Bool = false, activation: Int? = nil,
             clear: @escaping () -> Void) {
            self.placeholder = placeholder
            self.isUnset = isUnset
            self.dimsPlaceholder = dimsPlaceholder
            self.activation = activation
            self.clear = clear
        }
    }

    enum Steps {
        case range(ClosedRange<Int>, by: Int)
        /// In ascending order.
        case stops([Int])

        /// The value one step up or down from `value`: itself when there is nowhere to go.
        func next(from value: Int, up: Bool) -> Int {
            switch self {
            case .range(let range, let step):
                let (sum, overflow) = value.addingReportingOverflow(up ? step : -step)
                let target = overflow ? (up ? Int.max : Int.min) : sum
                return min(max(target, range.lowerBound), range.upperBound)
            case .stops(let stops):
                // A value between two stops goes to the nearer one in that direction; one past
                // the ends comes back to the end.
                if up { return stops.first { $0 > value } ?? stops.last ?? value }
                return stops.last { $0 < value } ?? stops.first ?? value
            }
        }
    }

    @Binding var value: Int
    let steps: Steps
    private let label: Label
    private let clearing: Clearing?
    /// The width of the label, nil to fit the widest value.
    private let width: CGFloat?
    /// Whether the label dims with the control. Off where the change would be swept into an
    /// animation (a carousel that disables the cards beside the current one).
    private let dimsWhenDisabled: Bool

    @Environment(\.isEnabled) private var isEnabled

    /// A number and its unit in columns of their own, or one text for the whole.
    private enum Label {
        case number(unit: StepperUnit?, aligned: [StepperUnit], widest: Int)
        case text((Int) -> String)
    }

    /// Steps by `step` within `range`. Steppers meant to line up name each other's units in
    /// `aligningWith`, and their largest value in `reserving`.
    init(value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, unit: StepperUnit? = nil,
         aligningWith units: [StepperUnit] = [], reserving widest: Int? = nil, width: CGFloat? = nil,
         dimsWhenDisabled: Bool = true, clearing: Clearing? = nil) {
        _value = value
        steps = .range(range, by: max(step, 1))
        let bound = abs(range.lowerBound) > abs(range.upperBound) ? range.lowerBound : range.upperBound
        label = .number(unit: unit, aligned: units + (unit.map { [$0] } ?? []), widest: max(widest ?? bound, bound))
        self.width = width
        self.dimsWhenDisabled = dimsWhenDisabled
        self.clearing = clearing
    }

    /// Steps through `stops`, so that the step can grow with the value.
    init(value: Binding<Int>, stops: [Int], width: CGFloat? = nil, dimsWhenDisabled: Bool = true,
         label: @escaping (Int) -> String) {
        _value = value
        steps = .stops(stops.sorted())
        self.label = .text(label)
        self.width = width
        self.dimsWhenDisabled = dimsWhenDisabled
        clearing = nil
    }

    var body: some View {
        HStack(spacing: 8) {
            labelView
                .foregroundStyle(color)
                // The number changes in place: never animated with what surrounds it, neither as
                // its own content nor by a change of value inside an animating container.
                .contentTransition(.identity)
                .transaction(value: text) { $0.animation = nil }
                .accessibilityHidden(true)
            StepperArrows(accessibilityValue: text, onStep: step, onDelete: clearing?.clear)
        }
        .padding(.leading, 7)
        .padding([.trailing, .vertical], 3)
        .stepperChrome()
    }

    private var isUnset: Bool { clearing?.isUnset ?? false }

    private var color: Color {
        if dimsWhenDisabled && !isEnabled { return Color(nsColor: .disabledControlTextColor) }
        return isUnset && clearing?.dimsPlaceholder == true ? Color(nsColor: .tertiaryLabelColor) : .primary
    }

    /// The whole label, as one string.
    private var text: String {
        if let clearing, clearing.isUnset { return clearing.placeholder }
        switch label {
        case .number(let unit, _, _): return unit?.text(value) ?? "\(value)"
        case .text(let label): return label(value)
        }
    }

    @ViewBuilder
    private var labelView: some View {
        switch label {
        case .number(let unit, let aligned, let widest):
            if let width {
                Text(text).monospacedDigit().lineLimit(1).frame(width: width, alignment: .trailing)
            } else {
                HStack(spacing: 4) {
                    slot(isUnset ? text : "\(value)",
                         widest: [Self.widestText(widest)] + (clearing.map { [$0.placeholder] } ?? []), alignment: .trailing)
                    if let unit {
                        slot(isUnset ? "" : unit.label(for: value),
                             widest: Array(Set(aligned.flatMap { [$0.singular, $0.plural] })), alignment: .leading)
                    }
                }
            }
        case .text(let label):
            if let width {
                Text(text).monospacedDigit().lineLimit(1).frame(width: width, alignment: .trailing)
            } else if case .stops(let stops) = steps {
                slot(text, widest: Array(Set(stops.map(label))), alignment: .trailing)
            }
        }
    }

    /// `text`, in a space as wide as the widest of `samples`, drawn hidden.
    private func slot(_ text: String, widest samples: [String], alignment: Alignment) -> some View {
        ZStack(alignment: alignment) {
            ForEach(samples, id: \.self) { Text($0).hidden() }
            Text(text)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }

    /// As many zeros as `value` has digits, with its sign.
    private static func widestText(_ value: Int) -> String {
        String("\(value)".map { $0.isNumber ? "0" : $0 })
    }

    private func step(_ direction: Int) {
        if isUnset, let activation = clearing?.activation {
            value = activation
            return
        }
        let next = steps.next(from: value, up: direction > 0)
        if next != value { value = next }
    }
}

extension ValueStepper {
    /// An interval in seconds whose step grows with it: by a second to 10 seconds, by 5 to a
    /// minute, by a minute to 10 minutes, then by 5 minutes to an hour.
    static let intervalStops: [Int] = Array(1...10) + Array(stride(from: 15, through: 60, by: 5))
        + Array(2...10).map { $0 * 60 } + Array(stride(from: 15, through: 60, by: 5)).map { $0 * 60 }

    /// An interval as `intervalStops` steps it: seconds to a minute, minutes past that. A value
    /// between the stops shows in whichever unit is whole.
    static func intervalLabel(_ seconds: Int) -> String {
        seconds > 60 && seconds % 60 == 0 ? StepperUnit.minutes.text(seconds / 60) : StepperUnit.seconds.text(seconds)
    }
}

// MARK: StepperArrows

/// A stepper's two arrows: an `NSStepper` that reports the direction of each step and leaves what
/// a step does to `onStep`.
///
/// The control is configured as SwiftUI configures the one inside its own `Stepper`, and costs a
/// fraction of it to make. Its own number is parked at 0 in a range that no click can reach, so a
/// step is reported even at the end of the caller's range, which is what lets a field wrap. A held
/// arrow (or arrow key) keeps stepping.
///
/// `onDelete` is called for the Delete key while the arrows have the keyboard focus. SwiftUI's
/// `onKeyPress` never hears it then: AppKit has the focus.
struct StepperArrows: NSViewRepresentable {
    /// What VoiceOver reads as the stepper's value; without it, the parked 0.
    var accessibilityValue: String?
    /// +1 for the up arrow, -1 for the down arrow.
    let onStep: (Int) -> Void
    var onDelete: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(onStep: onStep) }

    func makeNSView(context: Context) -> ArrowsView {
        let stepper = ArrowsView()
        stepper.minValue = -1_000_000
        stepper.maxValue = 1_000_000
        stepper.doubleValue = 0
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.autorepeat = true
        stepper.isContinuous = true
        stepper.target = context.coordinator
        stepper.action = #selector(Coordinator.stepped(_:))
        stepper.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        stepper.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return stepper
    }

    func updateNSView(_ stepper: ArrowsView, context: Context) {
        // The closures capture the bindings and bounds of the view that made them, so the ones
        // from the first update would go on changing whatever the view showed then.
        context.coordinator.onStep = onStep
        stepper.onDelete = onDelete
        stepper.spokenValue = accessibilityValue
        let size = NSControl.ControlSize(context.environment.controlSize)
        if stepper.controlSize != size { stepper.controlSize = size }
        // A disabled control can stay in the Tab loop, where it reads as the focus vanishing.
        let enabled = context.environment.isEnabled
        if stepper.isEnabled != enabled { stepper.isEnabled = enabled }
        if stepper.refusesFirstResponder == enabled { stepper.refusesFirstResponder = !enabled }
    }

    @MainActor
    final class Coordinator: NSObject {
        var onStep: (Int) -> Void

        init(onStep: @escaping (Int) -> Void) { self.onStep = onStep }

        @objc func stepped(_ sender: NSStepper) {
            let delta = sender.doubleValue
            // Parked again at once: a held arrow can act several times before the next update, and
            // each has to read as one step from 0.
            sender.doubleValue = 0
            if delta != 0 { onStep(delta > 0 ? 1 : -1) }
        }
    }

    final class ArrowsView: NSStepper {
        var onDelete: (() -> Void)?
        var spokenValue: String? {
            didSet {
                guard spokenValue != oldValue, oldValue != nil else { return }
                unsafe NSAccessibility.post(element: self, notification: .valueChanged)
            }
        }

        /// AppKit's size for each control size and appearance. NSStepper answers with a query of
        /// its artwork, on every layout pass of every stepper, and the answer never changes.
        private struct SizeKey: Hashable {
            let controlSize: UInt
            let appearance: NSAppearance.Name
        }
        private static var sizes: [SizeKey: NSSize] = [:]

        override var intrinsicContentSize: NSSize {
            let key = SizeKey(controlSize: controlSize.rawValue, appearance: effectiveAppearance.name)
            if let size = Self.sizes[key] { return size }
            let size = super.intrinsicContentSize
            Self.sizes[key] = size
            return size
        }

        override func keyDown(with event: NSEvent) {
            // Delete, alone. Caps Lock is in the device-independent mask but is nobody's intent.
            let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            if event.keyCode == 51, held.isEmpty, isEnabled, let onDelete {
                onDelete()
            } else {
                super.keyDown(with: event)
            }
        }

        override func accessibilityValue() -> Any? { spokenValue ?? super.accessibilityValue() }
        override func accessibilityValueDescription() -> String? { spokenValue ?? super.accessibilityValueDescription() }
    }
}

// MARK: Control size

extension NSControl.ControlSize {
    /// The AppKit size for a SwiftUI `.controlSize`, so an AppKit-backed control follows the
    /// environment as SwiftUI's own do.
    init(_ size: ControlSize) {
        switch size {
        case .mini: self = .mini
        case .small: self = .small
        case .large, .extraLarge: self = .large
        default: self = .regular
        }
    }
}

// MARK: - ━━━━━━━━━━ 8. TextFields ━━━━━━━━━━
///
/// A single-line text field that silently refuses what it can't hold:
///
///   FilteredTextField(text: $port, filter: .port, alignment: .center, onSubmit: apply)
///   FilteredTextField(text: $delay, filter: .decimal(whole: 2, fraction: 1))
///   FilteredTextField(text: $code, filter: .grouped(digits: 6, by: 2, separator: ":"))
///   FilteredTextField(text: $name, filter: .sanitizing(maxLength: 64, Preferences.sanitizeName),
///                     onEndEditing: { edit in commit(edit.text); return nil })
///
/// The filter runs in a Formatter's `isPartialStringValid`, AppKit's intercept before a change
/// reaches the field: a refused character never appears, not even for a frame, whether typed,
/// pasted, dropped or dictated. There is no alert sound, and the insertion point stays after what
/// was accepted. A full field refuses more; it never pushes out what is already at its end.

// MARK: TextInputFilter

/// What a `FilteredTextField` accepts.
///
/// A field's text is a run of significant characters, its content, and possibly punctuation that
/// the filter puts between them. `map` decides which characters are content, `accepts` which
/// contents are allowed, and `present` adds the punctuation. Text is accepted a character at a
/// time, so `accepts` must allow every beginning of what it allows ("12." on the way to "12.5").
nonisolated struct TextInputFilter: Sendable {
    /// What to do with several characters arriving at once (a paste, a drop).
    enum Insertion: Sendable {
        /// Take whatever of it the filter accepts, as for typing.
        case accept
        /// Replace the field's whole text with this.
        case replace(String)
        /// Leave the field as it was.
        case refuse
    }

    /// The most characters of content the field holds.
    let maxLength: Int
    let map: @Sendable (Character) -> Character?
    let accepts: @Sendable (String) -> Bool
    let present: @Sendable (String) -> String
    /// Looks at what is pasted before it is filtered.
    var insertion: (@Sendable (String) -> Insertion)?
    /// Set for a filter that cleans the text as a whole instead of character by character.
    fileprivate var sanitize: (@Sendable (String) -> String)?

    init(maxLength: Int, map: @escaping @Sendable (Character) -> Character?,
         accepts: @escaping @Sendable (String) -> Bool = { _ in true },
         present: @escaping @Sendable (String) -> String = { $0 },
         insertion: (@Sendable (String) -> Insertion)? = nil) {
        self.maxLength = maxLength
        self.map = map
        self.accepts = accepts
        self.present = present
        self.insertion = insertion
    }

    /// The characters of `allowed`, at most `maxLength`. `lowercases` turns "A" into "a" rather
    /// than refusing it.
    static func characters(_ allowed: Set<Character>, maxLength: Int, lowercases: Bool = false) -> TextInputFilter {
        TextInputFilter(maxLength: maxLength, map: { character in
            if allowed.contains(character) { return character }
            guard lowercases, let lowered = character.lowercased().first, allowed.contains(lowered) else { return nil }
            return lowered
        })
    }

    /// "0" to "9" only: not the other characters Unicode calls numbers ("½", "٣"), which parse
    /// as nothing.
    static let digitCharacters = Set<Character>("0123456789")

    static func digits(_ maxLength: Int) -> TextInputFilter { characters(digitCharacters, maxLength: maxLength) }

    /// A TCP or UDP port: up to five digits.
    static let port = digits(5)

    /// A decimal number with at most this many digits on each side of the period.
    static func decimal(whole: Int, fraction: Int) -> TextInputFilter {
        TextInputFilter(maxLength: whole + fraction + 1,
                    map: { digitCharacters.contains($0) || $0 == "." ? $0 : nil },
                    accepts: { text in
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            return parts.count <= 2 && parts[0].count <= whole && (parts.count < 2 || parts[1].count <= fraction)
        })
    }

    /// Digits with a separator after every `size` of them, as in a time code. The separators are
    /// the field's: they can't be typed or deleted, only the digits around them.
    static func grouped(digits: Int, by size: Int, separator: Character) -> TextInputFilter {
        TextInputFilter(maxLength: digits, map: { digitCharacters.contains($0) ? $0 : nil }, present: { digits in
            var text = ""
            for (index, digit) in digits.enumerated() {
                if index > 0, index % size == 0 { text.append(separator) }
                text.append(digit)
            }
            return text
        })
    }

    /// Text cleaned as a whole by `clean`, for a rule that already exists as a function (one
    /// that also normalizes, or substitutes characters). `clean` must leave clean text as it is.
    static func sanitizing(maxLength: Int = .max, _ clean: @escaping @Sendable (String) -> String) -> TextInputFilter {
        var filter = TextInputFilter(maxLength: maxLength, map: { $0 })
        filter.sanitize = { String(clean($0).prefix(maxLength)) }
        return filter
    }

    /// `text`, as the field would hold it had it been typed in.
    func apply(_ text: String) -> String {
        if let sanitize { return sanitize(text) }
        return present(accepting(text, between: "", and: ""))
    }

    /// The characters of `text` accepted one after another between two pieces of content.
    fileprivate func accepting(_ text: String, between prefix: String, and suffix: String) -> String {
        var taken = ""
        var length = prefix.count + suffix.count
        for character in text {
            // Checked first, so a huge paste costs no more than the field holds.
            guard length < maxLength else { break }
            guard let mapped = map(character) else { continue }
            guard accepts(prefix + taken + String(mapped) + suffix) else { continue }
            taken.append(mapped)
            length += 1
        }
        return taken
    }

    /// An edit's outcome: the text to hold and where the insertion point goes in it. `before`,
    /// `inserted` and `after` are the proposed text, cut around what the edit put in.
    func resolve(before: String, inserted: String, after: String) -> (text: String, caret: Int) {
        if let sanitize { return resolve(sanitize, before: before, inserted: inserted, after: after) }
        let prefix = String(before.compactMap(map)), suffix = String(after.compactMap(map))
        // A paste far longer than the field is taken piece by piece below, which stops when full.
        let isShort = inserted.utf8.count <= 4096
        let middle = isShort ? String(inserted.compactMap(map)) : ""
        func result(_ prefix: String, _ middle: String, _ suffix: String) -> (text: String, caret: Int) {
            // Presented without what follows, for the length up to the insertion point: a
            // separator that only the next character brings on stays behind it.
            (present(prefix + middle + suffix), present(prefix + middle).utf16.count)
        }
        let whole = prefix + middle + suffix
        if isShort, whole.count <= maxLength, accepts(whole) { return result(prefix, middle, suffix) }
        // What was there stays, as far as it is allowed without the piece that is gone.
        var kept = (prefix, suffix)
        if prefix.count + suffix.count > maxLength || !accepts(prefix + suffix) {
            kept.0 = accepting(prefix, between: "", and: "")
            kept.1 = accepting(suffix, between: kept.0, and: "")
        }
        return result(kept.0, accepting(inserted, between: kept.0, and: kept.1), kept.1)
    }

    /// The same for a filter that only cleans whole texts.
    private func resolve(_ sanitize: (String) -> String, before: String, inserted: String,
                         after: String) -> (text: String, caret: Int) {
        let whole = before + inserted + after
        let cleaned = sanitize(whole)
        // In a full field the cleaned text loses its end, not what was typed: take less of that.
        if cleaned.count >= maxLength, !inserted.isEmpty, sanitize(before + after) == before + after {
            let room = maxLength - (before + after).count
            guard room > 0 else { return (before + after, before.utf16.count) }
            let fitting = String(sanitize(inserted).prefix(room))
            let text = sanitize(before + fitting + after)
            return (text, min(sanitize(before + fitting).utf16.count, text.utf16.count))
        }
        return (cleaned, min(sanitize(before + inserted).utf16.count, cleaned.utf16.count))
    }
}

// MARK: Formatter

/// Applies an `TextInputFilter` to every proposed change. One per field: AppKit keeps a field's
/// display state in its formatter, and a shared one mixes the fields' up.
nonisolated final class TextInputFilterFormatter: Formatter, @unchecked Sendable {
    /// Only used on the main thread, as the field is.
    var filter: TextInputFilter

    init(filter: TextInputFilter) {
        self.filter = filter
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    override func string(for obj: Any?) -> String? { obj as? String ?? (obj as? NSNumber)?.stringValue }

    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String,
                                 errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        unsafe obj?.pointee = string as NSString
        return true
    }

    /// True takes the change as it is; false, with the text replaced, takes the replacement.
    override func isPartialStringValid(_ partialStringPtr: AutoreleasingUnsafeMutablePointer<NSString>,
                                       proposedSelectedRange proposedSelRangePtr: NSRangePointer?,
                                       originalString origString: String, originalSelectedRange origSelRange: NSRange,
                                       errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        let proposed = unsafe partialStringPtr.pointee
        let (text, caret) = outcome(proposed: proposed, original: origString as NSString, selection: origSelRange,
                                    caret: unsafe proposedSelRangePtr?.pointee.location)
        if text == proposed as String { return true }
        unsafe partialStringPtr.pointee = text as NSString
        if let pointer = unsafe proposedSelRangePtr { unsafe pointer.pointee = NSRange(location: caret, length: 0) }
        return false
    }

    /// What the field holds after the change, and where its insertion point goes.
    func outcome(proposed: NSString, original: NSString, selection: NSRange, caret: Int?) -> (text: String, caret: Int) {
        // The insertion point follows what was put in, so the inserted text ends there; the text
        // after it is the end of the original, and the rest is what stood before.
        let end = min(max(caret ?? proposed.length, 0), proposed.length)
        let after = proposed.substring(from: end)
        let start = min(Self.commonPrefix(proposed, original, limit: min(end, selection.location)), end)
        let before = proposed.substring(to: start)
        let inserted = proposed.substring(with: NSRange(location: start, length: end - start))
        if inserted.count > 1, let insertion = filter.insertion {
            switch insertion(inserted) {
            case .accept: break
            case .replace(let text):
                let text = filter.apply(text)
                return (text, text.utf16.count)
            case .refuse:
                return (original as String, min(selection.location + selection.length, original.length))
            }
        }
        return filter.resolve(before: before, inserted: inserted, after: after)
    }

    private static func commonPrefix(_ a: NSString, _ b: NSString, limit: Int) -> Int {
        var length = 0
        let limit = min(limit, a.length, b.length)
        while length < limit, a.character(at: length) == b.character(at: length) { length += 1 }
        return length
    }
}

// MARK: Undo

/// Reports an undo or redo in the field while it is being edited: AppKit changes its text then
/// without telling anyone, and what follows the field would go on with the old text.
@MainActor
private final class FieldUndoObserver: NSObject {
    private weak var field: NSTextField?
    private let changed: (NSTextField) -> Void

    init(_ field: NSTextField, changed: @escaping (NSTextField) -> Void) {
        self.field = field
        self.changed = changed
        super.init()
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(undid(_:)), name: name, object: nil)
        }
    }

    @objc private func undid(_ notification: Notification) {
        guard let field, let editor = field.currentEditor(), editor.undoManager === notification.object as? UndoManager else { return }
        changed(field)
    }
}

/// The undo history of a `FilteredTextField`: the texts it held, the latest last. AppKit asks for an
/// `UndoManager`, and registers steps of its own with it, which are ignored.
private final class FieldHistory: UndoManager {
    var current: () -> String = { "" }
    var restore: (String) -> Void = { _ in }
    private var earlier: [String] = []
    private var later: [String] = []
    /// The text after the last change, if that was typing at its end: more of it is undone along
    /// with it, as in any text field.
    private var typed: String?

    override init() {
        super.init()
        disableUndoRegistration()
    }

    func note(from old: String, to new: String) {
        guard old != new else { return }
        // Two characters: one typed, and one that the filter put before it.
        let isTyping = new.hasPrefix(old) && new.count - old.count <= 2
        if !isTyping || typed != old || earlier.isEmpty { earlier.append(old) }
        typed = isTyping ? new : nil
        later = []
    }

    override var canUndo: Bool { !earlier.isEmpty }
    override var canRedo: Bool { !later.isEmpty }

    override func undo() {
        guard let text = earlier.popLast() else { return }
        later.append(current())
        typed = nil
        restore(text)
    }

    override func redo() {
        guard let text = later.popLast() else { return }
        earlier.append(current())
        typed = nil
        restore(text)
    }

    override func undoNestedGroup() { undo() }

    /// AppKit's, for any text put in the field: that of an undo too.
    override func removeAllActions() {}

    func forget() {
        earlier = []
        later = []
        typed = nil
    }
}

// MARK: FilteredTextField

/// A rounded text field that holds what its `filter` accepts, following every keystroke.
struct FilteredTextField: NSViewRepresentable {
    /// How an edit ended.
    struct EndOfEditing {
        let text: String
        /// Whether Tab moved on to the next control, rather than a click elsewhere, Return or
        /// Shift-Tab.
        let advancedByTab: Bool
        /// Whether anything was typed or deleted while the field had the focus.
        let wasEdited: Bool
        let field: NSTextField
    }

    @Binding var text: String
    let filter: TextInputFilter
    var placeholder: String?
    var alignment: NSTextAlignment = .natural
    var font: NSFont = .systemFont(ofSize: NSFont.systemFontSize)
    /// Whether text wider than the field scrolls. Nil: unless it is right-aligned, as a scrolling
    /// field draws a right-aligned placeholder partly out of view as it takes the focus.
    var scrolls: Bool?
    /// Return, when set. Otherwise Return goes on to the window or sheet as usual.
    var onSubmit: (() -> Void)?
    /// Escape, when set; otherwise it goes on too.
    var onCancel: (() -> Void)?
    /// Before the first change of an edit reaches `text`.
    var onBeginEditing: (() -> Void)?
    /// After the last. Text returned here (a completed or restored value) replaces what is there.
    var onEndEditing: ((EndOfEditing) -> String?)?
    /// The field has just taken all the characters it can hold, for moving on to the next one.
    /// See `advance(from:)`.
    var onFill: ((NSTextField) -> Void)?
    /// Takes the keyboard focus once it is in a window, for a field that appears on request.
    var focusesOnAppear = false

    /// Moves the focus to the control after `field`.
    static func advance(from field: NSTextField) {
        guard let window = unsafe field.window else { return }
        if let next = unsafe field.nextValidKeyView { window.makeFirstResponder(next) } else { window.selectKeyView(following: field) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private var isScrollable: Bool { scrolls ?? (alignment != .right) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        if alignment == .right, !isScrollable {
            let cell = RightAlignedCell()
            cell.isEditable = true
            cell.isSelectable = true
            field.cell = cell
        }
        field.formatter = TextInputFilterFormatter(filter: filter)
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.drawsBackground = true
        field.focusRingType = .default
        field.cell?.wraps = false
        field.cell?.isScrollable = isScrollable
        field.lineBreakMode = .byClipping
        field.font = font
        field.alignment = alignment
        field.placeholderString = placeholder
        field.stringValue = text
        field.isEnabled = context.environment.isEnabled
        field.focusesOnAppear = focusesOnAppear
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.onUndo = { [weak coordinator = context.coordinator] in coordinator?.restore($0) }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        (field.formatter as? TextInputFilterFormatter)?.filter = filter
        if field.placeholderString != placeholder { field.placeholderString = placeholder }
        if field.font != font { field.font = font }
        if field.alignment != alignment { field.alignment = alignment }
        let enabled = context.environment.isEnabled
        if field.isEnabled != enabled { field.isEnabled = enabled }
        // A disabled field can stay in the Tab loop, where it reads as the focus vanishing.
        if field.refusesFirstResponder == enabled { field.refusesFirstResponder = !enabled }
        // Text that was typed is never written back into the field being edited: AppKit would
        // reset its editor and lose the insertion point. Text from elsewhere (a refused value put
        // back, a reset) replaces what is there even then.
        if field.stringValue != text, field.currentEditor() == nil || text != coordinator.agreed {
            field.stringValue = text
            field.forgetUndo()
        }
        coordinator.agreed = text
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FilteredTextField
        /// The text as the field and its owner last agreed on it.
        var agreed: String
        /// From the text changing, not from `controlTextDidBeginEditing`, which also only comes
        /// with the first change, and never for a field that Tab just passes through.
        private var wasEdited = false

        init(_ parent: FilteredTextField) {
            self.parent = parent
            agreed = parent.text
        }

        private func publish(_ text: String) {
            agreed = text
            if parent.text != text { parent.text = text }
        }

        func controlTextDidBeginEditing(_ notification: Notification) { parent.onBeginEditing?() }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? Field else { return }
            wasEdited = true
            // An input method's composition isn't text yet, and hasn't been through the filter.
            guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            let earlier = agreed
            field.noteChange(from: earlier)
            publish(field.stringValue)
            guard parent.onFill != nil, isFull(field.stringValue), !isFull(earlier) else { return }
            // Next turn: AppKit is still inside the keystroke, and moving the focus now would tear
            // its editor down. By then the person may have left the field themself.
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, field.currentEditor() != nil else { return }
                parent.onFill?(field)
            }
        }

        /// An undo or redo has put a text back.
        fileprivate func restore(_ text: String) {
            wasEdited = true
            publish(text)
        }

        private func isFull(_ text: String) -> Bool { text.compactMap(parent.filter.map).count >= parent.filter.maxLength }

        /// AppKit's alert sound for a refused character: it was already dealt with.
        func control(_ control: NSControl, didFailToValidatePartialString string: String, errorDescription error: String?) {}

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // An input method's composition gets the key first.
            guard !textView.hasMarkedText() else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)), let onSubmit = parent.onSubmit {
                publish(control.stringValue)
                onSubmit()
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)), let onCancel = parent.onCancel {
                onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let edited = wasEdited
            wasEdited = false
            if edited {
                // What an input method left behind was never filtered.
                let accepted = parent.filter.apply(field.stringValue)
                if field.stringValue != accepted { field.stringValue = accepted }
                publish(accepted)
            }
            guard let onEndEditing = parent.onEndEditing else { return }
            // Here and not on the key press: AppKit writes its editor back into the field as the
            // edit ends, which would undo a change made before.
            let end = EndOfEditing(text: field.stringValue, advancedByTab: Self.isForwardTab(notification),
                                   wasEdited: edited, field: field)
            guard let replacement = onEndEditing(end) else { return }
            if field.stringValue != replacement { field.stringValue = replacement }
            publish(replacement)
        }

        /// AppKit names what moved the focus in the notification, except when the move came from
        /// `makeFirstResponder`; then the event being handled tells.
        private static func isForwardTab(_ notification: Notification) -> Bool {
            if let raw = notification.userInfo?["NSTextMovement"] as? Int, raw != 0 { return raw == NSTextMovement.tab.rawValue }
            guard let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == 48 else { return false }
            return !event.modifierFlags.contains(.shift)
        }
    }

    /// Has an undo history of its own, of the texts it held. AppKit's records each change as it was
    /// proposed, before the filter: undoing one would bring back refused characters and take out the
    /// wrong ones.
    ///
    /// The window comes from `viewWillMove(toWindow:)`, which hands it over strongly, rather than
    /// from the `unowned(unsafe)` property.
    final class Field: NSTextField {
        var focusesOnAppear = false
        fileprivate var onUndo: ((String) -> Void)?
        private let history = FieldHistory()
        private weak var hostWindow: NSWindow?

        /// The field editor asks its field, as a text view asks its delegate.
        @objc(undoManagerForTextView:)
        func undoManager(for view: NSTextView) -> UndoManager? {
            history.current = { [weak self] in self?.stringValue ?? "" }
            history.restore = { [weak self] text in
                guard let self else { return }
                stringValue = text
                currentEditor()?.selectedRange = NSRange(location: text.utf16.count, length: 0)
                onUndo?(text)
            }
            return history
        }

        override func textDidEndEditing(_ notification: Notification) {
            forgetUndo()
            super.textDidEndEditing(notification)
        }

        fileprivate func forgetUndo() { history.forget() }

        /// Makes the change from `earlier` to the text there is now undoable.
        fileprivate func noteChange(from earlier: String) { history.note(from: earlier, to: stringValue) }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            hostWindow = newWindow
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard focusesOnAppear, hostWindow != nil else { return }
            focusesOnAppear = false
            // Next turn, once SwiftUI has finished adding what the field is in.
            DispatchQueue.main.async { [weak self] in
                guard let self, let hostWindow else { return }
                hostWindow.makeFirstResponder(self)
            }
        }
    }

    /// While a right-aligned field is edited, AppKit keeps room for the insertion point at its
    /// trailing edge and pushes the text, or the placeholder's first character, out of view. This
    /// gives that room back. Only while editing, or the text would sit off its place the rest of
    /// the time.
    final class RightAlignedCell: NSTextFieldCell {
        override func drawingRect(forBounds rect: NSRect) -> NSRect {
            var drawing = super.drawingRect(forBounds: rect)
            if let field = unsafe controlView as? NSTextField, field.currentEditor() != nil { drawing.size.width += 2 }
            return drawing
        }
    }
}

// MARK: - ━━━━━━━━━━ 9. Pickers ━━━━━━━━━━
///
///   MenuPicker(selection: $format, items: [.option(tag: .mp4, title: "MP4"), .separator, …])
///   MenuPicker(selection: $genre, items: genres, width: 180)
///   SegmentedControl(selection: $mode, segments: [.init(.list, "List"), .init(.grid, "Grid")])
///   PopUpButton(selection: $app, items: apps, image: { icon(of: $0) })       // sized by the caller
///
/// An `NSPopUpButton` and an `NSSegmentedControl` driven directly, configured as SwiftUI's `Picker`
/// configures its own (`.menu` and `.segmented`), so the bezel, keyboard selection and
/// accessibility are AppKit's either way. What it saves is SwiftUI's adaptor, which costs time for
/// every row of a menu whether or not it is ever opened. What it adds: a binding can decline a
/// choice (to ask first) without the button ever showing the declined one.

// MARK: PopUpButton

/// A menu of which one row is chosen.
///
/// A selection that no row carries gets a row of its own at the end, so a stored value from
/// outside the menu stays visible instead of leaving the button blank.
struct PopUpButton<Value: Hashable>: NSViewRepresentable {
    enum Item: Equatable {
        /// A disabled option stays selected if it is the stored value, but can't be chosen.
        case option(tag: Value, title: String, isEnabled: Bool = true)
        case separator
        /// The system's section header over the rows below it.
        case header(String)
        /// The title shown while `tag`, a value meaning "nothing chosen yet", is selected. It is
        /// never in the open menu.
        case placeholder(tag: Value, title: String)

        fileprivate var tag: Value? {
            switch self {
            case .option(let tag, _, _), .placeholder(let tag, _): return tag
            case .separator, .header: return nil
            }
        }
    }

    /// The height SwiftUI lays the button out at, at the regular control size: that of its
    /// alignment rect, which the 25 pt bezel overhangs.
    nonisolated static var layoutHeight: CGFloat { 20 }

    @Binding var selection: Value
    let items: [Item]
    /// Whether the button shows what the binding reports right after a choice, which is what lets
    /// a binding decline one. Off for a binding that answers with the old value until SwiftUI has
    /// updated, which would show it for a moment.
    var reassertsSelection = true
    /// The title of the row added for a selection outside the menu.
    var titleForOther: (Value) -> String = { String(describing: $0) }
    /// An image for an option. Asked for only when the menu is built.
    var image: ((Value) -> NSImage?)?

    private var effectiveItems: [Item] {
        items.contains { $0.tag == selection } ? items : items + [.option(tag: selection, title: titleForOther(selection))]
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.bezelStyle = .rounded
        button.isBordered = true
        button.imagePosition = image == nil ? .noImage : .imageLeading
        button.alignment = .natural
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionChanged(_:))
        button.setContentHuggingPriority(.defaultHigh, for: .vertical)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let menu = NSMenu()
        menu.autoenablesItems = false
        button.menu = menu
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        let coordinator = context.coordinator
        // The binding from the first update may belong to something no longer shown.
        coordinator.selection = $selection
        coordinator.reassertsSelection = reassertsSelection

        let size = NSControl.ControlSize(context.environment.controlSize)
        if button.controlSize != size { button.controlSize = size }
        // By the font, not the size: a new button already reports `.small`, so the small font
        // would never be set. The menu draws in it too.
        let fontSize = NSFont.systemFontSize(for: size)
        if button.font?.pointSize != fontSize { button.font = .systemFont(ofSize: fontSize) }
        let enabled = context.environment.isEnabled
        if button.isEnabled != enabled { button.isEnabled = enabled }
        if button.refusesFirstResponder == enabled { button.refusesFirstResponder = !enabled }

        coordinator.rebuildMenu(of: button, items: effectiveItems, image: image)
        coordinator.select(selection, in: button)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<Value>
        var reassertsSelection = true
        /// The tag of each menu row.
        private var tags: [Value?] = []
        /// What the menu was built from: a new selection alone only moves the check mark.
        private var builtItems: [Item]?

        init(selection: Binding<Value>) { self.selection = selection }

        func rebuildMenu(of button: NSPopUpButton, items: [Item], image: ((Value) -> NSImage?)?) {
            guard builtItems != items, let menu = button.menu else { return }
            builtItems = items
            menu.removeAllItems()
            tags = items.map(\.tag)
            for item in items {
                switch item {
                case .option(let tag, let title, let isEnabled):
                    let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    row.isEnabled = isEnabled
                    row.image = image?(tag)
                    menu.addItem(row)
                case .separator:
                    menu.addItem(.separator())
                case .header(let title):
                    menu.addItem(.sectionHeader(title: title))
                case .placeholder(_, let title):
                    let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    row.isHidden = true
                    menu.addItem(row)
                }
            }
            button.invalidateIntrinsicContentSize()
        }

        func select(_ tag: Value, in button: NSPopUpButton) {
            guard let index = tags.firstIndex(where: { $0 == tag }) else { return }
            if button.indexOfSelectedItem != index { button.selectItem(at: index) }
        }

        @objc func selectionChanged(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard tags.indices.contains(index), let tag = tags[index] else { return }
            if tag != selection.wrappedValue { selection.wrappedValue = tag }
            if reassertsSelection { select(selection.wrappedValue, in: sender) }
        }
    }
}

/// The drop-in for `Picker(…) { … }.labelsHidden()`: a `PopUpButton` at SwiftUI's layout height, as
/// wide as its widest row unless given a width.
struct MenuPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let items: [PopUpButton<Value>.Item]
    var width: CGFloat?

    init(selection: Binding<Value>, items: [PopUpButton<Value>.Item], width: CGFloat? = nil) {
        _selection = selection
        self.items = items
        self.width = width
    }

    var body: some View {
        if let width {
            PopUpButton(selection: $selection, items: items)
                .frame(width: width, height: PopUpButton<Value>.layoutHeight, alignment: .leading)
        } else {
            PopUpButton(selection: $selection, items: items)
                .frame(height: PopUpButton<Value>.layoutHeight)
                .fixedSize()
        }
    }
}

// MARK: SegmentedControl

/// A row of segments of which one is chosen.
///
/// Sized as SwiftUI sizes its own: always the control's height, the width it is offered but no
/// narrower than its segments need, and its natural width under `.fixedSize()`.
struct SegmentedControl<Value: Hashable>: NSViewRepresentable {
    struct Segment: Equatable {
        let tag: Value
        let title: String
        /// A disabled segment is dimmed and ignores clicks; the binding can still select it.
        var isEnabled = true

        init(tag: Value, title: String, isEnabled: Bool = true) {
            self.tag = tag
            self.title = title
            self.isEnabled = isEnabled
        }

        init(_ tag: Value, _ title: String, isEnabled: Bool = true) {
            self.init(tag: tag, title: title, isEnabled: isEnabled)
        }
    }

    @Binding var selection: Value
    let segments: [Segment]
    /// `.fillEqually` for equal widths, `.fillProportionally` for each segment as wide as its
    /// title needs.
    var distribution: NSSegmentedControl.Distribution = .fillEqually
    /// Keeps it out of the Tab loop, for a control that is only ever clicked.
    var refusesFirstResponder = false

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: segments.map(\.title), trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.selectionChanged(_:)))
        control.segmentStyle = .automatic
        control.segmentDistribution = distribution
        control.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        if control.segmentDistribution != distribution {
            control.segmentDistribution = distribution
            coordinator.metrics = nil
        }
        let size = NSControl.ControlSize(context.environment.controlSize)
        if control.controlSize != size {
            control.controlSize = size
            coordinator.metrics = nil
        }
        // By the font, for the reason PopUpButton gives.
        let fontSize = NSFont.systemFontSize(for: size)
        if control.font?.pointSize != fontSize {
            control.font = .systemFont(ofSize: fontSize)
            coordinator.metrics = nil
        }
        let enabled = context.environment.isEnabled
        if control.isEnabled != enabled { control.isEnabled = enabled }
        let refuses = refusesFirstResponder || !enabled
        if control.refusesFirstResponder != refuses { control.refusesFirstResponder = refuses }

        coordinator.rebuild(control, segments: segments)
        coordinator.select(selection, in: control)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView control: NSSegmentedControl, context: Context) -> CGSize? {
        let metrics = context.coordinator.metrics(of: control)
        guard let width = proposal.width, width.isFinite else { return CGSize(width: metrics.ideal, height: metrics.height) }
        return CGSize(width: max(width, metrics.min), height: metrics.height)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<Value>
        fileprivate var metrics: SegmentedMetrics?
        private var builtSegments: [Segment]?

        init(selection: Binding<Value>) { self.selection = selection }

        func rebuild(_ control: NSSegmentedControl, segments: [Segment]) {
            guard builtSegments != segments else { return }
            builtSegments = segments
            if control.segmentCount != segments.count { control.segmentCount = segments.count }
            for (index, segment) in segments.enumerated() {
                if control.label(forSegment: index) != segment.title { control.setLabel(segment.title, forSegment: index) }
                control.setWidth(0, forSegment: index)
                control.setEnabled(segment.isEnabled, forSegment: index)
            }
            metrics = nil
            control.invalidateIntrinsicContentSize()
        }

        func select(_ tag: Value, in control: NSSegmentedControl) {
            let index = builtSegments?.firstIndex { $0.tag == tag } ?? -1
            if control.selectedSegment != index { control.selectedSegment = index }
        }

        @objc func selectionChanged(_ sender: NSSegmentedControl) {
            guard let segments = builtSegments, segments.indices.contains(sender.selectedSegment) else { return }
            let tag = segments[sender.selectedSegment].tag
            if tag != selection.wrappedValue { selection.wrappedValue = tag }
            // Read back a moment later, for a choice that was declined. Not here: a binding that answers
            // with the old value until SwiftUI has updated would put the old segment back until then.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak sender] in
                guard let self, let sender else { return }
                select(selection.wrappedValue, in: sender)
            }
        }

        /// The least width is the titles' own (the `.fit` distribution) with the control's
        /// alignment insets.
        fileprivate func metrics(of control: NSSegmentedControl) -> SegmentedMetrics {
            if let metrics { return metrics }
            let key = SegmentedMetrics.Key(titles: builtSegments?.map(\.title) ?? [],
                                           distribution: control.segmentDistribution.rawValue,
                                           controlSize: control.controlSize.rawValue, fontSize: control.font?.pointSize ?? 0,
                                           appearance: control.effectiveAppearance.name)
            let found = SegmentedMetrics.cache[key] ?? {
                let distribution = control.segmentDistribution
                control.segmentDistribution = .fit
                control.invalidateIntrinsicContentSize()
                let insets = control.alignmentRectInsets
                let least = control.intrinsicContentSize.width + insets.left + insets.right
                control.segmentDistribution = distribution
                control.invalidateIntrinsicContentSize()
                let natural = control.intrinsicContentSize
                return SegmentedMetrics(min: least, ideal: natural.width, height: natural.height)
            }()
            SegmentedMetrics.cache[key] = found
            metrics = found
            return found
        }
    }
}

/// What a segmented control measures, kept for every control in the app with the same segments:
/// measuring asks AppKit for the artwork of each segment, about a millisecond for four, and SwiftUI
/// asks several times in a layout pass.
private struct SegmentedMetrics {
    struct Key: Hashable {
        let titles: [String]
        let distribution: Int
        let controlSize: UInt
        let fontSize: CGFloat
        let appearance: NSAppearance.Name
    }

    let min: CGFloat
    let ideal: CGFloat
    let height: CGFloat

    @MainActor static var cache: [Key: SegmentedMetrics] = [:]
}

// MARK: - ━━━━━━━━━━ 10. SearchField ━━━━━━━━━━
///
///   FilterField("Filter by name", text: $filter)
///   FilterField("Search all films", text: $query, focusesOnAppear: true,
///               onMove: { move(by: $0) }, onSubmit: { addSelected() })
///
/// An `NSSearchField`, with its magnifying glass and clear button, wherever it is put. SwiftUI's
/// `.searchable` puts its field in a toolbar, and needs a navigation container to find one.

/// A search field that reports every keystroke.
struct FilterField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    /// Takes the keyboard focus once it is in a window.
    var focusesOnAppear = false
    /// The Down (+1) and Up (-1) arrow keys, to move through results without leaving the field.
    var onMove: ((Int) -> Void)?
    /// Return.
    var onSubmit: (() -> Void)?

    init(_ placeholder: String, text: Binding<String>, focusesOnAppear: Bool = false,
         onMove: ((Int) -> Void)? = nil, onSubmit: (() -> Void)? = nil) {
        self.placeholder = placeholder
        _text = text
        self.focusesOnAppear = focusesOnAppear
        self.onMove = onMove
        self.onSubmit = onSubmit
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.placeholderString = placeholder
        field.stringValue = text
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.focusesOnAppear = focusesOnAppear
        // The clear button sends the action, and no notification that the text changed.
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        context.coordinator.undoObserver = FieldUndoObserver(field) { [weak coordinator = context.coordinator] in
            coordinator?.publish($0.stringValue)
        }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.placeholderString != placeholder { field.placeholderString = placeholder }
        // Compared first: setting the text moves the insertion point to its end. Not while an
        // input method is composing, which setting it would cut short.
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true { field.stringValue = text }
        let enabled = context.environment.isEnabled
        if field.isEnabled != enabled { field.isEnabled = enabled }
        if field.refusesFirstResponder == enabled { field.refusesFirstResponder = !enabled }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: FilterField
        fileprivate var undoObserver: FieldUndoObserver?

        init(_ parent: FilterField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            publish(field.stringValue)
        }

        @objc func searched(_ sender: NSSearchField) { publish(sender.stringValue) }

        fileprivate func publish(_ text: String) {
            if parent.text != text { parent.text = text }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                guard let onSubmit = parent.onSubmit else { return false }
                publish(control.stringValue)
                onSubmit()
            case #selector(NSResponder.moveDown(_:)):
                guard let onMove = parent.onMove else { return false }
                onMove(1)
            case #selector(NSResponder.moveUp(_:)):
                guard let onMove = parent.onMove else { return false }
                onMove(-1)
            default:
                return false
            }
            return true
        }
    }

    final class Field: NSSearchField {
        var focusesOnAppear = false
        private weak var hostWindow: NSWindow?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            hostWindow = newWindow
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard focusesOnAppear, hostWindow != nil else { return }
            focusesOnAppear = false
            DispatchQueue.main.async { [weak self] in
                guard let self, let hostWindow else { return }
                hostWindow.makeFirstResponder(self)
            }
        }
    }
}

// MARK: - ━━━━━━━━━━ 11. TextBox ━━━━━━━━━━
///
///   TextBox(text: $notes, placeholder: "Notes")
///       .frame(height: TextBox.height(lines: 3))
///   TextBox(text: $pem, placeholder: "-----BEGIN…", font: mono, returnKey: .insertsLineBreak,
///           keepsPastedLineBreaks: true)
///
/// A multi-line text field of a fixed height, in the standard field edge and with the system's
/// focus ring, which SwiftUI's `TextEditor` has neither of (nor a placeholder).
///
///   • It scrolls only once its text is taller than it is. Until then a scroll over it goes to the
///     page it is on, and it never bounces.
///   • Return doesn't break the line unless asked to: it runs the `textBoxSubmitAction` of what the
///     field is in or, without one, finishes the edit. Option-Return always breaks the line.
///   • A paste is joined into one paragraph unless `keepsPastedLineBreaks`.

// MARK: Submit action

/// What Return does in the text boxes of a popover or sheet: usually what its confirming button
/// does. A text view takes Return for itself, so the button's keyboard shortcut never hears it.
///
///   @State private var submit = TextBoxSubmitAction()
///   content.textBoxSubmitAction(submit)
///       .onAppear { submit.setHandler { guard canSave else { return false }; save(); return true } }
///
/// An object rather than a closure: a new closure at every update would invalidate every view that
/// reads it from the environment.
@MainActor
final class TextBoxSubmitAction {
    private var handler: (() -> Bool)?

    init() {}

    /// Sets or clears the action, which returns whether it ran: false where the confirming button
    /// would have been disabled. Call it from `onAppear`, not from `body`.
    func setHandler(_ handler: (() -> Bool)?) { self.handler = handler }

    @discardableResult
    func perform() -> Bool { handler?() ?? false }
}

private struct TextBoxSubmitActionKey: EnvironmentKey {
    static let defaultValue: TextBoxSubmitAction? = nil
}

extension EnvironmentValues {
    /// A popover inherits it from what it is opened over, so one with a confirming button of its
    /// own must set its own action, or nil.
    var textBoxSubmitAction: TextBoxSubmitAction? {
        get { self[TextBoxSubmitActionKey.self] }
        set { self[TextBoxSubmitActionKey.self] = newValue }
    }
}

extension View {
    /// The action of Return in every `TextBox` within; nil for none.
    func textBoxSubmitAction(_ action: TextBoxSubmitAction?) -> some View {
        environment(\.textBoxSubmitAction, action)
    }
}

// MARK: TextBox

struct TextBox: View {
    enum ReturnKey {
        /// Runs the submit action, or finishes the edit.
        case submits
        case insertsLineBreak
    }

    @Binding var text: String
    var placeholder = ""
    var font: NSFont = .systemFont(ofSize: NSFont.systemFontSize)
    var returnKey: ReturnKey = .submits
    /// For text whose lines mean something: a list to import, a key.
    var keepsPastedLineBreaks = false

    @Environment(\.textBoxSubmitAction) private var submitAction

    /// Moves a label beside the box down to its first line of text.
    static let labelTopOffset: CGFloat = 4

    @MainActor private static var lineHeights: [NSFont: CGFloat] = [:]

    /// The height that shows `lines` lines, by the font's own layout.
    @MainActor
    static func height(lines: Int, font: NSFont = .systemFont(ofSize: NSFont.systemFontSize)) -> CGFloat {
        let lineHeight = lineHeights[font] ?? NSLayoutManager().defaultLineHeight(for: font)
        lineHeights[font] = lineHeight
        return ceil(lineHeight * CGFloat(lines) + TextBoxView.inset.height * 2)
    }

    var body: some View {
        // The edge has no clip, which would cut off the focus ring outside it.
        TextBoxRepresentable(text: $text, placeholder: placeholder, font: font, returnKey: returnKey,
                             keepsPastedLineBreaks: keepsPastedLineBreaks, submitAction: submitAction)
            .fieldEdgeChrome(fill: Color(nsColor: .textBackgroundColor), insetsInterior: true)
    }
}

private struct TextBoxRepresentable: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let font: NSFont
    let returnKey: TextBox.ReturnKey
    let keepsPastedLineBreaks: Bool
    let submitAction: TextBoxSubmitAction?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> TextBoxScrollView {
        let scrollView = TextBoxScrollView()
        let textView = TextBoxView()
        textView.delegate = context.coordinator
        textView.font = font
        textView.string = text
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: TextBoxScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? TextBoxView else { return }
        textView.keepsPastedLineBreaks = keepsPastedLineBreaks
        textView.placeholder = placeholder
        let enabled = context.environment.isEnabled
        if textView.isEditable != enabled {
            textView.isEditable = enabled
            textView.textColor = enabled ? .textColor : .disabledControlTextColor
        }
        var changed = false
        if textView.font != font {
            textView.font = font
            changed = true
        }
        // Not while an input method is composing, which setting the text would cut short.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            // They undo edits of the text that was there. In this one, AppKit would change the wrong
            // characters, or crash on a range past its end.
            context.coordinator.undoManager.removeAllActions()
            changed = true
        }
        if changed { scrollView.updateScrollability() }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TextBoxRepresentable
        /// The box's own, so that its steps can be dropped without the window's.
        let undoManager = UndoManager()

        init(_ parent: TextBoxRepresentable) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? TextBoxView else { return }
            if parent.text != textView.string { parent.text = textView.string }
            (textView.enclosingScrollView as? TextBoxScrollView)?.updateScrollability()
        }

        /// Return is `insertNewline`; Option-Return, `insertNewlineIgnoringFieldEditor`, is left to
        /// the text view.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), parent.returnKey == .submits,
                  // An input method's composition gets the key first.
                  !textView.hasMarkedText() else { return false }
            if let submitAction = parent.submitAction {
                submitAction.perform()
            } else {
                unsafe textView.window?.makeFirstResponder(nil)
            }
            return true
        }
    }
}

/// The text view inside a `TextBox`: its placeholder, its paste, and the gate that lets the scroll
/// view around it draw the focus ring.
private final class TextBoxView: NSTextView {
    static let inset = NSSize(width: 6, height: 4)

    var placeholder = "" { didSet { if oldValue != placeholder { needsDisplay = true } } }
    var keepsPastedLineBreaks = false

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        configure()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        drawsBackground = false
        textColor = .textColor
        insertionPointColor = .controlAccentColor
        isEditable = true
        isSelectable = true
        isRichText = false
        allowsUndo = true
        usesFontPanel = false
        usesRuler = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        unsafe textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        unsafe textContainer?.widthTracksTextView = true
        unsafe textContainer?.lineFragmentPadding = 5
        textContainerInset = Self.inset
        // A scroll view draws the ring for the first responder inside it, but only for one whose
        // own ring isn't `.none`.
        focusRingType = .exterior
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        insertionPointColor = .controlAccentColor
        if string.isEmpty { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !placeholder.isEmpty, string.isEmpty, !hasMarkedText() else { return }
        let padding = unsafe textContainer?.lineFragmentPadding ?? 0
        let frame = NSRect(x: textContainerInset.width + padding, y: textContainerInset.height,
                           width: bounds.width - 2 * (textContainerInset.width + padding),
                           height: bounds.height - textContainerInset.height)
        NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor.placeholderTextColor,
            .font: font ?? .systemFont(ofSize: NSFont.systemFontSize),
        ]).draw(in: frame)
    }

    // Paste, and anything dragged in or sent by a Service, which `readSelection` alone would leave
    // Paste out of.

    override func paste(_ sender: Any?) {
        if !insertJoinedLines(from: .general) { super.paste(sender) }
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if !insertJoinedLines(from: .general) { super.pasteAsPlainText(sender) }
    }

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        insertJoinedLines(from: pasteboard) || super.readSelection(from: pasteboard, type: type)
    }

    /// Inserts the pasteboard's text as one paragraph. False when AppKit should do it: there is no
    /// text, or nothing to join.
    private func insertJoinedLines(from pasteboard: NSPasteboard) -> Bool {
        guard isEditable, !keepsPastedLineBreaks, let raw = pasteboard.string(forType: .string) else { return false }
        let joined = Self.joiningLines(of: raw)
        guard joined != raw else { return false }
        // Nothing but line breaks: replacing the selection with nothing would only delete it.
        guard !joined.isEmpty else { return true }
        let target = selectedRange()
        guard shouldChangeText(in: target, replacementString: joined) else { return true }
        // Between these two calls, so that it can be undone and the delegate hears of it.
        replaceCharacters(in: target, with: joined)
        didChangeText()
        let caret = NSRange(location: target.location + (joined as NSString).length, length: 0)
        setSelectedRange(caret)
        scrollRangeToVisible(caret)
        return true
    }

    /// Every kind of line break becomes one space, with the spaces that stood around it. Blank
    /// lines add nothing. What precedes the first line's text and follows the last's is kept.
    static func joiningLines(of raw: String) -> String {
        guard raw.rangeOfCharacter(from: .newlines) != nil else { return raw }
        let lines = raw.components(separatedBy: .newlines)
        var kept: [Substring] = []
        for (index, line) in lines.enumerated() {
            var line = Substring(line)
            if index > 0 { line = line.drop { $0.isWhitespace } }
            if index < lines.count - 1 { while line.last?.isWhitespace == true { line.removeLast() } }
            if !line.isEmpty { kept.append(line) }
        }
        return kept.joined(separator: " ")
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { enclosingScrollView?.noteFocusRingMaskChanged() }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            enclosingScrollView?.noteFocusRingMaskChanged()
            if string.isEmpty { needsDisplay = true }
        }
        return resigned
    }
}

/// The scroll view of a `TextBox`: draws the focus ring for its text view, and only scrolls once
/// the text doesn't fit.
private final class TextBoxScrollView: NSScrollView {
    private(set) var isScrollingEnabled = false {
        didSet {
            hasVerticalScroller = isScrollingEnabled
            verticalScrollElasticity = isScrollingEnabled ? .automatic : .none
        }
    }

    /// A text view can first appear scrolled to the end of its text. It is brought to the top once,
    /// at the first layout with a real size: any later, and it would jump under someone typing.
    private var didScrollToTop = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        borderType = .noBorder
        hasVerticalScroller = false
        hasHorizontalScroller = false
        autohidesScrollers = true
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .none
        // SwiftUI draws the fill behind it: a layer's would keep the color of the appearance it was
        // made in.
        drawsBackground = false
        contentView.drawsBackground = false
        // Without a layer of its own, AppKit draws no focus ring inside SwiftUI's.
        wantsLayer = true
        focusRingType = .exterior
    }

    /// Whether the text is taller than the box. Cheap when nothing changed.
    func updateScrollability() {
        guard let textView = documentView as? TextBoxView, let layoutManager = unsafe textView.layoutManager,
              let container = unsafe textView.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let height = layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2
        let overflows = height > contentSize.height
        if isScrollingEnabled != overflows { isScrollingEnabled = overflows }
    }

    override func layout() {
        super.layout()
        updateScrollability()
        guard !didScrollToTop, bounds.width > 0, bounds.height > 0 else { return }
        didScrollToTop = true
        guard isScrollingEnabled else { return }
        // Next turn, once the scroll bar's arrival has been laid out too.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // To the top of the document, not to the first glyph, which would hide the inset above.
            contentView.scroll(to: .zero)
            reflectScrolledClipView(contentView)
        }
    }

    /// While the text fits, scroll events find the page's scroll view here instead of this one, so
    /// the page takes the whole gesture. AppKit goes by the hit test for every event of a gesture;
    /// events forwarded by a monitor stopped arriving after the first few.
    override func hitTest(_ point: NSPoint) -> NSView? {
        // AppKit asks every box on the page, wherever the pointer is.
        guard let hit = super.hitTest(point) else { return nil }
        guard let event = NSApp.currentEvent, event.type == .scrollWheel else { return hit }
        // A layout made before the width was final can have left this stale.
        if event.phase.contains(.mayBegin) || event.phase.contains(.began) || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            updateScrollability()
        }
        return isScrollingEnabled ? hit : enclosingScrollView ?? hit
    }

    override var focusRingMaskBounds: NSRect { bounds }

    /// The outline's own shape.
    override func drawFocusRingMask() {
        NSBezierPath(cgPath: FieldEdgeStyle.standard.shape.path(in: bounds).cgPath).fill()
    }
}

// MARK: - ━━━━━━━━━━ 12. Buttons ━━━━━━━━━━
///
///   CopyButton(value: address)
///   HelpButton("Films already in the queue are left out of this list.")
///   HelpButton(what: "…", defaultValue: "Off", whenToChange: "…")

// MARK: Pasteboard

extension NSPasteboard {
    /// Replaces the contents with `text`. Returns whether it was taken.
    @discardableResult
    func copy(_ text: String) -> Bool {
        clearContents()
        return setString(text, forType: .string)
    }
}

// MARK: CopyButton

/// Copies a value to the clipboard. Its glyph then turns into a checkmark for two seconds. The
/// glyph sits in a space of a fixed size, so the button never changes its own.
struct CopyButton: View {
    let value: String
    @State private var copied = false
    @State private var reset: Task<Void, Never>?

    static let glyphSize: CGFloat = 16

    var body: some View {
        Button {
            guard NSPasteboard.general.copy(value) else { return }
            copied = true
            reset?.cancel()
            reset = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.glyphSize, height: Self.glyphSize)
                // On even where the page around it turns animations off.
                .transaction(value: copied) { transaction in
                    transaction.disablesAnimations = false
                    transaction.animation = .default
                }
        }
        .controlSize(.small)
        .help("Copy")
        .accessibilityLabel(copied ? "Copied" : "Copy")
        .onDisappear {
            reset?.cancel()
            copied = false
        }
    }
}

// MARK: HelpButton

/// What a help button explains: what something does and, for a setting, its default and when to
/// change it.
struct HelpText: Equatable, Sendable {
    var what: String
    var defaultValue: String?
    var whenToChange: String?

    init(what: String, defaultValue: String? = nil, whenToChange: String? = nil) {
        self.what = what
        self.defaultValue = defaultValue
        self.whenToChange = whenToChange
    }
}

/// The system's round help button, which opens a popover. The popover closes when the button moves
/// up or down (the page scrolled) and, if asked to, after a while or when something else changes.
struct HelpButton: View {
    let text: HelpText
    var width: CGFloat
    /// Closes the popover by itself after this many seconds.
    var autoDismissDuration: Double?
    /// Closes the popover when the value this returns changes, such as the card on show. A closure,
    /// as it is only read while the popover is open: reading it is what makes this view follow it.
    var dismissToken: (@MainActor () -> AnyHashable)?

    @State private var isShown = false
    @State private var autoDismiss: Task<Void, Never>?

    init(_ text: HelpText, width: CGFloat = 320, autoDismissDuration: Double? = nil,
         dismissToken: (@MainActor () -> AnyHashable)? = nil) {
        self.text = text
        self.width = width
        self.autoDismissDuration = autoDismissDuration
        self.dismissToken = dismissToken
    }

    init(_ text: String, width: CGFloat = 260, autoDismissDuration: Double? = nil,
         dismissToken: (@MainActor () -> AnyHashable)? = nil) {
        self.init(HelpText(what: text), width: width, autoDismissDuration: autoDismissDuration, dismissToken: dismissToken)
    }

    init(what: String, defaultValue: String? = nil, whenToChange: String? = nil) {
        self.init(HelpText(what: what, defaultValue: defaultValue, whenToChange: whenToChange))
    }

    var body: some View {
        HelpButtonRepresentable { isShown.toggle() }
            .fixedSize()
            .help("What is this?")
            .popover(isPresented: $isShown, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(text.what)
                    if let value = text.defaultValue { Text("**Default:** \(value)") }
                    if let when = text.whenToChange { Text("**When to change it:** \(when)") }
                }
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                // A popover inherits what surrounds its button, such as a form's trailing text.
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(width: width, alignment: .leading)
            }
            // Also runs once as the view appears, when there is nothing to close.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { _ in
                if isShown { isShown = false }
            }
            .onChange(of: isShown) { _, shown in
                autoDismiss?.cancel()
                autoDismiss = nil
                guard shown, let autoDismissDuration else { return }
                autoDismiss = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(autoDismissDuration))
                    guard !Task.isCancelled else { return }
                    isShown = false
                }
            }
            // Nil while closed: opening and closing are not changes of the token.
            .onChange(of: isShown ? dismissToken?() : nil) { old, new in
                if old != nil, new != nil { isShown = false }
            }
            .onDisappear { autoDismiss?.cancel() }
    }
}

/// AppKit's help button, which, unlike SwiftUI's, can be reached with Tab inside AppKit's key loop.
private struct HelpButtonRepresentable: NSViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.clicked))
        button.bezelStyle = .helpButton
        button.setButtonType(.momentaryPushIn)
        button.isBordered = true
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        let size = NSControl.ControlSize(context.environment.controlSize)
        if button.controlSize != size { button.controlSize = size }
        let enabled = context.environment.isEnabled
        if button.isEnabled != enabled { button.isEnabled = enabled }
        if button.refusesFirstResponder == enabled { button.refusesFirstResponder = !enabled }
    }

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func clicked() { action() }
    }
}

// MARK: - ━━━━━━━━━━ 13. EmbeddedList ━━━━━━━━━━
///
/// A list inside a cell or card, in an outlined box with "+" and "−" along its bottom:
///
///   EmbeddedList(height: 200) {                    // or no height, to fill what there is
///       MyTable()
///   } buttons: {
///       ListBarButtonGroup(.add("Add") { … }, .remove("Remove", isEnabled: hasSelection) { … })
///   }
///   .listPlaceholder(items.isEmpty ? "No items." : nil)
///   EmbeddedList { MyTable() }                    // nothing to add or remove: the box alone
///
/// The buttons come in two forms: `ListBarButtonGroup` is one pill with a divider between them, and
/// `ListBarButton` a button of its own, for each:
///
///       ListBarButton(symbol: "plus", help: "Add") { … }
///       ListBarButton(symbol: "minus", help: "Remove") { … }.disabled(nothingSelected)
///
/// The bar is as tall as its buttons need, and sets the size of everything in it: `.regular`, or
/// `.small` for a tight place (`EmbeddedList(size: .small)`, `ListBar(size: .small)`).
///
/// `ListBar` is the bar alone. For a list built in AppKit there are `ListBarSegmentedControl` (the
/// pill) and `NSButton.listBarButton`.

enum ListBarMetrics {
    /// The regular bar's height.
    static let height = height(for: .regular)
    /// Room for a push button of that size (20 or 16 pt), and a little air around it.
    static func height(for size: ControlSize) -> CGFloat { isSmall(size) ? 30 : 32 }
    private static func isSmall(_ size: ControlSize) -> Bool { size == .small || size == .mini }

    static let buttonWidth: CGFloat = 30
    static let buttonSpacing: CGFloat = 4
    /// From the bar's edge to its first button.
    static let edgeInset: CGFloat = 6

    /// A button's glyph, in either form.
    static func glyph(_ symbol: String, help: String, size: NSControl.ControlSize) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: size == .small || size == .mini ? 10 : 12, weight: .semibold)
        return NSImage(systemSymbolName: symbol, accessibilityDescription: help)?.withSymbolConfiguration(configuration) ?? NSImage()
    }

    /// The fill of the bar, and of a table's header row: what SwiftUI's `.background.secondary`
    /// is there, as a color that AppKit can draw too.
    static let fill = NSColor(name: "ListBar.fill") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x2F / 255, green: 0x2F / 255, blue: 0x2F / 255, alpha: 1)
            : NSColor(srgbRed: 0xF9 / 255, green: 0xF9 / 255, blue: 0xF9 / 255, alpha: 1)
    }
}

/// A list with its bar of buttons, outlined. `height` is the list's own, without the bar, and `size`
/// that of the buttons.
struct EmbeddedList<List: View, Buttons: View>: View {
    private let height: CGFloat?
    private let size: ControlSize
    private let list: List
    private let buttons: Buttons

    init(height: CGFloat? = nil, size: ControlSize = .regular, @ViewBuilder list: () -> List,
         @ViewBuilder buttons: () -> Buttons) {
        self.height = height
        self.size = size
        self.list = list()
        self.buttons = buttons()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        VStack(spacing: 0) {
            list.frame(minHeight: height, maxHeight: height ?? .infinity)
            if Buttons.self != EmptyView.self {
                Divider()
                ListBar(size: size) { buttons }
            }
        }
        .frame(maxHeight: height == nil ? .infinity : nil)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color(nsColor: .separatorColor)).allowsHitTesting(false))
    }
}

extension EmbeddedList where Buttons == EmptyView {
    init(height: CGFloat? = nil, @ViewBuilder list: () -> List) {
        self.init(height: height, list: list) { EmptyView() }
    }
}

/// The bar under a list, with its buttons at the leading edge, all of one `size`.
struct ListBar<Buttons: View>: View {
    private let size: ControlSize
    private let buttons: Buttons

    init(size: ControlSize = .regular, @ViewBuilder buttons: () -> Buttons) {
        self.size = size
        self.buttons = buttons()
    }

    var body: some View {
        HStack(spacing: ListBarMetrics.buttonSpacing) {
            buttons
            Spacer(minLength: 0)
        }
        .controlSize(size)
        .padding(.horizontal, ListBarMetrics.edgeInset)
        .frame(height: ListBarMetrics.height(for: size))
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: ListBarMetrics.fill))
    }
}

/// Holds a bezeled control for SwiftUI.
///
/// SwiftUI adds such a control's alignment insets to whatever size it gives it, so the control sits in
/// a plain container that Auto Layout fits to it, and SwiftUI sizes the container.
final class ListBarControlContainer<Control: NSControl>: NSView {
    let control: Control

    init(_ control: Control) {
        self.control = control
        super.init(frame: .zero)
        // The bezel's shadow falls just outside.
        clipsToBounds = false
        control.translatesAutoresizingMaskIntoConstraints = false
        addSubview(control)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: leadingAnchor),
            control.trailingAnchor.constraint(equalTo: trailingAnchor),
            control.topAnchor.constraint(equalTo: topAnchor),
            control.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        frame.size = fittingSize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// `NSButton.listBarButton` in SwiftUI.
struct ListBarButton: NSViewRepresentable {
    let symbol: String
    let help: String
    let action: () -> Void

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void = {}
        @objc func clicked() { action() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ListBarControlContainer<NSButton> {
        ListBarControlContainer(.listBarButton(symbol, help: help, controlSize: .init(context.environment.controlSize),
                                               target: context.coordinator, action: #selector(Coordinator.clicked)))
    }

    func updateNSView(_ container: ListBarControlContainer<NSButton>, context: Context) {
        context.coordinator.action = action
        let button = container.control
        let size = NSControl.ControlSize(context.environment.controlSize)
        if button.controlSize != size {
            button.controlSize = size
            button.image = ListBarMetrics.glyph(symbol, help: help, size: size)
        }
        if button.toolTip != help {
            button.toolTip = help
            button.setAccessibilityLabel(help)
        }
        let enabled = context.environment.isEnabled
        if button.isEnabled != enabled { button.isEnabled = enabled }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ListBarControlContainer<NSButton>, context: Context) -> CGSize? {
        nsView.fittingSize
    }
}

extension NSButton {
    /// A push button with a glyph, `ListBarMetrics.buttonWidth` wide.
    static func listBarButton(_ symbol: String, help: String, controlSize: NSControl.ControlSize = .regular,
                              target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(image: ListBarMetrics.glyph(symbol, help: help, size: controlSize), target: target, action: action)
        button.bezelStyle = .push
        button.controlSize = controlSize
        button.toolTip = help
        button.setAccessibilityLabel(help)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: ListBarMetrics.buttonWidth).isActive = true
        button.setContentHuggingPriority(.required, for: .vertical)
        return button
    }
}

/// One button of a `ListBarButtonGroup` or `ListBarSegmentedControl`.
struct ListBarItem {
    let symbol: String
    /// The tooltip, and what VoiceOver calls the button.
    let help: String
    var isEnabled = true
    let action: @MainActor () -> Void

    static func add(_ help: String, isEnabled: Bool = true, action: @escaping @MainActor () -> Void) -> ListBarItem {
        ListBarItem(symbol: "plus", help: help, isEnabled: isEnabled, action: action)
    }

    static func remove(_ help: String, isEnabled: Bool = true, action: @escaping @MainActor () -> Void) -> ListBarItem {
        ListBarItem(symbol: "minus", help: help, isEnabled: isEnabled, action: action)
    }
}

/// `ListBarSegmentedControl` in SwiftUI. `.disabled` turns off the whole pill, and an item's
/// `isEnabled` that button alone.
struct ListBarButtonGroup: NSViewRepresentable {
    private let items: [ListBarItem]

    init(_ items: ListBarItem...) { self.items = items }

    func makeNSView(context: Context) -> ListBarControlContainer<ListBarSegmentedControl> {
        ListBarControlContainer(ListBarSegmentedControl(items, controlSize: .init(context.environment.controlSize)))
    }

    func updateNSView(_ container: ListBarControlContainer<ListBarSegmentedControl>, context: Context) {
        let control = container.control
        let size = NSControl.ControlSize(context.environment.controlSize)
        if control.controlSize != size { control.controlSize = size }
        control.items = items
        let enabled = context.environment.isEnabled
        if control.isEnabled != enabled { control.isEnabled = enabled }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ListBarControlContainer<ListBarSegmentedControl>,
                      context: Context) -> CGSize? { nsView.fittingSize }
}

/// Buttons joined in one pill with dividers between them: the system's own segmented control, with
/// segments that act when clicked instead of staying selected.
final class ListBarSegmentedControl: NSSegmentedControl {
    /// Only what differs from before is set again.
    var items: [ListBarItem] { didSet { update(from: oldValue) } }

    override var controlSize: NSControl.ControlSize {
        didSet {
            guard controlSize != oldValue else { return }
            font = .systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
            for (index, item) in items.enumerated() where index < segmentCount { setGlyph(of: item, at: index) }
        }
    }

    init(_ items: [ListBarItem], controlSize: NSControl.ControlSize = .regular) {
        self.items = items
        super.init(frame: .zero)
        trackingMode = .momentary
        segmentStyle = .rounded
        self.controlSize = controlSize
        font = .systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
        target = self
        action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        update(from: [])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func update(from old: [ListBarItem]) {
        if segmentCount != items.count { segmentCount = items.count }
        for (index, item) in items.enumerated() {
            let was = old.indices.contains(index) ? old[index] : nil
            if was?.symbol != item.symbol || was?.help != item.help {
                setGlyph(of: item, at: index)
                setToolTip(item.help, forSegment: index)
            }
            if was == nil { setWidth(ListBarMetrics.buttonWidth, forSegment: index) }
            if isEnabled(forSegment: index) != item.isEnabled { setEnabled(item.isEnabled, forSegment: index) }
        }
    }

    private func setGlyph(of item: ListBarItem, at index: Int) {
        setImage(ListBarMetrics.glyph(item.symbol, help: item.help, size: controlSize), forSegment: index)
    }

    @objc private func clicked() {
        guard items.indices.contains(selectedSegment) else { return }
        items[selectedSegment].action()
    }
}

// MARK: - ━━━━━━━━━━ 14. Placeholder ━━━━━━━━━━
///
///   Placeholder(glyph: "magnifyingglass", title: "No Results", message: "Try another search.",
///               actionTitle: "Clear Search", action: { clear() })
///   Placeholder(emblem: .progress, title: "Comparing…", message: progress, style: .compact)
///   Placeholder(message: "No results.")                        // one line of text
///   table.listPlaceholder(rows.isEmpty ? "No items." : nil)    // the same, over an empty list
///   table.listPlaceholder("Reading…", isWorking: true)         // with a spinner above
///
/// What a view shows while it has nothing else to. The glyph, the title and the first line of the
/// message are always in the same places, whatever the message's length and with or without a
/// button: a longer message only reaches further down. Going from one placeholder to the next, or
/// from a spinner to a result, moves nothing.

struct Placeholder: View {
    enum Emblem: Equatable {
        case symbol(String)
        /// A spinner, in the space of a symbol.
        case progress
    }

    /// The sizes and colors. `.standard` fills a window's main area, `.compact` a smaller one.
    struct Style: Sendable {
        /// The space of the emblem, for all of them: symbols differ in height.
        var emblemHeight: CGFloat = 100
        var symbolSize: CGFloat = 64
        var symbolStyle: HierarchicalShapeStyle = .tertiary
        var emblemToTitle: CGFloat = 16
        var titleFont: Font = .title2.weight(.medium)
        var titleStyle: HierarchicalShapeStyle = .secondary
        var titleToMessage: CGFloat = 8
        var messageFont: Font = .body
        var messageStyle: HierarchicalShapeStyle = .secondary
        var messageWidth: CGFloat = 320
        /// How many lines of message are centered with the rest. What a longer one adds hangs
        /// below; so does the button.
        var centeredMessageLines = 1
        var messageToAction: CGFloat = 16
        var background: Color? = Color(nsColor: .controlBackgroundColor).opacity(0.5)

        static let standard = Style()
        static let compact = Style(emblemHeight: 46, symbolSize: 38, symbolStyle: .secondary, emblemToTitle: 14,
                                   titleFont: .title2, titleStyle: .primary, titleToMessage: 6, messageFont: .callout,
                                   messageWidth: 460, centeredMessageLines: 2, background: nil)
    }

    let emblem: Emblem?
    let title: String?
    let message: String?
    let actionTitle: String?
    let action: (() -> Void)?
    let style: Style
    /// Of the message alone: a spinner with it.
    private var isWorking = false

    /// Both `actionTitle` and `action` for a button under the message.
    init(emblem: Emblem, title: String? = nil, message: String? = nil, actionTitle: String? = nil,
         action: (() -> Void)? = nil, style: Style = .standard) {
        self.emblem = emblem
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
        self.style = style
    }

    /// `glyph` is an SF Symbol's name.
    init(glyph: String, title: String? = nil, message: String? = nil, actionTitle: String? = nil,
         action: (() -> Void)? = nil, style: Style = .standard) {
        self.init(emblem: .symbol(glyph), title: title, message: message, actionTitle: actionTitle, action: action, style: style)
    }

    /// The message alone, centered: for a list or a sheet's results. `isWorking` puts a spinner above it, or
    /// beside it where that is too low, and leaves the message in its place.
    init(message: String, isWorking: Bool = false) {
        emblem = nil
        title = nil
        self.message = message
        actionTitle = nil
        action = nil
        style = Style(messageFont: .system(size: 13), background: nil)
        self.isWorking = isWorking
    }

    var body: some View {
        if emblem == nil {
            Group {
                if isWorking {
                    ViewThatFits(in: .vertical) {
                        line.overlay(alignment: .top) { spinner.alignmentGuide(.top) { $0[.bottom] + 12 } }.padding(.vertical, 32)
                        line.overlay(alignment: .leading) { spinner.alignmentGuide(.leading) { $0[.trailing] + 8 } }
                    }
                } else {
                    line
                }
            }
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            block
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: .center, vertical: Self.anchor))
                .background(style.background ?? .clear)
        }
    }

    private var line: some View {
        Text(message ?? "")
            .font(style.messageFont)
            .foregroundStyle(style.messageStyle)
            .multilineTextAlignment(.center)
    }

    private var spinner: some View { ProgressView().controlSize(.small) }

    /// The content, and a hidden one of the standard length behind it that shares its top. The
    /// frame centers the hidden one, not the content, which would move up by half of every line
    /// added to it.
    private var block: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Color.clear.frame(width: 1, height: style.emblemHeight)
                titleText("X").padding(.top, style.emblemToTitle)
                messageText("X").lineLimit(style.centeredMessageLines, reservesSpace: true).padding(.top, style.titleToMessage)
            }
            .hidden()
            .alignmentGuide(Self.anchor) { $0[VerticalAlignment.center] }
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    emblemView.frame(height: style.emblemHeight)
                    if let title { titleText(title).padding(.top, style.emblemToTitle) }
                    if let message { messageText(message).padding(.top, title == nil ? style.emblemToTitle : style.titleToMessage) }
                }
                .accessibilityElement(children: .combine)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(.borderedProminent)
                        .padding(.top, style.messageToAction)
                }
            }
        }
        .monospacedDigit()
    }

    private enum Anchor: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }
    private static let anchor = VerticalAlignment(Anchor.self)

    @ViewBuilder
    private var emblemView: some View {
        switch emblem {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: style.symbolSize))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(style.symbolStyle)
                .accessibilityHidden(true)
        case .progress:
            ProgressView().controlSize(.large)
        case nil:
            EmptyView()
        }
    }

    /// Never more than one line, so that a long one can't push the message down.
    private func titleText(_ text: String) -> some View {
        Text(text)
            .font(style.titleFont)
            .foregroundStyle(style.titleStyle)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: max(style.messageWidth, 460))
    }

    private func messageText(_ text: String) -> some View {
        Text(text)
            .font(style.messageFont)
            .foregroundStyle(style.messageStyle)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: style.messageWidth)
    }
}

extension View {
    /// Covers an empty list with its own row color and `text`, while there is any. `header` leaves
    /// a header row of that height uncovered, `inset` the list's border. While something is being
    /// done that will fill the list, `isWorking` adds a spinner.
    /// Clicks and drops still reach the list.
    func listPlaceholder(_ text: String?, header: CGFloat = 0, inset: CGFloat = 0, isWorking: Bool = false) -> some View {
        overlay {
            if let text {
                Placeholder(message: text, isWorking: isWorking)
                    .background(Color(nsColor: NSColor.alternatingContentBackgroundColors[0]))
                    .padding(.top, header)
                    .padding(inset)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - ━━━━━━━━━━ 15. FileDrop ━━━━━━━━━━
///
///   content.background(FileDropView(isTargeted: $isTargeted) { urls in open(urls) })
///   let view = FileDropNSView(); view.onDrop = { … }           // AppKit; or its content, with
///                                                              // passesClicks off
///
/// Takes files dropped on it, and nothing else: clicks go through to what is below. The files are
/// read from the pasteboard as they are dropped, which is also what gives a sandboxed app access
/// to them; SwiftUI's `onDrop` hands them over later, one at a time and in any order.

struct FileDropView: NSViewRepresentable {
    /// Whether files that would be taken are over the view.
    @Binding var isTargeted: Bool
    var isEnabled = true
    /// Which of the files to take; a drag with none of them is refused. Nil takes all.
    var accepts: ((URL) -> Bool)?
    let onDrop: @MainActor ([URL]) -> Void

    init(isTargeted: Binding<Bool> = .constant(false), isEnabled: Bool = true, accepts: ((URL) -> Bool)? = nil,
         onDrop: @escaping @MainActor ([URL]) -> Void) {
        _isTargeted = isTargeted
        self.isEnabled = isEnabled
        self.accepts = accepts
        self.onDrop = onDrop
    }

    func makeNSView(context: Context) -> FileDropNSView { FileDropNSView() }

    func updateNSView(_ view: FileDropNSView, context: Context) {
        view.isEnabled = isEnabled && context.environment.isEnabled
        view.accepts = accepts
        view.onTargeted = { if isTargeted != $0 { isTargeted = $0 } }
        view.onDrop = onDrop
    }
}

final class FileDropNSView: NSView {
    var isEnabled = true
    var accepts: ((URL) -> Bool)?
    var onTargeted: @MainActor (Bool) -> Void = { _ in }
    var onDrop: @MainActor ([URL]) -> Void = { _ in }

    /// What the drag over the view brings, read once as it enters.
    private var dragged: [URL] = []
    /// The window whose cursor rectangles are off for the drag. From the drag itself, and weak: it
    /// can close with the drag still over it.
    private weak var frozenWindow: NSWindow?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    /// Whether clicks go through the view to what is behind it. Off for one that is itself the
    /// container of what is shown, whose own views need them. Drags don't ask.
    var passesClicks = true

    override func hitTest(_ point: NSPoint) -> NSView? { passesClicks ? nil : super.hitTest(point) }

    private func files(in sender: any NSDraggingInfo) -> [URL] {
        // Not behind a sheet, which has to be dealt with first; AppKit still brings drags here.
        guard isEnabled, sender.draggingDestinationWindow?.attachedSheet == nil else { return [] }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return accepts.map { urls.filter($0) } ?? urls
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dragged = files(in: sender)
        guard !dragged.isEmpty else { return [] }
        onTargeted(true)
        // AppKit resets the cursor about a second after it stops moving, and the arrow it puts
        // back replaces the drag's own cursor. This is the only thing that stops it.
        if frozenWindow == nil, let window = sender.draggingDestinationWindow {
            window.disableCursorRects()
            frozenWindow = window
        }
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isEnabled && !dragged.isEmpty ? .copy : [] }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { finish() }

    /// Also after a drop that was refused, which isn't announced any other way.
    override func draggingEnded(_ sender: any NSDraggingInfo) { finish() }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        // Not as the drag enters, where it upsets the drag's own messages.
        sender.animatesToDestination = false
        return isEnabled && !dragged.isEmpty
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = files(in: sender)
        finish()
        guard !urls.isEmpty else { return false }
        // Once the drag is over: there may be a question to ask, and the Finder would wait with it.
        DispatchQueue.main.async { [onDrop] in onDrop(urls) }
        return true
    }

    private func finish() {
        if !dragged.isEmpty { onTargeted(false) }
        dragged = []
        frozenWindow?.enableCursorRects()
        frozenWindow = nil
    }

    /// A view taken away in the middle of a drag hears no more of it.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        // Next turn: SwiftUI takes views away while it updates, when its state can't be changed.
        if newWindow == nil, !dragged.isEmpty { DispatchQueue.main.async { [self] in finish() } }
    }
}

// MARK: - ━━━━━━━━━━ 16. StatusLevel ━━━━━━━━━━
///
///   SymbolBadge(.warning)
///   SymbolBadge(.success, diameter: 22)

/// How something stands: a glyph on a color, for a `SymbolBadge`.
enum StatusLevel: Sendable, Hashable {
    case success, working, inactive, info, warning, failure

    var glyph: String {
        switch self {
        case .success: "checkmark"
        case .working: "power"
        case .inactive: "minus"
        case .info: "info"
        case .warning: "exclamationmark"
        case .failure: "xmark"
        }
    }

    var color: Color {
        switch self {
        case .success: .green
        case .working, .info: .blue
        case .inactive: .gray
        case .warning: .orange
        case .failure: .red
        }
    }
}

extension SymbolBadge {
    init(_ level: StatusLevel, diameter: CGFloat = 16) {
        self.init(systemName: level.glyph, color: level.color, diameter: diameter)
    }
}
