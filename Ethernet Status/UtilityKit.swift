// MARK: - UtilityKit.swift
// Copyright © 2026 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
/// Helpers that draw nothing themselves: launching at login, quitting, preferences, watching
/// folders and the date, formatting, links to System Settings, limits on parallel work, and
/// temporary folders.
///
/// STANDARDIZED HELPERS — one file, in every project. An app hooks in from its own code and
/// never edits this file.
///
/// CONTENTS
/// ────────
///   1. LoginItemManager — `isEnabled` and `setEnabled(_:)`, the app as a login item. Its
///                         checkbox is ControlKit's `LaunchAtLoginToggle`.
///   2. LogFileMonitor   — an observable that knows whether the log file exists. ControlKit's
///                         `SettingsLoggingSection` gates its buttons on it.
///   3. PrivateSymbol    — `PrivateSymbol.image(_:fallback:)` and `.nsImage(_:fallback:)`: a glyph
///                         from Apple's private symbol set (CoreGlyphsPrivate), or a public
///                         SF Symbol when this system doesn't have it.
///   4. QuitSequence     — quitting with something to ask or finish first, within a time limit.
///   5. Preferences      — `UserDefaults.setIfChanged(_:forKey:)`.
///   6. FolderStream     — changes in folders, from FSEvents.
///   7. CurrentDay       — today, kept right past midnight.
///   8. Formatting       — version strings, fixed decimals, zero padding, counted nouns.
///   9. SystemSettings   — opens System Settings at a pane.
///  10. TaskSlots        — lets only so many tasks at a time do something heavy.
///  11. ScratchFolder    — a temporary folder that never stays behind.
///
/// Controls live in ControlKit, windows and panels in WindowKit, menus in MenuKit.
///
/// Needs DebugLogKit (`Loggable`, `Logger`), for sections 1, 2, 4 and 6.
///
/// Private symbols:
///
///   PrivateSymbol.image("bluetooth", fallback: "antenna.radiowaves.left.and.right")  // SwiftUI
///   PrivateSymbol.nsImage("appstore", fallback: "questionmark.app.fill")             // AppKit
///   PrivateSymbol.isAvailable("ethernet")                       // whether the private one exists

import AppKit
import Combine
import CoreServices
import ServiceManagement
import SwiftUI
import Synchronization
import System /// FileDescriptor, for the log directory monitor

// MARK: - ━━━━━━━━━━ 1. LoginItemManager ━━━━━━━━━━

/// Thin wrapper around `SMAppService` for launch-at-login control.
@MainActor
public enum LoginItemManager: Loggable {
    public nonisolated static let logTag = "[LoginItemManager]"

    /// The live system state. Query this rather than caching, since the user can change it
    /// in System Settings while the app is running.
    public static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    public static func setEnabled(_ enabled: Bool) {
        let status = SMAppService.mainApp.status
        /// `.notFound` counts as off: there is nothing registered to remove, and
        /// `unregister()` would only throw.
        let isOff = status == .notRegistered || status == .notFound
        if (enabled && status == .enabled) || (!enabled && isOff) {
            log("Launch at login already \(enabled ? "enabled" : "disabled") — no changes required.")
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
                log("Launch at login enabled successfully.")
            } else {
                try SMAppService.mainApp.unregister()
                log("Launch at login disabled successfully.")
            }
        } catch {
            log("ERROR: Failed to update launch at login to \(enabled ? "enabled" : "disabled") — \(error.localizedDescription)",
                level: .error)
        }
    }
}

// MARK: - ━━━━━━━━━━ 2. LogFileMonitor ━━━━━━━━━━

/// Watches the log file's parent directory and publishes whether the log file currently
/// exists, so Reveal/Clear buttons enable and disable reactively.
///
/// It watches the DIRECTORY, not the file: the file may not exist yet, and a monitor on a
/// non-existent path never fires.
@MainActor
@Observable
public final class LogFileMonitor: Loggable {
    public nonisolated static let logTag = "[LogFileMonitor]"

    public private(set) var logFileExists: Bool = false

    @ObservationIgnored private var source: (any DispatchSourceFileSystemObject)?
    /// The retry waiting to run, if any. `stop()` cancels it, or it would start the monitor again.
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var isRunning = false

