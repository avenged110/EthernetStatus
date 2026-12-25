// MARK: - StatusSectionView.swift
// Copyright © 2025 avenged110.
// SPDX-License-Identifier: GPL-3.0-only
// The top of the menu: whether there is an Ethernet connection, and its address.

import Cocoa

final class StatusSectionView: NSView {
    private let linkBadge = StatusSectionView.makeBadge()
    private let linkLabel = NSTextField(labelWithString: "")
    private let addressBadge = StatusSectionView.makeBadge()
    private let addressLabel = NSTextField(labelWithString: "")
    private let addressRow: NSStackView

    private static let font = NSFont.systemFont(ofSize: 14)

    init() {
        linkLabel.font = Self.font
        let linkRow = Self.makeRow(linkBadge, linkLabel)
        addressRow = Self.makeRow(addressBadge, addressLabel)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        // A badge draws public symbols only, so this one's glyph lies on top.
        let addressGlyph = NSImageView(image: PrivateSymbol.nsImage(
            "network.connected.to.line.below", fallback: "numbers.rectangle.fill",
            configuration: .init(pointSize: 14, weight: .regular)) ?? NSImage())
        addressGlyph.contentTintColor = .white
        addressGlyph.translatesAutoresizingMaskIntoConstraints = false
        addressBadge.addSubview(addressGlyph)

        let title = NSTextField(labelWithString: "Ethernet")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        let divider = NSBox()
        divider.boxType = .separator
        let heading = NSTextField(labelWithString: "Status")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [title, divider, heading, linkRow, addressRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(12, after: title)
        stack.setCustomSpacing(8, after: divider)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            addressGlyph.centerXAnchor.constraint(equalTo: addressBadge.centerXAnchor),
            addressGlyph.centerYAnchor.constraint(equalTo: addressBadge.centerYAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 300),
        ])
    }

    required init?(coder: NSCoder) { nil }

    private static func makeBadge() -> GlyphBadgeView {
        let badge = GlyphBadgeView()
        badge.diameter = 26
        badge.inkShadow = nil
        return badge
    }

    private static func makeRow(_ badge: NSView, _ label: NSView) -> NSStackView {
        let row = NSStackView(views: [badge, label])
        row.spacing = 8
        return row
    }

    // MARK: - Content

    func update(_ status: EthernetStatus, showsAddress: Bool) {
        linkBadge.content = .symbol(status.isConnected ? "network" : "network.slash", weight: .regular, pointSize: 16)
        linkBadge.fillColor = status.isConnected ? .activeBadge : .inactiveBadge
        linkLabel.stringValue = status.isConnected ? "Connected" : "Disconnected"

        // A stack view gives a hidden row no room.
        addressRow.isHidden = !showsAddress
        addressBadge.fillColor = status.ipv4Address != nil ? .activeBadge : .inactiveBadge
        addressLabel.attributedStringValue = Self.addressText(status)
    }

    /// "192.168.1.20 (en7)", with the interface dimmed.
    private static func addressText(_ status: EthernetStatus) -> NSAttributedString {
        func text(_ string: String, _ color: NSColor) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.foregroundColor: color, .font: font])
        }
        guard let address = status.ipv4Address, let interface = status.interface else {
            return text("No Ethernet-based IP Address", .tertiaryLabelColor)
        }
        let line = NSMutableAttributedString(attributedString: text(address, .labelColor))
        line.append(text(" (\(interface))", .tertiaryLabelColor))
        return line
    }
}

// MARK: - Badge Colors

private extension NSColor {
    static let activeBadge = windowColor { .systemBlue }
    /// As Apple's own menus fill the circle of something that is off.
    static let inactiveBadge = windowColor {
        .tertiaryLabelColor.blended(withFraction: 0.5, of: .quaternaryLabelColor) ?? .tertiaryLabelColor
    }

    /// `color` as it is in a window. In a menu, whose appearance is a vibrant one, the system's colors
    /// have other values, meant to be blended with what is behind the menu. A badge isn't.
    private static func windowColor(_ color: @escaping @Sendable () -> NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let name = appearance.bestMatch(from: [.aqua, .darkAqua]) ?? .aqua
            var resolved = color()
            (NSAppearance(named: name) ?? appearance).performAsCurrentDrawingAppearance {
                resolved = color().usingColorSpace(.sRGB) ?? resolved
            }
            return resolved
        }
    }
}
