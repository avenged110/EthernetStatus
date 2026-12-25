// MARK: - Preferences.swift
// Copyright © 2025 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
// The app's preferences. The Settings window writes them, through the keys; everything else reads
// them here.

import Foundation

/// All are off until turned on, which is what `bool(forKey:)` gives for one that was never set.
enum Preferences {
    static let loggingEnabledKey        = "preferences.loggingEnabled"
    static let showAddressKey           = "preferences.showAddress"
    static let showInterfacesKey        = "preferences.showInterfaces"
    static let showPhantomInterfacesKey = "preferences.showPhantomInterfaces"

    static var loggingEnabled:        Bool { UserDefaults.standard.bool(forKey: loggingEnabledKey) }
    static var showAddress:           Bool { UserDefaults.standard.bool(forKey: showAddressKey) }
    static var showInterfaces:        Bool { UserDefaults.standard.bool(forKey: showInterfacesKey) }
    static var showPhantomInterfaces: Bool { UserDefaults.standard.bool(forKey: showPhantomInterfacesKey) }
}