    public init() {}

    /// Isolated, so it can read `source` directly. A release on the main actor (the usual
    /// case: SwiftUI dropping the owning view's state) runs it inline; a release elsewhere
    /// runs it on the main actor shortly after.
    isolated deinit {
        source?.cancel()
        retry?.cancel()
    }

    public func start() {
        isRunning = true
        start(retriesRemaining: 3, delay: 0.5)
    }

    public func stop() {
        isRunning = false
        closeSource()
    }

    private func closeSource() {
        source?.cancel()
        source = nil
        retry?.cancel()
        retry = nil
    }

    /// Re-reads the file's existence — call after creating, clearing or deleting the log from
    /// a button action. Starts watching again if the folder could not be watched before.
    public func refresh() {
        if isRunning, source == nil { start() } else { updateExistence() }
    }

    /// Set only when it differs: views follow it, and the folder can be a busy one.
    private func updateExistence() {
        let exists = FileManager.default.fileExists(atPath: Logger.safeLogFileURL.path)
        if logFileExists != exists { logFileExists = exists }
    }

    /// `retriesRemaining` is threaded through so a failing open cannot re-arm a fresh
    /// budget each attempt — retrying via the public `start()` would turn a persistently
    /// unopenable directory into an unbounded retry chain.
    private func start(retriesRemaining: Int, delay: TimeInterval) {
        closeSource()
        updateExistence()

        let path = Logger.logDirectoryURL.path
        guard let descriptor = try? FileDescriptor.open(FilePath(path), .readOnly,
                                                        options: .eventOnly) else {
            log("Failed to open log directory for monitoring: \(path)", level: .warning)
            scheduleRestart(retriesRemaining: retriesRemaining, delay: delay)
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor.rawValue,
            eventMask: [.attrib, .delete, .rename, .write],
            queue: .main)

        /// The handler runs on `DispatchQueue.main`, so `MainActor.assumeIsolated` bridges
        /// that guarantee into the actor system without an async hop. Flags are read through
        /// `self.source` rather than by capturing `source`, which would retain-cycle
        /// (source → handler → source).
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let flags = self.source?.data ?? []
                self.updateExistence()
                if flags.contains(.rename) || flags.contains(.delete) {
                    /// The watched directory went away. A fresh situation rather than a
                    /// continuation of a failing attempt, so the budget starts over.
                    self.closeSource()
                    self.scheduleRestart(retriesRemaining: 3, delay: 0.5)
                }
            }
        }

        /// Runs on the source's own queue, and closes the descriptor it captured — which is
        /// why no descriptor is stored on self.
        source.setCancelHandler { try? descriptor.close() }

        source.resume()
        self.source = source
    }

    /// Retries after the source could not be established.
    ///
    /// Gated on nothing but a re-attempt: a retry only happens when the DIRECTORY could not
    /// be opened, in which case the file cannot exist either, so testing for the file would
    /// never recover. While logging is on, preparing the log makes the folder again first.
    private func scheduleRestart(retriesRemaining: Int, delay: TimeInterval) {
        guard retriesRemaining > 0 else {
            log("Giving up on re-establishing the log directory monitor.", level: .warning)
            return
        }
        retry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.retry = nil
            Logger.prepareLogDirectory()
            self.start(retriesRemaining: retriesRemaining - 1, delay: delay * 2.0)
        }
    }
}

// MARK: - ━━━━━━━━━━ 3. PrivateSymbol ━━━━━━━━━━
///
/// Glyphs from Apple's private symbol set, the CoreGlyphsPrivate bundle inside the private
/// SFSymbols framework, for the few things the public set has no glyph for (`bluetooth`,
/// `ethernet`, `appstore`). The bundle is private, so it may move or lose a glyph in any macOS
/// update: every lookup names a public SF Symbol to use instead, and never comes back empty
/// because of it.
///
/// Images are template images, so they take the foreground style (SwiftUI) or the content tint
/// (AppKit) like a public symbol. One difference: the SwiftUI image is drawn from an NSImage,
/// so it doesn't size itself from `.font`; make it `.resizable()` and give it a frame, or pass
/// `pointSize`.

