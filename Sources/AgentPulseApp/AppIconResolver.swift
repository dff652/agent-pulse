import AppKit
import Foundation

/// Extracts genuine macOS .app icons for locally installed AI coding tools
/// so the dashboard and menu bar popover match the user's real Dock / Launchpad icons.
final class AppIconResolver {
    static let shared = AppIconResolver()

    private let appCandidates: [String: [String]] = [
        "agy": ["Antigravity.app"],
        "orca": ["Orca.app"],
        "gemini-cli": ["Gemini.app"],
        "claude": ["Claude.app"],
        "codex": ["Codex.app"],
        "opencode": ["OpenCode.app"],
    ]

    private let lock = NSLock()
    private var cachedImages: [String: NSImage]? = nil
    private var cachedDataURIs: [String: String]? = nil
    private var cachedVectorNative: [String: NSImage] = [:]
    private var cachedVectorMinimal: [String: NSImage] = [:]

    private func resolveAppPath(candidates: [String]) -> String? {
        let fm = FileManager.default
        let searchRoots = [
            "/Applications",
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
        ]
        for root in searchRoots {
            for name in candidates {
                let full = (root as NSString).appendingPathComponent(name)
                if fm.fileExists(atPath: full) {
                    return full
                }
            }
        }
        return nil
    }

