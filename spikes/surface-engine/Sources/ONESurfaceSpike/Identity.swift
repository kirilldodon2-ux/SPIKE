import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct IdentityAsset: Sendable {
    let frames: [CGImage]
    let frameEnds: [TimeInterval]
    var isAnimated: Bool { frames.count > 1 }

    func frameIndex(elapsed: TimeInterval, reduceMotion: Bool) -> Int {
        guard isAnimated, !reduceMotion, let duration = frameEnds.last, duration > 0 else { return 0 }
        let position = max(0, elapsed).truncatingRemainder(dividingBy: duration)
        return frameEnds.firstIndex(where: { position < $0 }) ?? 0
    }
}

private struct IdentityError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum IdentityImages {
    static let maximumBytes = 40 * 1024 * 1024
    /// Frames kept in memory; longer GIFs are thinned evenly and keep their total duration.
    static let maximumFrames = 240
    /// Frames read from a source GIF; beyond this, import is refused rather than stalling.
    static let maximumSourceFrames = 2400

    static func load(_ url: URL) throws -> (Data, IdentityAsset) {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= maximumBytes else {
            throw IdentityError("Choose a PNG, JPEG or GIF up to 40 MB.")
        }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source),
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier].contains(type as String)
        else { throw IdentityError("Couldn't read the image. PNG, JPEG and GIF are supported.") }
        let count = CGImageSourceGetCount(source)
        guard count > 0, count <= maximumSourceFrames else {
            throw IdentityError("This GIF is very long. Choose one with at most \(maximumSourceFrames) frames.")
        }
        // Keep every n-th frame; skipped frames extend the kept one, so speed is unchanged.
        let stride = (count + maximumFrames - 1) / maximumFrames
        var frames: [CGImage] = []
        var ends: [TimeInterval] = []
        var duration: TimeInterval = 0
        for index in 0..<count {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.intValue > 0, height.intValue > 0,
                  width.intValue <= 4096, height.intValue <= 4096 else {
                throw IdentityError("The image is too large: 4096 × 4096 pixels at most.")
            }
            let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1
            duration += delay.isFinite && delay >= 0.02 ? delay : 0.1
            guard index % stride == 0 else {
                ends[ends.count - 1] = duration
                continue
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 128,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
                throw IdentityError("Couldn't load an image frame. Try another file.")
            }
            frames.append(image)
            ends.append(duration)
        }
        return (data, IdentityAsset(frames: frames, frameEnds: ends))
    }

    static func store(source: URL, destination: URL) throws -> IdentityAsset {
        let (data, asset) = try load(source)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        return asset
    }

    static func reset(_ destination: URL) throws {
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
    }
}

@MainActor final class IdentityController: ObservableObject {
    @Published private(set) var asset: IdentityAsset?
    @Published private(set) var isLoading = false
    @Published private(set) var effect: IdentityEffect
    @Published private(set) var effectStrength: Double
    @Published var previewVisible = false
    private(set) var animationStarted = Date()
    private(set) var effectStarted = Date()
    private let storedURL: URL
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        effect = IdentityEffect(rawValue: defaults.string(forKey: "identity.effect") ?? "") ?? .pulse
        let savedStrength = defaults.object(forKey: "identity.effectStrength") as? Double ?? 0.2
        effectStrength = savedStrength.isFinite ? min(1, max(0, savedStrength)) : 0.2
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        storedURL = support.appendingPathComponent("local.one.surface-spike/identity-image")
        guard FileManager.default.fileExists(atPath: storedURL.path) else { return }
        isLoading = true
        let url = storedURL
        Task {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) { try IdentityImages.load(url).1 }.value
                apply(loaded)
            } catch { showError(error) }
            isLoading = false
        }
    }

    func chooseImage() {
        guard !isLoading else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        panel.message = "Your image or GIF for SPIKE's right wing"
        panel.level = SurfaceLayout.dialogLevel
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let source = panel.url else { return }
        isLoading = true
        let destination = storedURL
        Task {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try IdentityImages.store(source: source, destination: destination)
                }.value
                apply(loaded)
            } catch { showError(error) }
            isLoading = false
        }
    }

    func restoreLogo() {
        guard !isLoading else { return }
        do {
            try IdentityImages.reset(storedURL)
            asset = nil
        } catch { showError(error) }
    }

    func selectEffect(_ value: IdentityEffect) {
        guard effect != value else { return }
        effectStarted = Date()
        effect = value
        defaults.set(value.rawValue, forKey: "identity.effect")
    }

    func setEffectStrength(_ value: Double) {
        guard value.isFinite else { return }
        let next = min(1, max(0, value))
        if effect == .orbit {
            // The turn period depends on strength; keep the current angle instead of jumping.
            effectStarted = IdentityEffect.orbitStart(keepingAngleFrom: effectStarted, now: Date(),
                                                      strength: effectStrength, next: next)
        }
        effectStrength = next
        defaults.set(effectStrength, forKey: "identity.effectStrength")
    }

    private func apply(_ loaded: IdentityAsset) {
        animationStarted = Date()
        asset = loaded
    }

    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Couldn't change the SPIKE image"
        alert.informativeText = error.localizedDescription
        alert.window.level = SurfaceLayout.dialogLevel
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