enum PrivateSymbol {
    /// The bundle, resolved once. Nil on a system where it has moved.
    static let bundle: Bundle? = Bundle(
        path: "/System/Library/PrivateFrameworks/SFSymbols.framework/Versions/A/Resources/CoreGlyphsPrivate.bundle")

    /// Whether the private glyph `name` exists on this system.
    static func isAvailable(_ name: String) -> Bool { privateImage(name) != nil }

    /// The private glyph `name`, or the public SF Symbol `fallback` if it doesn't exist here,
    /// configured with `configuration` when one is given.
    static func nsImage(_ name: String, fallback: String, accessibilityDescription: String? = nil,
                        configuration: NSImage.SymbolConfiguration? = nil) -> NSImage? {
        guard var image = privateImage(name)
                ?? NSImage(systemSymbolName: fallback, accessibilityDescription: accessibilityDescription) else { return nil }
        if let configuration, let configured = image.withSymbolConfiguration(configuration) { image = configured }
        image.isTemplate = true
        if let accessibilityDescription { image.accessibilityDescription = accessibilityDescription }
        return image
    }

    /// The private glyph `name` as a SwiftUI image, or `Image(systemName: fallback)` if it doesn't
    /// exist here. `pointSize` and `weight` configure the private glyph, which `.font` doesn't reach.
    static func image(_ name: String, fallback: String, pointSize: CGFloat? = nil,
                      weight: NSFont.Weight = .regular) -> Image {
        guard var image = privateImage(name) else { return Image(systemName: fallback) }
        if let pointSize, let configured = image.withSymbolConfiguration(.init(pointSize: pointSize, weight: weight)) {
            image = configured
        }
        image.isTemplate = true
        return Image(nsImage: image).renderingMode(.template)
    }

    /// Looked up once per name: a miss is remembered too, so a missing glyph costs one lookup.
    @MainActor private static var cache: [String: NSImage?] = [:]

    private static func privateImage(_ name: String) -> NSImage? {
        let lookup = { () -> NSImage? in
            guard let bundle else { return nil }
            return NSImage(symbolName: name, bundle: bundle, variableValue: 0)
        }
        // Off the main actor, look it up each time rather than share the cache across threads.
        guard Thread.isMainThread else { return lookup() }
        return MainActor.assumeIsolated {
            if let cached = cache[name] { return cached?.copy() as? NSImage }
            let found = lookup()
            cache[name] = .some(found)
            return found?.copy() as? NSImage
        }
    }
}

// MARK: - ━━━━━━━━━━ 4. QuitSequence ━━━━━━━━━━
///
/// Quitting an app that has something to finish or to ask first:
///
///   private let quit = QuitSequence()
///
///   func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
///       quit.begin(confirm: { await store.maySafelyQuit() }) { [self] in   // confirm is optional
///           await server.stop()
///           tearDown()
///       }
///   }
///
/// AppKit waits while `confirm` asks, however long the person takes. Then the work runs, the log is
/// written out, and the app quits; or it quits when `limit` has passed, whatever is still running: a
/// disk or server that no longer answers must not leave an app that can't be quit.
///
/// `withTimeLimit` is the same limit for anything else.

@MainActor
final class QuitSequence: Loggable {
    nonisolated static let logTag = "[Quit]"

    private enum State { case idle, running, finished }
    private var state = State.idle

    /// Whether everything has run. `applicationWillTerminate` also comes in ways that never asked.
    var isFinished: Bool { state == .finished }

    init() {}