    private func renderPNGDataURI(image: NSImage, pixelSize: Int = 36) -> String? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: pixelSize, height: pixelSize)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    private func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        if cachedImages != nil && cachedDataURIs != nil { return }

        var imgs: [String: NSImage] = [:]
        var uris: [String: String] = [:]
        for (key, names) in appCandidates {
            guard let path = resolveAppPath(candidates: names) else { continue }
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 16, height: 16)
            imgs[key] = icon
            if let uri = renderPNGDataURI(image: icon, pixelSize: 36) {
                uris[key] = uri
            }
        }
        cachedImages = imgs
        cachedDataURIs = uris
    }

    func iconImage(for key: String) -> NSImage? {
        ensureLoaded()
        lock.lock()
        defer { lock.unlock() }
        return cachedImages?[key]
    }

    func engineKey(forSource raw: String) -> String {
        if raw.hasPrefix("agy") { return "agy" }
        if raw.hasPrefix("claude") { return "claude" }
        if raw.hasPrefix("codex") { return "codex" }
        if raw.hasPrefix("pi") { return "pi" }
        if raw == "gemini-cli" || raw == "gemini-bridge" { return "gemini-cli" }
        if raw == "opencode" { return "opencode" }
        if raw == "cline" { return "cline" }
        return ""
    }

    /// Returns a unified brand NSImage matching the main dashboard's icon system:
    /// - `minimal == false`: prefers genuine installed `.app` icon, else official brand vector mark
    /// - `minimal == true`: monochrome template vector mark for every channel
    func brandIconImage(for key: String, minimal: Bool = false) -> NSImage? {
        guard !key.isEmpty && key != "all" else { return nil }
        ensureLoaded()
        lock.lock()
        defer { lock.unlock() }
        if !minimal, let appIcon = cachedImages?[key] {
            return appIcon
        }
        if minimal, let cached = cachedVectorMinimal[key] { return cached }
        if !minimal, let cached = cachedVectorNative[key] { return cached }
        guard let img = renderVectorBrandIcon(key: key, minimal: minimal) else { return nil }
        if minimal {
            cachedVectorMinimal[key] = img
        } else {
            cachedVectorNative[key] = img
        }
        return img
    }

    private func renderVectorBrandIcon(key: String, minimal: Bool) -> NSImage? {
        let size = NSSize(width: 16, height: 16)
        let isMono: Bool
        switch key {
        case "claude", "gemini-cli":
            isMono = minimal
        case "agy", "codex", "pi", "opencode", "cline":
            isMono = true
        default:
            return nil
        }

        let img = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            let scale = min(rect.width, rect.height) / 24.0
            ctx.scaleBy(x: scale, y: scale)
            let monoColor = NSColor.labelColor.cgColor

            switch key {
            case "agy":
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 12.0, y: 2.2))
                p.addLine(to: CGPoint(x: 20.6, y: 20.4))
                p.addQuadCurve(to: CGPoint(x: 17.6, y: 20.8), control: CGPoint(x: 19.6, y: 21.8))
                p.addQuadCurve(to: CGPoint(x: 12.0, y: 15.6), control: CGPoint(x: 14.8, y: 15.6))
                p.addQuadCurve(to: CGPoint(x: 6.4, y: 20.8), control: CGPoint(x: 9.2, y: 15.6))
                p.addQuadCurve(to: CGPoint(x: 3.4, y: 20.4), control: CGPoint(x: 4.4, y: 21.8))
                p.closeSubpath()
                // Inner cutout
                p.move(to: CGPoint(x: 12.0, y: 7.8))
                p.addLine(to: CGPoint(x: 15.4, y: 13.6))
                p.addQuadCurve(to: CGPoint(x: 8.6, y: 13.6), control: CGPoint(x: 12.0, y: 12.0))
                p.closeSubpath()
                ctx.setFillColor(monoColor)
                ctx.addPath(p)
                ctx.fillPath(using: .evenOdd)

            case "claude":
                // Official Anthropic 12-spoke starburst
                let cx: CGFloat = 12, cy: CGFloat = 12
                let outerR: CGFloat = 10.6
                let innerR: CGFloat = 3.2
                let spokes = 12
                let p = CGMutablePath()
                for i in 0..<(spokes * 2) {
                    let angle = (CGFloat(i) * .pi / CGFloat(spokes)) - (.pi / 2.0)
                    let r = (i % 2 == 0) ? outerR : innerR
                    let pt = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                p.closeSubpath()
                let fill = minimal
                    ? monoColor
                    : NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1.0).cgColor
                ctx.setFillColor(fill)
                ctx.addPath(p)
                ctx.fillPath()

            case "codex":
                // Official OpenAI monochrome 6-petal hexagonal blossom
                ctx.setStrokeColor(monoColor)
                ctx.setLineWidth(1.85)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                for k in 0..<6 {
                    ctx.saveGState()
                    ctx.translateBy(x: 12, y: 12)
                    ctx.rotate(by: CGFloat(k) * (.pi / 3.0))
                    let petal = CGMutablePath()
                    petal.move(to: CGPoint(x: 0, y: -3.2))
                    petal.addLine(to: CGPoint(x: 4.9, y: -6.0))
                    petal.addArc(center: CGPoint(x: 2.3, y: -6.6), radius: 3.3, startAngle: 0.15, endAngle: .pi * 1.12, clockwise: true)
                    petal.addLine(to: CGPoint(x: -2.8, y: -1.6))
                    ctx.addPath(petal)
                    ctx.strokePath()
                    ctx.restoreGState()
                }

            case "pi":
                // Official Pi Coding Agent pixel-geometric P mark
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 4, y: 3))
                p.addLine(to: CGPoint(x: 18, y: 3))
                p.addLine(to: CGPoint(x: 18, y: 12))
                p.addLine(to: CGPoint(x: 13, y: 12))
                p.addLine(to: CGPoint(x: 13, y: 16))
                p.addLine(to: CGPoint(x: 9, y: 16))
                p.addLine(to: CGPoint(x: 9, y: 21))
                p.addLine(to: CGPoint(x: 4, y: 21))
                p.closeSubpath()
                p.addRect(CGRect(x: 9, y: 7, width: 4, height: 5))
                ctx.setFillColor(monoColor)
                ctx.addPath(p)
                ctx.fillPath(using: .evenOdd)

            case "gemini-cli":
                // Official Google Gemini 4-point sparkle
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 12, y: 1.5))
                p.addCurve(to: CGPoint(x: 22.5, y: 12), control1: CGPoint(x: 12.8, y: 7.4), control2: CGPoint(x: 16.6, y: 11.2))
                p.addCurve(to: CGPoint(x: 12, y: 22.5), control1: CGPoint(x: 16.6, y: 12.8), control2: CGPoint(x: 12.8, y: 16.6))
                p.addCurve(to: CGPoint(x: 1.5, y: 12), control1: CGPoint(x: 11.2, y: 16.6), control2: CGPoint(x: 7.4, y: 12.8))
                p.addCurve(to: CGPoint(x: 12, y: 1.5), control1: CGPoint(x: 7.4, y: 11.2), control2: CGPoint(x: 11.2, y: 7.4))
                p.closeSubpath()
                if minimal {
                    ctx.setFillColor(monoColor)
                    ctx.addPath(p)
                    ctx.fillPath()
                } else {
                    ctx.addPath(p)
                    ctx.clip()
                    let colors = [
                        NSColor(srgbRed: 0.259, green: 0.522, blue: 0.957, alpha: 1.0).cgColor,
                        NSColor(srgbRed: 0.608, green: 0.447, blue: 0.796, alpha: 1.0).cgColor,
                        NSColor(srgbRed: 0.851, green: 0.396, blue: 0.439, alpha: 1.0).cgColor,
                    ] as CFArray
                    let locs: [CGFloat] = [0.0, 0.55, 1.0]
                    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locs) {
                        ctx.drawLinearGradient(grad, start: CGPoint(x: 3, y: 3), end: CGPoint(x: 21, y: 21), options: [])
                    }
                }

            case "opencode":
                let outer = CGPath(roundedRect: CGRect(x: 3.2, y: 3.2, width: 17.6, height: 17.6), cornerWidth: 4, cornerHeight: 4, transform: nil)
                ctx.setStrokeColor(monoColor)
                ctx.setLineWidth(2.2)
                ctx.addPath(outer)
                ctx.strokePath()
                let inner = CGPath(roundedRect: CGRect(x: 8.5, y: 8.5, width: 7, height: 7), cornerWidth: 1.2, cornerHeight: 1.2, transform: nil)
                ctx.setFillColor(monoColor)
                ctx.addPath(inner)
                ctx.fillPath()

            case "cline":
                let visor = CGPath(roundedRect: CGRect(x: 3, y: 5.5, width: 18, height: 13.5), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil)
                ctx.setStrokeColor(monoColor)
                ctx.setLineWidth(2.0)
                ctx.addPath(visor)
                ctx.strokePath()
                ctx.setFillColor(monoColor)
                ctx.fillEllipse(in: CGRect(x: 7.8, y: 10.6, width: 3.2, height: 3.2))
                ctx.fillEllipse(in: CGRect(x: 13.0, y: 10.6, width: 3.2, height: 3.2))
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: 12, y: 2.2))
                ctx.addLine(to: CGPoint(x: 12, y: 5.5))
                ctx.strokePath()

            default:
                break
            }
            ctx.restoreGState()
            return true
        }
        img.isTemplate = isMono
        return img
    }

    func allDataURIs() -> [String: String] {
        ensureLoaded()
        lock.lock()
        defer { lock.unlock() }
        return cachedDataURIs ?? [:]
    }

    /// Frees base64 PNG data URIs when WKWebView is torn down in background mode (rebuilt lazily on reopen).
    func clearWebDataURIs() {
        lock.lock()
        cachedDataURIs = nil
        lock.unlock()
    }
}
