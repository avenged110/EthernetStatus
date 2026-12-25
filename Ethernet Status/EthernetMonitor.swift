// MARK: - EthernetMonitor.swift
// Copyright © 2025 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
// Follows the Mac's Ethernet connection: whether there is one, through which interface, and with
// which address.

import Foundation
import Network
import SystemConfiguration

// MARK: - EthernetStatus

/// The Mac's Ethernet connection.
struct EthernetStatus: Equatable, Sendable {
    /// The BSD name of the interface in use. Nil if no Ethernet interface has a link.
    var interface: String?
    var ipv4Address: String?

    var isConnected: Bool { interface != nil }
}

extension EthernetStatus {
    /// With several links up, the interface the system itself uses first counts; else one that has an
    /// address; else the one with the lowest number (en2 before en10).
    init(_ network: NetworkSnapshot, ethernet names: [String]) {
        let linked = names.filter(network.hasLink)
            .sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        interface = linked.first { $0 == network.primaryInterface }
            ?? linked.first { network.ipv4Address(of: $0) != nil }
            ?? linked.first
        ipv4Address = interface.flatMap(network.ipv4Address)
    }
}

// MARK: - EthernetMonitor

/// Reports each change of the `EthernetStatus`, for as long as the app runs.
///
/// SCDynamicStore announces links, addresses and interfaces that come and go. NWPathMonitor and
/// waking from sleep are second sources, should an announcement be missed. None of them is asked
/// what changed: each only leads to another look at everything, a few milliseconds of work.
actor EthernetMonitor: Loggable {
    static let logTag = "[EthernetMonitor]"

    private let onChange: @MainActor (EthernetStatus) -> Void

    /// The last status reported. The first look always reports.
    private var status: EthernetStatus?

    /// The actor runs on this queue, and the store and the path monitor call back on it, so the store
    /// is never in use twice at once. The main thread's run loop would hold the calls back for as long
    /// as a menu is open.
    private let queue = DispatchSerialQueue(label: "app.EthernetStatus.monitor")
    nonisolated var unownedExecutor: UnownedSerialExecutor { unsafe queue.asUnownedSerialExecutor() }

    private let pathMonitor = NWPathMonitor()
    private var store: SCDynamicStore?

    /// The next look, while one is due.
    private var evaluation: Task<Void, Never>?
    /// When the changes began that it waits out.
    private var burstStart: ContinuousClock.Instant?

    init(onChange: @escaping @MainActor (EthernetStatus) -> Void) {
        self.onChange = onChange
    }

    /// Call once, at launch.
    func start() async {
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { await self?.setNeedsEvaluation() }
        }
        pathMonitor.start(queue: queue)
        await evaluate()
    }

    /// Looks again once things have been quiet for a moment, so that a link that drops only briefly
    /// isn't reported, but within a second, however many changes keep coming.
    func setNeedsEvaluation() {
        let now = ContinuousClock.now
        let start = burstStart ?? now
        burstStart = start
        evaluate(at: min(now + .milliseconds(150), start + .seconds(1)))
    }

    /// Takes the place of a look that is already due.
    private func evaluate(at time: ContinuousClock.Instant) {
        evaluation?.cancel()
        evaluation = Task {
            try? await Task.sleep(until: time, clock: .continuous)
            guard !Task.isCancelled else { return }
            // Before looking, so that a change from here on leads to another look.
            evaluation = nil
            burstStart = nil
            await evaluate()
        }
    }

    private func evaluate() async {
        if store == nil { store = connect() }
        guard let store, let network = NetworkSnapshot(store), let names = InterfaceReader.ethernetNames() else {
            // What is on screen stays: not knowing isn't being disconnected. The next try gets a store
            // of its own, and comes sooner if something changes.
            log("The network's state can't be read; trying again in 10 seconds.", level: .error)
            if let store { SCDynamicStoreSetDispatchQueue(store, nil) }
            store = nil
            evaluate(at: .now + .seconds(10))
            return
        }
        let current = EthernetStatus(network, ethernet: names)
        guard current != status else { return }
        status = current
        log("Status: connected=\(current.isConnected), interface=\(current.interface ?? "none"), address=\(current.ipv4Address ?? "none"); Ethernet interfaces: \(names.joined(separator: ", "))")
        await onChange(current)
    }

    // MARK: - SCDynamicStore

    /// What the store calls into. The store retains it, so a call that is under way as the monitor
    /// goes away still has something to arrive at.
    private final class Relay: Sendable {
        let changed: @Sendable () -> Void
        init(_ changed: @escaping @Sendable () -> Void) { self.changed = changed }
    }

    /// A store that announces changes of what a `NetworkSnapshot` holds.
    private func connect() -> SCDynamicStore? {
        let relay = Relay { [weak self] in
            Task { await self?.setNeedsEvaluation() }
        }
        var context = unsafe SCDynamicStoreContext(
            version: 0, info: Unmanaged.passUnretained(relay).toOpaque(),
            retain: { info in unsafe UnsafeRawPointer(Unmanaged<Relay>.fromOpaque(info).retain().toOpaque()) },
            release: { info in unsafe Unmanaged<Relay>.fromOpaque(info).release() },
            copyDescription: nil)
        let store = withExtendedLifetime(relay) {
            unsafe SCDynamicStoreCreate(nil, "EthernetMonitor" as CFString, { _, _, info in
                guard let info = unsafe info else { return }
                unsafe Unmanaged<Relay>.fromOpaque(info).takeUnretainedValue().changed()
            }, &context)
        }
        guard let store,
              SCDynamicStoreSetNotificationKeys(store, NetworkSnapshot.keys as CFArray, NetworkSnapshot.patterns as CFArray),
              SCDynamicStoreSetDispatchQueue(store, queue) else { return nil }
        return store
    }
}