    /// For `applicationShouldTerminate`, which AppKit can call again while the first call is still
    /// being dealt with (a second ⌘Q). `confirm` returns false to stay open. `afterwards` runs last,
    /// also when the work was not waited for.
    func begin(limit: Duration = .seconds(2), confirm: (@MainActor () async -> Bool)? = nil,
               work: @escaping @MainActor () async -> Void = {},
               afterwards: @escaping @MainActor () -> Void = {}) -> NSApplication.TerminateReply {
        switch state {
        case .finished: return .terminateNow
        case .running: return .terminateLater
        case .idle: state = .running
        }
        Task {
            if let confirm, await !confirm() {
                state = .idle
                NSApp.reply(toApplicationShouldTerminate: false)
                return
            }
            let finished = await withTimeLimit(limit) {
                await work()
                await Logger.shutdownLoggingAwaiting()
            }
            if !finished { log("Quitting without waiting any longer than \(limit)", level: .warning) }
            afterwards()
            state = .finished
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Runs `work`, and returns when it is done or when `limit` has passed, whichever is first: true if it
/// is done. Work that isn't is canceled, but goes on until it notices.
@MainActor
func withTimeLimit(_ limit: Duration, _ work: @escaping @MainActor () async -> Void) async -> Bool {
    await withCheckedContinuation { continuation in
        var isDecided = false
        func decide(_ finished: Bool) {
            guard !isDecided else { return }
            isDecided = true
            continuation.resume(returning: finished)
        }
        let task = Task {
            await work()
            decide(true)
        }
        Task {
            try? await Task.sleep(for: limit)
            guard !isDecided else { return }
            task.cancel()
            decide(false)
        }
    }
}

// MARK: - ━━━━━━━━━━ 5. Preferences ━━━━━━━━━━
///
///   if defaults.setIfChanged(newValue, forKey: Keys.port) { changed.send(Keys.port) }

extension UserDefaults {
    /// Stores `value` unless the key already has it, and returns whether it did: every write is
    /// announced to all of the app, changed or not. A registered default counts as had. No value at
    /// all never does, not even as false, 0 or an empty list: what reads the key may take its
    /// absence for something else.
    @discardableResult
    func setIfChanged<T: Equatable>(_ value: T, forKey key: String) -> Bool {
        if let current = object(forKey: key) as? NSObject, current.isEqual(value as AnyObject) { return false }
        set(value, forKey: key)
        return true
    }
}

// MARK: - ━━━━━━━━━━ 6. FolderStream ━━━━━━━━━━
///
///   stream = FolderStream(folders, latency: 1, fileEvents: true) { events in rescan() }
///   if stream == nil { fallBackToPolling() }
///   stream = nil                                 // stops it
///
/// Changes at and below some folders, from FSEvents: nothing is polled, and it works in the
/// background too. It doesn't hear of what other computers write to a network volume.
///
/// Which events matter is the app's to decide (its direct children, visible files, …), as is how
/// long to let a burst settle beyond `latency`.

final class FolderStream: Sendable, Loggable {
    nonisolated static let logTag = "[FolderStream]"

    struct Event: Sendable {
        /// With symbolic links resolved: /private/tmp for /tmp.
        let path: String
        /// A watched folder itself was moved or deleted, or its volume is gone.
        let isRootChange: Bool
        /// Events were lost, and everything below `path` may have changed.
        let mustRescan: Bool
    }

    private let state: Mutex<Handle?>

    /// What FSEvents calls into. The stream retains it, so an event that is being delivered as the
    /// owner goes away has something to be delivered to.
    private final class Relay: Sendable {
        let isActive = Mutex(true)
        let handler: @Sendable ([Event]) -> Void
        init(_ handler: @escaping @Sendable ([Event]) -> Void) { self.handler = handler }
    }

    /// The stream, only ever touched on `queue` once it has started.
    @safe private struct Handle: @unchecked Sendable {
        let stream: FSEventStreamRef
        let queue: DispatchQueue
        let relay: Relay
    }

    /// Nil if the folders can't be watched. `latency` is how many seconds of changes come as one
    /// call. With `fileEvents`, a change of a file names that file, and files edited in place are
    /// heard of; without, only the folder that something was added to or removed from. `handler` is
    /// called on `queue`.
    init?(_ folders: [URL], latency: TimeInterval = 0.5, fileEvents: Bool = false,
          queue: DispatchQueue = DispatchQueue(label: "FolderStream", qos: .utility),
          handler: @escaping @Sendable ([Event]) -> Void) {
        let paths = folders.map { $0.path(percentEncoded: false) }
        let relay = Relay(handler)
        var context = unsafe FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(relay).toOpaque(),
            retain: { info in
                if let info = unsafe info { _ = unsafe Unmanaged<Relay>.fromOpaque(info).retain() }
                return unsafe info
            },
            release: { info in if let info = unsafe info { unsafe Unmanaged<Relay>.fromOpaque(info).release() } },
            copyDescription: nil)
        var flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer
        if fileEvents { flags |= kFSEventStreamCreateFlagFileEvents }
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info = unsafe info else { return }
            let relay = unsafe Unmanaged<Relay>.fromOpaque(info).takeUnretainedValue()
            guard relay.isActive.withLock({ $0 }),
                  let paths = unsafe Unmanaged<NSArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
            let flags = unsafe Array(UnsafeBufferPointer(start: flags, count: count))
            relay.handler(zip(paths, flags).map { path, flags in
                func has(_ mask: Int...) -> Bool { mask.contains { flags & FSEventStreamEventFlags($0) != 0 } }
                return Event(path: path, isRootChange: has(kFSEventStreamEventFlagRootChanged, kFSEventStreamEventFlagUnmount),
                             mustRescan: has(kFSEventStreamEventFlagMustScanSubDirs, kFSEventStreamEventFlagKernelDropped,
                                             kFSEventStreamEventFlagUserDropped))
            })
        }
        guard !paths.isEmpty,
              let stream = unsafe FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                                      FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                                      FSEventStreamCreateFlags(flags)) else {
            state = Mutex(nil)
            Self.log("Can't watch \(paths)", level: .error)
            return nil
        }
        unsafe FSEventStreamSetDispatchQueue(stream, queue)
        guard unsafe FSEventStreamStart(stream) else {
            unsafe FSEventStreamInvalidate(stream)
            unsafe FSEventStreamRelease(stream)
            state = Mutex(nil)
            Self.log("Can't start watching \(paths)", level: .error)
            return nil
        }
        state = unsafe Mutex(Handle(stream: stream, queue: queue, relay: relay))
        Self.log("Watching \(paths)")
    }

