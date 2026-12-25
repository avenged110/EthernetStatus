// MARK: - AppDelegate.swift
// Copyright © 2025 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
// The entry point and app delegate: starts logging, the status menu and the Ethernet monitor, and
// quits in good order.

import Cocoa

// MARK: - AppState

/// What the monitor last reported. The status menu observes it.
@MainActor @Observable
final class AppState {
    var status = EthernetStatus()
}

// MARK: - AppDelegate

// Plain AppKit entry point, as in Toggler. A SwiftUI `App` needs at least one Scene, and
// an empty WindowGroup is not free: closing its window at launch only works once, because
// SwiftUI re-creates the 0×0 window on every reopen event (launching the app again while
// it is running, e.g. from Xcode, Finder or the Dock), and Mission Control then lists
// that invisible window under "Ethernet Status". With no Scene there is nothing to re-create.
//
// LSUIElement in the Info.plist keeps the app out of the Dock.
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, Loggable {
    nonisolated static let logTag = "[AD]"

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // The application doesn't retain its delegate.
        withExtendedLifetime(delegate) { app.run() }
    }

    private let appState = AppState()
    private lazy var menu = EthernetStatusMenu(appState: appState)
    private lazy var monitor = EthernetMonitor { [appState] status in appState.status = status }
    private let quit = QuitSequence()

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Milliseconds, as network events follow one another within a second.
        Logger.bootstrap(.init(fileName: "EthernetStatus.log",
                               destination: .containerLibraryLogs,
                               isEnabled: { Preferences.loggingEnabled },
                               maxFileSizeBytes: 5 * 1024 * 1024,
                               timestampFormat: "yyyy-MM-dd'T'HH:mm:ss.SSS"))
        Logger.prepareLogDirectory()
        log("Ethernet Status \(Bundle.main.versionAndBuild) launched.")

        menu.install()
        Task { await monitor.start() }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func didWake(_ notification: Notification) {
        Task { await monitor.setNeedsEvaluation() }
    }

    // Waits for the logger's final flush, which makes the termination lines, the most valuable
    // ones for a hang on quitting, durable; but not for long, as a menu-bar app that refuses to
    // quit has no UI to say why.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        quit.begin(work: { [self] in
            log("applicationShouldTerminate: Beginning controlled shutdown.")
            menu.prepareForTerminationSynchronously()
            log("Ethernet Status \(Bundle.main.versionAndBuild) terminating.")
        })
    }
}
