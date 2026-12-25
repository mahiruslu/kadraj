import AppKit
import SwiftUI

/// The small floating windows around a selected region while it is being recorded or scrolled.
@MainActor
enum HUDPanel {
    /// A red outline just outside `region`; clicks go through it.
    static func outline(around region: CGRect) -> NSPanel {
        let rect = region.insetBy(dx: -3, dy: -3)
        let panel = make(size: rect.size)
        panel.setFrameOrigin(rect.origin)
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        let border = NSView(frame: CGRect(origin: .zero, size: rect.size))
        border.wantsLayer = true
        border.layer?.borderColor = NSColor.systemRed.cgColor
        border.layer?.borderWidth = 2
        border.layer?.cornerRadius = 3
        panel.contentView = border
        return panel
    }

    /// Controls below `region`, else above it; only as a last resort inside it.
    static func controls(_ view: some View, for region: CGRect, on screen: NSScreen) -> NSPanel {
        let hosting = FirstMouseHostingView(rootView: view)
        let panel = make(size: hosting.fittingSize)
        panel.contentView = hosting
        place(panel, for: region, on: screen)
        return panel
    }

    static func place(_ panel: NSPanel, for region: CGRect, on screen: NSScreen) {
        let area = screen.visibleFrame, size = panel.frame.size
        var origin = CGPoint(x: region.midX - size.width / 2, y: region.minY - size.height - 12)
        if origin.y < area.minY { origin.y = region.maxY + 12 }
        if origin.y + size.height > area.maxY { origin.y = max(region.minY, area.minY) + 12 }
        origin.x = min(max(area.minX + 8, origin.x), area.maxX - size.width - 8)
        panel.setFrameOrigin(origin)
    }

    private static func make(size: CGSize) -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

extension View {
    /// The rounded material behind every floating control.
    func hudBackground() -> some View {
        padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.15), lineWidth: 1))
    }
}