    deinit { stop() }

    /// No event is handed over any more once this returns, except one that already is on another
    /// thread. Safe from anywhere, `handler` included.
    func stop() {
        guard let handle = state.withLock({ handle in
            defer { handle = nil }
            return handle
        }) else { return }
        handle.relay.isActive.withLock { $0 = false }
        // After any event being delivered, never in the middle of one, and never waited for: this
        // may be running on that same queue.
        handle.queue.async {
            unsafe FSEventStreamStop(handle.stream)
            unsafe FSEventStreamInvalidate(handle.stream)
            unsafe FSEventStreamRelease(handle.stream)
        }
    }
}

// MARK: - ━━━━━━━━━━ 7. CurrentDay ━━━━━━━━━━
///
///   CurrentDay.shared.today          // in a view's body: the view updates as the day turns
///
/// Keeps "Today" right in an app that is left running overnight.
///
/// The system announces a new day, and changes of the clock and time zone. A Mac that was asleep at
/// midnight can wake before the announcement, so waking checks too, and so does a timer for just past
/// midnight, in case one is missed. Each only looks at the date; what doesn't change isn't published.

@MainActor
@Observable
final class CurrentDay {
    static let shared = CurrentDay()

    /// The calendar whose days are meant. Set it at launch for an app that pins its own; otherwise
    /// it is the person's, following their settings.
    static var calendar: Calendar = .autoupdatingCurrent { didSet { shared.refresh() } }

    /// The start of today.
    private(set) var today: Date

    /// Its year. Not observed: it is for a default or a range's end, read as a view is made, where
    /// it must not make the view depend on it.
    @ObservationIgnored private(set) var year: Int

    /// Sends the new `today` after each change.
    @ObservationIgnored let dayChanged = PassthroughSubject<Date, Never>()

    @ObservationIgnored private var midnight: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    private init() {
        let day = Self.calendar.startOfDay(for: Date())
        today = day
        year = Self.calendar.component(.year, from: day)
        func observe(_ name: Notification.Name, in center: NotificationCenter) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { CurrentDay.shared.refresh() }
            })
        }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observe(name, in: .default)
        }
        observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter)
        awaitMidnight()
    }

    /// Looks at the date again.
    func refresh() {
        let day = Self.calendar.startOfDay(for: Date())
        let newYear = Self.calendar.component(.year, from: day)
        if year != newYear { year = newYear }
        if day != today {
            today = day
            dayChanged.send(day)
        }
        awaitMidnight()
    }

    private func awaitMidnight() {
        midnight?.cancel()
        // From the start of today, not 24 hours from now: a day with a clock change has 23 or 25.
        guard let tomorrow = Self.calendar.date(byAdding: .day, value: 1, to: today) else { return }
        // A second past it, so that it is over.
        let seconds = max(1, tomorrow.timeIntervalSinceNow + 1)
        midnight = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }
}

