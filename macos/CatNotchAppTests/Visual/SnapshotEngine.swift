import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing

/// Deterministic SwiftUI/AppKit snapshot renderer and PNG baseline comparator.
///
/// Renders views at `scale = 2.0` in a fixed `sRGB` color space with animations disabled,
/// compares pixel-by-pixel against committed baselines in `macos/CatNotchAppTests/Visual/Baselines/`,
/// and writes `reference.png`, `actual.png`, and `diff.png` artifacts on failure.
@MainActor
enum SnapshotEngine {
    static let scale: CGFloat = 2.0
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let channelTolerance: UInt8 = 2

    /// Directory containing committed baseline PNGs, resolved relative to `#filePath`.
    static var baselinesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Baselines", isDirectory: true)
    }

    /// Directory where failure artifacts (`reference.png`, `actual.png`, `diff.png`) are written.
    static var artifactsDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["CATNOTCH_SNAPSHOT_ARTIFACTS_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("catnotch-snapshot-artifacts", isDirectory: true)
    }

    static var shouldUpdateBaselines: Bool {
        ProcessInfo.processInfo.environment["UPDATE_SNAPSHOTS"] == "1"
    }

    // MARK: - Public API

    /// Renders a SwiftUI `View` at `size` (`scale = 2.0`, `sRGB`, animations disabled) and verifies against baseline `name`.
    static func assertSnapshot<V: View>(
        _ view: V,
        named name: String,
        size: CGSize,
        colorScheme: ColorScheme = .dark,
        maxDiffPercentage: Double = 1.5,
        fileID: String = #fileID,
        filePath: String = #filePath,
        line: Int = #line,
        column: Int = #column
    ) {
        let sourceLocation = SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
        guard let actual = render(view, size: size, colorScheme: colorScheme) else {
            Issue.record("Failed to render SwiftUI snapshot '\(name)' at size \(size).", sourceLocation: sourceLocation)
            return
        }
        compare(actual: actual, named: name, maxDiffPercentage: maxDiffPercentage, sourceLocation: sourceLocation)
    }

    /// Renders an `NSView` at its bounds (`scale = 2.0`, `sRGB`) and verifies against baseline `name`.
    static func assertSnapshot(
        nsView: NSView,
        named name: String,
        size: CGSize,
        maxDiffPercentage: Double = 1.5,
        fileID: String = #fileID,
        filePath: String = #filePath,
        line: Int = #line,
        column: Int = #column
    ) {
        let sourceLocation = SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
        guard let actual = renderNSView(nsView, size: size) else {
            Issue.record("Failed to render NSView snapshot '\(name)' at size \(size).", sourceLocation: sourceLocation)
            return
        }
        compare(actual: actual, named: name, maxDiffPercentage: maxDiffPercentage, sourceLocation: sourceLocation)
    }

    // MARK: - Rendering

    static func render<V: View>(_ view: V, size: CGSize, colorScheme: ColorScheme = .dark) -> CGImage? {
        var transaction = Transaction()
        transaction.disablesAnimations = true

        let wrapped = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, Locale(identifier: "en_US_POSIX"))
            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
            .transaction { $0.disablesAnimations = true }

        let renderer = ImageRenderer(content: wrapped)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)
        renderer.colorMode = .nonLinear

        guard let rawImage = renderer.cgImage else { return nil }
        return normalizeToSRGB(rawImage, targetPixelWidth: Int((size.width * scale).rounded()), targetPixelHeight: Int((size.height * scale).rounded()))
    }

    static func renderNSView(_ view: NSView, size: CGSize) -> CGImage? {
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()

        let pixelWidth = max(1, Int((size.width * scale).rounded()))
        let pixelHeight = max(1, Int((size.height * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pixelWidth * 4,
            bitsPerPixel: 32
        ) else {
            return nil
        }
        rep.size = size
        view.cacheDisplay(in: CGRect(origin: .zero, size: size), to: rep)
        guard let cgImage = rep.cgImage else { return nil }
        return normalizeToSRGB(cgImage, targetPixelWidth: pixelWidth, targetPixelHeight: pixelHeight)
    }

    private static func normalizeToSRGB(_ image: CGImage, targetPixelWidth: Int, targetPixelHeight: Int) -> CGImage? {
        let width = max(1, targetPixelWidth)
        let height = max(1, targetPixelHeight)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    // MARK: - Comparison & Artifacts

    private static func compare(actual: CGImage, named name: String, maxDiffPercentage: Double = 1.5, sourceLocation: SourceLocation) {
        let baselineURL = baselinesDirectory.appendingPathComponent("\(name).png")

        if shouldUpdateBaselines {
            do {
                try FileManager.default.createDirectory(at: baselinesDirectory, withIntermediateDirectories: true)
                try writePNG(actual, to: baselineURL)
            } catch {
                Issue.record("Failed to write baseline PNG for '\(name)' at \(baselineURL.path): \(error)", sourceLocation: sourceLocation)
            }
            return
        }

        guard FileManager.default.fileExists(atPath: baselineURL.path),
              let reference = loadPNG(at: baselineURL) else {
            let artifactDir = artifactsDirectory.appendingPathComponent(name, isDirectory: true)
            let actualURL = artifactDir.appendingPathComponent("actual.png")
            do {
                try FileManager.default.createDirectory(at: artifactDir, withIntermediateDirectories: true)
                try writePNG(actual, to: actualURL)
            } catch {
                Issue.record("Missing baseline for '\(name)' at \(baselineURL.path), and failed to write actual.png: \(error)", sourceLocation: sourceLocation)
                return
            }
            Issue.record(
                "Missing baseline for '\(name)' at \(baselineURL.path). Actual image written to \(actualURL.path). Re-run with UPDATE_SNAPSHOTS=1 to record baselines.",
                sourceLocation: sourceLocation
            )
            return
        }

        let result = diffImages(reference: reference, actual: actual)
        if reference.width == actual.width, reference.height == actual.height, result.diffPercentage <= maxDiffPercentage {
            return
        }

        let artifactDir = artifactsDirectory.appendingPathComponent(name, isDirectory: true)
        let referenceURL = artifactDir.appendingPathComponent("reference.png")
        let actualURL = artifactDir.appendingPathComponent("actual.png")
        let diffURL = artifactDir.appendingPathComponent("diff.png")

        do {
            try FileManager.default.createDirectory(at: artifactDir, withIntermediateDirectories: true)
            try writePNG(reference, to: referenceURL)
            try writePNG(actual, to: actualURL)
            if let diffImage = result.diffImage {
                try writePNG(diffImage, to: diffURL)
            }
        } catch {
            Issue.record(
                "Snapshot '\(name)' differed by \(String(format: "%.4f%%", result.diffPercentage)), and writing artifacts failed: \(error)",
                sourceLocation: sourceLocation
            )
            return
        }

        Issue.record(
            """
            Snapshot mismatch for '\(name)': \(String(format: "%.4f%%", result.diffPercentage)) pixels differ (\(result.diffPixelCount)/\(result.totalPixels)).
              reference: \(referenceURL.path)
              actual:    \(actualURL.path)
              diff:      \(diffURL.path)
            """,
            sourceLocation: sourceLocation
        )
    }

    private struct DiffResult {
        let diffPixelCount: Int
        let totalPixels: Int
        let diffPercentage: Double
        let diffImage: CGImage?
    }

    private static func diffImages(reference: CGImage, actual: CGImage) -> DiffResult {
        let refW = reference.width
        let refH = reference.height
        let actW = actual.width
        let actH = actual.height

        let outW = max(refW, actW)
        let outH = max(refH, actH)
        let totalPixels = max(1, outW * outH)

        let refBytes = rgbaBytes(from: reference)
        let actBytes = rgbaBytes(from: actual)
        var diffBytes = [UInt8](repeating: 0, count: outW * outH * 4)

        var diffCount = 0
        for y in 0..<outH {
            for x in 0..<outW {
                let outIdx = (y * outW + x) * 4
                let inRef = x < refW && y < refH
                let inAct = x < actW && y < actH

                guard inRef, inAct else {
                    diffCount += 1
                    diffBytes[outIdx] = 255
                    diffBytes[outIdx + 1] = 0
                    diffBytes[outIdx + 2] = 255
                    diffBytes[outIdx + 3] = 255
                    continue
                }

                let refIdx = (y * refW + x) * 4
                let actIdx = (y * actW + x) * 4
                let dr = abs(Int(refBytes[refIdx]) - Int(actBytes[actIdx]))
                let dg = abs(Int(refBytes[refIdx + 1]) - Int(actBytes[actIdx + 1]))
                let db = abs(Int(refBytes[refIdx + 2]) - Int(actBytes[actIdx + 2]))
                let da = abs(Int(refBytes[refIdx + 3]) - Int(actBytes[actIdx + 3]))

                if dr > Int(channelTolerance) || dg > Int(channelTolerance) || db > Int(channelTolerance) || da > Int(channelTolerance) {
                    diffCount += 1
                    diffBytes[outIdx] = 255
                    diffBytes[outIdx + 1] = 0
                    diffBytes[outIdx + 2] = 255
                    diffBytes[outIdx + 3] = 255
                } else {
                    // Dimmed reference pixel for spatial context.
                    diffBytes[outIdx] = refBytes[refIdx] / 4
                    diffBytes[outIdx + 1] = refBytes[refIdx + 1] / 4
                    diffBytes[outIdx + 2] = refBytes[refIdx + 2] / 4
                    diffBytes[outIdx + 3] = max(40, refBytes[refIdx + 3] / 4)
                }
            }
        }

        let diffImage = makeCGImage(from: diffBytes, width: outW, height: outH)
        let pct = Double(diffCount) / Double(totalPixels) * 100.0
        return DiffResult(diffPixelCount: diffCount, totalPixels: totalPixels, diffPercentage: pct, diffImage: diffImage)
    }

    private static func rgbaBytes(from image: CGImage) -> [UInt8] {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        bytes.withUnsafeMutableBytes { ptr in
            if let ctx = CGContext(
                data: ptr.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) {
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return bytes
    }

    private static func makeCGImage(from bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        var mutableBytes = bytes
        return mutableBytes.withUnsafeMutableBytes { ptr -> CGImage? in
            guard let ctx = CGContext(
                data: ptr.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return nil
            }
            return ctx.makeImage()
        }
    }

    private static func loadPNG(at url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data),
              let cg = rep.cgImage else {
            return nil
        }
        return normalizeToSRGB(cg, targetPixelWidth: cg.width, targetPixelHeight: cg.height)
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "SnapshotEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
        }
        try pngData.write(to: url, options: .atomic)
    }
}
