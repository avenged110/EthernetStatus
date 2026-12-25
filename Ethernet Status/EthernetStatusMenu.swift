// MARK: - EthernetStatusMenu.swift
// Copyright © 2025 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
// The status item, its menu, and the Settings window, over MenuKit and WindowKit.

import Cocoa
import SwiftUI

@MainActor
final class EthernetStatusMenu {
    private let appState: AppState
    private let statusSection = StatusSectionView()

    private let settings = SettingsWindowController(.init(
        title: "Ethernet Status Settings",
        sizing: .fitToContent(width: 500),
        tabs: [.swiftUI(id: "general", title: "General") { GeneralTabView() }],
        // One tab, so no tab bar.
        tabBar: .hidden,
        placement: .centered,
        // An app without a menu bar has no ⌘W in its windows otherwise.
        installsTemporaryMainMenu: true))

    init(appState: AppState) {
        self.appState = appState
    }

    private lazy var menu = MenuController(.init(
        appName: "Ethernet Status",
        icon: { [appState] in
            let connected = appState.status.isConnected
            return .symbol(.menuBar("ethernet", weight: .semibold, isPrivate: true),
                           fallbackSymbol: .menuBar(connected ? "network" : "network.slash"),
                           alpha: connected ? 1.0 : 0.25,
                           accessibilityDescription: connected ? "Connected" : "Disconnected")
        },
        elements: { [weak self] in self?.elements() ?? [] },
        // Reads the status, and keeps a menu that is open current.
        observing: { [weak self] in self?.updateStatusSection() }))

    // MARK: - Lifecycle

    func install() { menu.install() }

    func prepareForTerminationSynchronously() {
        settings.close()
        menu.prepareForTerminationSynchronously()
    }

    // MARK: - Menu

    private func updateStatusSection() {
        statusSection.update(appState.status, showsAddress: Preferences.showAddress)
    }

    private func elements() -> [MenuElement] {
        var elements: [MenuElement] = [
            .custom(id: "status",
                    make: { [statusSection] in statusSection },
                    update: { [weak self] _ in self?.updateStatusSection() }),
            .separator,
        ]
        if Preferences.showInterfaces {
            elements += [
                .submenu(id: "interfaces", title: "Interfaces") { [weak self] in self?.interfaceElements() ?? [] },
                .separator,
            ]
        }
        return elements + [
            .action(id: "settings", title: "Settings…", key: ",") { [settings] in settings.open() },
            .action(id: "network", title: "Network Settings…", key: "/") { SystemSettings.open(.network) },
            .separator,
            .about(title: "About Ethernet Status…"),
            .separator,
            .quit(title: "Quit Ethernet Status"),
        ]
    }

    /// The interface in use comes first.
    private func interfaceElements() -> [MenuElement] {
        let active = appState.status.interface
        let interfaces = InterfaceReader.details(linkedOnly: !Preferences.showPhantomInterfaces)
        guard !interfaces.isEmpty else { return [.info("No Interfaces Present")] }

        let groups = (interfaces.filter { $0.bsdName == active } + interfaces.filter { $0.bsdName != active })
            .map { interface -> [MenuElement] in
                let details = [
                    interface.bsdName == active ? "Primary: Active" : nil,
                    "BSD Name: \(interface.bsdName)",
                    interface.macAddress.map { "MAC: \($0)" },
                    interface.ipv4Address.map { "IPv4: \($0)" },
                    interface.vendor.map { "Vendor: \($0)" },
                    interface.model.map { "Model: \($0)" },
                ]
                return [.groupHeading(interface.friendlyName ?? interface.bsdName)]
                    + details.compactMap { $0 }.map { .detail($0) }
            }
        return Array(groups.joined(separator: [MenuElement.separator]))
    }
}
