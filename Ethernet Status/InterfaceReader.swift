// MARK: - InterfaceReader.swift
// Copyright © 2025 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
// What the system knows about the Ethernet interfaces: their links and addresses, from
// SCDynamicStore, and the hardware behind them.

import Foundation
import IOKit
import SystemConfiguration

// MARK: - NetworkSnapshot

/// Links, addresses and the primary interface, read in one go, so that they belong together.
struct NetworkSnapshot {
    private static let primaryKey = "State:/Network/Global/IPv4"

    /// What it is read from, and changes with.
    static let keys = [primaryKey]
    static let patterns = ["^State:/Network/Interface/en[0-9]+/(Link|IPv4)$"]

    private let values: [String: Any]

    init(values: [String: Any]) { self.values = values }

    /// Nil if the store can't be read.
    init?(_ store: SCDynamicStore) {
        guard let values = SCDynamicStoreCopyMultiple(store, Self.keys as CFArray, Self.patterns as CFArray)
                as? [String: Any] else { return nil }
        self.values = values
    }

    /// The interface most connections go through, Ethernet or not.
    var primaryInterface: String? {
        (values[Self.primaryKey] as? [String: Any])?["PrimaryInterface"] as? String
    }

    func hasLink(_ interface: String) -> Bool {
        value(interface, "Link")?["Active"] as? Bool == true
    }

    /// The interface's first address, the one System Settings shows.
    func ipv4Address(of interface: String) -> String? {
        (value(interface, "IPv4")?["Addresses"] as? [String])?.first
    }

    private func value(_ interface: String, _ entity: String) -> [String: Any]? {
        values["State:/Network/Interface/\(interface)/\(entity)"] as? [String: Any]
    }
}

// MARK: - InterfaceReader

struct EthernetInterfaceInfo {
    let bsdName: String
    let friendlyName: String?
    let macAddress: String?
    let ipv4Address: String?
    let vendor: String?
    let model: String?
}

enum InterfaceReader: Loggable {
    static let logTag = "[InterfaceReader]"

    /// The BSD names of all Ethernet interfaces, with or without a link. Nil if the system can't say.
    static func ethernetNames() -> [String]? {
        ethernetInterfaces()?.map { $0.bsdName }
    }

    /// The details of the Ethernet interfaces. `linkedOnly` leaves out those without a link: adapters
    /// with nothing plugged in, and ports that are only there internally.
    static func details(linkedOnly: Bool) -> [EthernetInterfaceInfo] {
        guard let interfaces = ethernetInterfaces(),
              let store = SCDynamicStoreCreate(nil, "InterfaceReader" as CFString, nil, nil),
              let network = NetworkSnapshot(store) else {
            log("The Ethernet interfaces can't be read.", level: .error)
            return []
        }
        return interfaces.filter { !linkedOnly || network.hasLink($0.bsdName) }.map { bsdName, interface in
            let hardware = hardware(of: bsdName)
            return EthernetInterfaceInfo(
                bsdName: bsdName,
                friendlyName: SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?,
                macAddress: SCNetworkInterfaceGetHardwareAddressString(interface) as String?,
                ipv4Address: network.ipv4Address(of: bsdName),
                vendor: hardware.vendor, model: hardware.model)
        }
    }

    private static func ethernetInterfaces() -> [(bsdName: String, interface: SCNetworkInterface)]? {
        (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface])?.compactMap { interface in
            guard SCNetworkInterfaceGetInterfaceType(interface) == kSCNetworkInterfaceTypeEthernet,
                  let bsdName = SCNetworkInterfaceGetBSDName(interface) as String? else { return nil }
            return (bsdName, interface)
        }
    }

    private static func hardware(of bsdName: String) -> (vendor: String?, model: String?) {
        // Apple can kiss my ass; I'll use the word "master" if I damn well please.
        let service = IOServiceGetMatchingService(kIOMasterPortDefault, [kIOBSDNameKey: bsdName] as CFDictionary)
        guard service != 0 else { return (nil, nil) }
        defer { IOObjectRelease(service) }

        // The interface's own entry has neither: they are in that of its controller, above it.
        func property(_ key: String) -> String? {
            // 'unsafe' only because the plane name is passed as a C string.
            unsafe IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? String
        }
        return (property("IOVendor"), property("IOModel"))
    }
}
