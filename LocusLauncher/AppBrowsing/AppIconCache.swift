import AppKit
import Observation
import UniformTypeIdentifiers

/// App icons pre-rendered at the size the list draws them, so scrolling never asks the system for
/// an icon or scales a full-size one. An update to an app changes its key, so its icon is drawn
/// again.
@Observable
final class AppIconCache {
    nonisolated static let pointSize: CGFloat = 32

    private struct Key: Hashable {
        let url: URL
        let lastModified: Date?

        init(_ app: IndexedApp) {
            url = app.url
            lastModified = app.lastModified
        }
    }

    /// The light or dark appearance the icons are drawn in. The system hands out an app's icon in
    /// the mode of the moment, so a switch between modes redraws every icon.
    private(set) var appearance: NSAppearance.Name?

    private var icons: [Key: NSImage] = [:]
    @ObservationIgnored private var loads: [Key: Task<NSImage, Never>] = [:]
    @ObservationIgnored private var prewarm: Task<Void, Never>?
    @ObservationIgnored private var apps: [IndexedApp] = []
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?

    // The generic app icon looks the same in light and dark mode, so it's drawn only once.
    @ObservationIgnored lazy var placeholder: NSImage = Self.render(NSWorkspace.shared.icon(for: .applicationBundle))
        .map(Self.image) ?? NSImage(size: NSSize(width: Self.pointSize, height: Self.pointSize))

    /// Renders icons for every indexed app in the background, so the list rarely waits on one.
    func start(observing appIndex: AppIndexStore) {
        appearance = NSApp.effectiveAppearance.name
        Task { [weak self] in
            for await apps in Observations({ appIndex.apps }) {
                self?.refresh(for: apps)
            }
        }
        // Combine's `values` on this publisher delivers only the first value, so it's plain KVO.
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            // AppKit changes the app's appearance on the main thread.
            MainActor.assumeIsolated {
                self?.redraw(for: NSApp.effectiveAppearance.name)
            }
        }
    }

    func cachedIcon(for app: IndexedApp) -> NSImage? {
        icons[Key(app)]
    }

    func icon(for app: IndexedApp) async -> NSImage {
        let key = Key(app)
        if let icon = icons[key] {
            return icon
        }
        if let load = loads[key] {
            return await load.value
        }

        let appearance = appearance
        let load = Task {
            let icon = await Self.renderIcon(at: app.url).map(Self.image) ?? placeholder
            // A render that began before a switch between light and dark mode has the old look.
            guard appearance == self.appearance else {
                return await self.icon(for: app)
            }
            icons[key] = icon
            loads[key] = nil
            return icon
        }
        loads[key] = load
        return await load.value
    }

    private func redraw(for newAppearance: NSAppearance.Name) {
        guard newAppearance != appearance else { return }
        appearance = newAppearance
        icons = [:]
        loads = [:]
        refresh(for: apps)
    }

    private func refresh(for apps: [IndexedApp]) {
        self.apps = apps
        let current = Set(apps.map(Key.init))
        icons = icons.filter { current.contains($0.key) }

        prewarm?.cancel()
        prewarm = Task { [weak self] in
            // One icon at a time in list order, so the rows at the top are ready first and a large
            // index doesn't occupy every core.
            for app in apps {
                guard !Task.isCancelled, let self else { return }
                _ = await icon(for: app)
            }
        }
    }

    /// Some system apps, such as Safari, are symlinks into `/System/Cryptexes`, and the icon of a
    /// symlink carries an alias arrow.
    @concurrent
    private nonisolated static func renderIcon(at url: URL) async -> CGImage? {
        render(NSWorkspace.shared.icon(forFile: url.resolvingSymlinksInPath().path))
    }

    // Always 2x: Retina is the common case, and a 1x screen scales it down by exactly half.
    private nonisolated static func render(_ icon: NSImage) -> CGImage? {
        let pixels = Int(pointSize * 2)
        guard let context = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private nonisolated static func image(from cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
    }
}