@MainActor func checkIdentityImages() {
    IdentityEffect.checkOrbit()
    do {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func image(_ color: CGColor) -> CGImage {
            let context = CGContext(data: nil, width: 256, height: 128, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 128))
            return context.makeImage()!
        }
        let red = image(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        let blue = image(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        let gifURL = folder.appendingPathComponent("test.gif")
        let gif = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, 2, nil)!
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (frame, delay) in [(red, 0.1), (blue, 0.2)] {
            CGImageDestinationAddImage(gif, frame,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(gif))
        let saved = folder.appendingPathComponent("support/identity-image")
        let asset = try IdentityImages.store(source: gifURL, destination: saved)
        precondition(asset.isAnimated && asset.frames.count == 2)
        precondition(asset.frames.allSatisfy { $0.width == 128 && $0.height == 64 })
        func color(_ image: CGImage) -> [UInt8] {
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return rgba
        }
        let first = color(asset.frames[0]), second = color(asset.frames[1])
        precondition(first[0] > 200 && first[2] < 30 && second[2] > 200 && second[0] < 30)
        precondition(asset.frameIndex(elapsed: 0.05, reduceMotion: false) == 0)
        precondition(asset.frameIndex(elapsed: 0.15, reduceMotion: false) == 1)
        precondition(asset.frameIndex(elapsed: 0.35, reduceMotion: false) == 0)
        precondition(asset.frameIndex(elapsed: 0.15, reduceMotion: true) == 0)
        // A long GIF is thinned to the frame budget at the same speed, not refused.
        let longURL = folder.appendingPathComponent("long.gif")
        let longGIF = CGImageDestinationCreateWithURL(longURL as CFURL, UTType.gif.identifier as CFString, 500, nil)!
        for index in 0..<500 {
            CGImageDestinationAddImage(longGIF, index % 2 == 0 ? red : blue,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05]] as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(longGIF))
        let long = try IdentityImages.load(longURL).1
        precondition(long.frames.count <= IdentityImages.maximumFrames && long.frames.count >= 120)
        precondition(abs((long.frameEnds.last ?? 0) - 25) < 0.01, "Thinning must keep the total duration")
        try FileManager.default.removeItem(at: longURL)
        let original = try Data(contentsOf: saved)
        try FileManager.default.removeItem(at: gifURL)
        let restored = try IdentityImages.load(saved).1
        precondition(restored.frames.count == 2)
        let bad = folder.appendingPathComponent("bad.png")
        try Data("not an image".utf8).write(to: bad)
        do {
            _ = try IdentityImages.store(source: bad, destination: saved)
            fatalError("Invalid identity must not replace saved image")
        } catch {}
        let preserved = try Data(contentsOf: saved)
        precondition(preserved == original)
        for type in [UTType.png, .jpeg] {
            let url = folder.appendingPathComponent("static.\(type.preferredFilenameExtension!)")
            let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, red, nil)
            precondition(CGImageDestinationFinalize(destination))
            let loaded = try IdentityImages.load(url).1
            precondition(!loaded.isAnimated && loaded.frames[0].width == 128)
        }
        try IdentityImages.reset(saved)
        precondition(!FileManager.default.fileExists(atPath: saved.path))
        print("Identity checks passed: PNG/JPEG/GIF thumbnails, long-GIF thinning, timing/loop/Reduce Motion, owned copy, invalid import preserves choice, reset.")
    } catch { fatalError("Identity check: \(error)") }
}
