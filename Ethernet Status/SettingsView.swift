// MARK: - SettingsView.swift
// Copyright © 2025 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
// The content of the Settings window, built from ControlKit's rows. The window itself is
// WindowKit's, configured in EthernetStatusMenu.

import SwiftUI

struct GeneralTabView: View, Loggable {
    nonisolated static let logTag = "[GeneralTabView]"

    @AppStorage(Preferences.showAddressKey) private var showAddress = false
    @AppStorage(Preferences.showInterfacesKey) private var showInterfaces = false
    @AppStorage(Preferences.showPhantomInterfacesKey) private var showPhantomInterfaces = false

    var body: some View {
        SettingsPage {
            LaunchAtLoginToggle()

            Divider()

            SettingsDescribedToggle(
                "Show IP Address",
                description: "When available, display the current IPv4 address for the primary, active interface in the menu's Status section.",
                isOn: $showAddress)
                .onChange(of: showAddress) { _, isOn in
                    Self.log("Show Address \(isOn ? "enabled" : "disabled")")
                }

            SettingsDescribedToggle(
                "Show Interfaces Menu",
                description: "Display a submenu enumerating the currently-attached Ethernet interfaces and any associated hardware information.",
                isOn: $showInterfaces)
                .onChange(of: showInterfaces) { _, isOn in
                    Self.log("Show Interfaces \(isOn ? "enabled" : "disabled")")
                }

            SettingsDescribedToggle(
                "Show Internal Interfaces",
                description: "Include internal hardware interfaces in the enumerated list, even those which may not correspond to an actual Ethernet link.",
                isOn: $showPhantomInterfaces,
                isEnabled: showInterfaces)
                // It only has meaning when "Show Interfaces Menu" is on.
                .settingsChildRowInset()
                .onChange(of: showPhantomInterfaces) { _, isOn in
                    Self.log("Show Phantom Interfaces \(isOn ? "enabled" : "disabled")")
                }

            Divider()

            SettingsLoggingSection(loggingEnabledKey: Preferences.loggingEnabledKey)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