// MARK: - ━━━━━━━━━━ 8. Formatting ━━━━━━━━━━
///
///   Bundle.main.versionAndBuild      // "1.2 (34)"
///   3.14159.fixed(2)                 // "3.14"
///   7.zeroPadded(2)                  // "07"
///   3.counted("file")                // "3 files"

extension Bundle {
    /// "1.2"; "?" if it has none.
    var version: String { object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    var build: String { object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    /// "1.2 (34)".
    var versionAndBuild: String { "\(version) (\(build))" }
}

extension BinaryFloatingPoint {
    /// Always with exactly `digits` decimals, a period before them, and no thousands separators, in
    /// any locale: for logs and file formats, not for people.
    func fixed(_ digits: Int) -> String {
        // The one format string there is, and it always takes an Int and a Double.
        unsafe String(format: "%.*f", digits, Double(self))
    }

    /// As an Int, cut toward zero. `Int(_:)` traps on what doesn't fit; this gives the nearest
    /// Int, and 0 for NaN.
    var saturatingInt: Int {
        if isNaN { return 0 }
        // Int.max itself isn't a floating-point number: it rounds up to the first that is too large.
        if self >= Self(Int.max) { return .max }
        if self < Self(Int.min) { return .min }
        return Int(self)
    }
}

extension BinaryInteger {
    /// With zeros in front to at least `width` characters. A minus sign comes before them, and
    /// counts.
    func zeroPadded(_ width: Int, radix: Int = 10) -> String {
        let digits = String(magnitude, radix: radix)
        let sign = self < 0 ? "-" : ""
        return sign + String(repeating: "0", count: max(0, width - sign.count - digits.count)) + digits
    }

    /// The number with its noun: "1 file", "2 files", "0 files".
    func counted(_ singular: String, plural: String? = nil) -> String {
        "\(self) \(self == 1 ? singular : plural ?? singular + "s")"
    }
}

// MARK: - ━━━━━━━━━━ 9. SystemSettings ━━━━━━━━━━
///
///   SystemSettings.open(.privacy("Privacy_Accessibility"))

/// Opens System Settings at one of its panes. The names of the panes aren't documented, so each has
/// something to fall back on, in the end System Settings itself.
@MainActor
enum SystemSettings {
    struct Pane: Sendable {
        /// What follows "x-apple.systempreferences:", the best first.
        let names: [String]

        static let network = Pane(names: ["com.apple.Network-Settings.extension"])
        static let displays = Pane(names: ["com.apple.Displays-Settings.extension"])
        /// Where downloaded profiles are installed.
        static let profiles = Pane(names: ["com.apple.Profiles-Settings.extension", "com.apple.preferences.configurationprofiles"])

        /// A list in Privacy & Security, else that pane itself: "Privacy_Accessibility",
        /// "Privacy_Bluetooth", "Privacy_LocalNetwork"…
        static func privacy(_ list: String) -> Pane {
            Pane(names: ["com.apple.preference.security?\(list)", "com.apple.preference.security"])
        }
    }

    /// Whether anything opened.
    @discardableResult
    static func open(_ pane: Pane) -> Bool {
        for name in pane.names {
            if let url = URL(string: "x-apple.systempreferences:" + name), NSWorkspace.shared.open(url) { return true }
        }
        return NSWorkspace.shared.open(URL(filePath: "/System/Applications/System Settings.app", directoryHint: .isDirectory))
    }
}

// MARK: - ━━━━━━━━━━ 10. TaskSlots ━━━━━━━━━━
///
///   static let decoding = TaskSlots(2)
///   let image = try await decoding.run { try await decode(url) }
///
/// For work that gains nothing from more at once (one disk), or would run out of something (memory,
/// decoders). Those that wait hold up no thread, and get their turn in the order they came. One that
/// is canceled while it waits leaves at once. Work that has a slot must not wait for another of the same
/// slots: once all are taken that way, none is ever given back.

final class TaskSlots: Sendable {
    private struct State {
        var free: Int
        var waiting: [(id: UInt64, turn: CheckedContinuation<Bool, Never>)] = []
        var lastID: UInt64 = 0
    }
    private let state: Mutex<State>

    init(_ count: Int) { state = Mutex(State(free: max(1, count))) }

    /// Runs `work`, away from the caller's actor, once there is a slot for it. Throws what it throws, or
    /// `CancellationError` if the task was canceled before its turn.
    func run<Value: Sendable>(_ work: @concurrent @Sendable () async throws -> Value) async throws -> Value {
        guard await take() else { throw CancellationError() }
        defer { give() }
        try Task.checkCancellation()
        return try await work()
    }

    /// False if the task was canceled.
    private func take() async -> Bool {
        let id = state.withLock { state in
            state.lastID += 1
            return state.lastID
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { turn in
                // Canceled from here on, `onCancel` waits for the lock, and finds the turn in the list.
                let answer: Bool? = state.withLock { state in
                    if Task.isCancelled { return false }
                    if state.free > 0 {
                        state.free -= 1
                        return true
                    }
                    state.waiting.append((id, turn))
                    return nil
                }
                if let answer { turn.resume(returning: answer) }
            }
        } onCancel: {
            let turn = state.withLock { state in state.waiting.firstIndex { $0.id == id }.map { state.waiting.remove(at: $0).turn } }
            turn?.resume(returning: false)
        }
    }

    private func give() {
        let next = state.withLock { state -> CheckedContinuation<Bool, Never>? in
            guard state.waiting.isEmpty else { return state.waiting.removeFirst().turn }
            state.free += 1
            return nil
        }
        next?.resume(returning: true)
    }
}

// MARK: - ━━━━━━━━━━ 11. ScratchFolder ━━━━━━━━━━
///
///   let scratch = try ScratchFolder()
///   defer { scratch.remove() }
///   try data.write(to: scratch.file("cover.jpg"))
///
///   ScratchFolder.removeAll(before: launchDate)       // at launch: what a crash left behind
///
/// A folder of the app's own in the temporary folder, which no other user can look into. It goes with
/// this object, so whoever uses the files has to hold on to it. The `defer` does that, too: without it,
/// Swift may let go of `scratch` right after its last use, while something is still reading the files.
/// Whoever needs to know that there is space should make the folder first, and then look.

final class ScratchFolder: Sendable {
    /// Without the sandbox, all apps share one temporary folder.
    private static let prefix = "\(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName).scratch-"
    /// Deletes what the main thread lets go of. Large files take a while, some 27 ms for each GB, and a window
    /// would stand still. The process ends only once that is done.
    private static let deleter: DispatchQueue = {
        atexit { ScratchFolder.deleter.sync {} }
        return DispatchQueue(label: "ScratchFolder", qos: .utility)
    }()

    let url: URL

    init() throws {
        // What was let go of before has to be gone, so that its space is free again.
        if !Thread.isMainThread { Self.deleter.sync {} }
        url = FileManager.default.temporaryDirectory.appending(path: Self.prefix + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    deinit {
        if Thread.isMainThread {
            Self.deleter.async { [url] in try? FileManager.default.removeItem(at: url) }
        } else {
            remove()
        }
    }

    /// Deletes the folder and what is in it, if that hasn't been done, and returns once it is gone.
    func remove() { try? FileManager.default.removeItem(at: url) }

    /// A place in the folder.
    func file(_ name: String) -> URL { url.appending(path: name, directoryHint: .notDirectory) }

    /// Deletes this app's folders that are older than `date`: with the time of its launch, what a crash
    /// has left. Those of another copy of the app that is running can be among them.
    static func removeAll(before date: Date) {
        let files = FileManager.default
        for url in (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where url.lastPathComponent.hasPrefix(prefix) {
            if let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate, created < date { try? files.removeItem(at: url) }
        }
    }
}
