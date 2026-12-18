#!/usr/bin/env swift
// Renders the 660x320 (@1x and @2x) CatNotch DMG background image matching the open NotchShape + MoveToApplicationsView.
// Usage: swift generate-background.swift <output-dir>
import AppKit
import CoreGraphics
import Foundation

let outDir = CommandLine.arguments.dropFirst().first ?? "."
let width: CGFloat = 660
let height: CGFloat = 320

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

/// Exact open NotchShape geometry from NotchBody.swift, adapted to CoreGraphics bottom-up coordinates.
func notchPath(in rect: CGRect, topEar: CGFloat = 19, bottomRadius: CGFloat = 24, closeTop: Bool = true) -> CGPath {
    let t = topEar
    let b = bottomRadius
    let p = CGMutablePath()
    p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
    p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.maxY - t), control: CGPoint(x: rect.minX + t, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.minX + t, y: rect.minY + b))
    p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.minY), control: CGPoint(x: rect.minX + t, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.minY))
    p.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.minY + b), control: CGPoint(x: rect.maxX - t, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.maxY - t))
    p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.maxX - t, y: rect.maxY))
    if closeTop { p.closeSubpath() }
    return p
}

func render(scale: CGFloat, to path: String) throws {
    let pxW = Int(width * scale)
    let pxH = Int(height * scale)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to create bitmap rep")
    }
    rep.size = NSSize(width: width, height: height)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create graphics context")
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!

    // 1. Subtle dark Finder backdrop outside the open Notch
    ctx.setFillColor(color(0x181920))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // 2. Open NotchShape pinned to the top edge (~25% smaller: 460x222 centered in 660x320)
    let notchRect = CGRect(x: 100, y: 98, width: 460, height: 222)
    let fillPath = notchPath(in: notchRect, topEar: 18, bottomRadius: 22, closeTop: true)

    // Soft drop shadow behind the open Notch
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 16, color: color(0x000000, alpha: 0.75))
    ctx.addPath(fillPath)
    ctx.setFillColor(color(0x000000))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip interior effects to NotchShape
    ctx.saveGState()
    ctx.addPath(fillPath)
    ctx.clip()

    // Subtle dark-slate gradient along the bottom inside the Notch
    let bottomGlowColors = [color(0x1B2030, alpha: 0.75), color(0x000000, alpha: 0.0)] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: bottomGlowColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: width / 2, y: notchRect.minY),
            end: CGPoint(x: width / 2, y: notchRect.minY + notchRect.height * 0.45),
            options: []
        )
    }

    // Subtle mauve ambient glow around the eyes
    let mauveColors = [color(0xCBA6F7, alpha: 0.09), color(0xCBA6F7, alpha: 0.0)] as CFArray
    if let mauveGlow = CGGradient(colorsSpace: cs, colors: mauveColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            mauveGlow,
            startCenter: CGPoint(x: width / 2, y: 274),
            startRadius: 0,
            endCenter: CGPoint(x: width / 2, y: 274),
            endRadius: 115,
            options: [.drawsBeforeStartLocation]
        )
    }
    ctx.restoreGState()

    // Subtle hairline rim around the open NotchShape
    let rimPath = notchPath(in: notchRect, topEar: 18, bottomRadius: 22, closeTop: false)
    ctx.saveGState()
    ctx.addPath(rimPath)
    ctx.setStrokeColor(color(0xFFFFFF, alpha: 0.09))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Glowing mauve cat eyes at top-center (matching GlowingCatEyes in MoveToApplicationsView)
    let eyesY: CGFloat = 274
    let eyeSpacing: CGFloat = 12
    let eyeRx: CGFloat = 3.4
    let eyeRy: CGFloat = 4.5
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 10, color: color(0xCBA6F7, alpha: 0.85))
    ctx.setFillColor(color(0xCBA6F7))
    for sign in [-1.0, 1.0] {
        let eyeRect = CGRect(
            x: width / 2.0 + sign * eyeSpacing - eyeRx,
            y: eyesY - eyeRy,
            width: eyeRx * 2,
            height: eyeRy * 2
        )
        ctx.fillEllipse(in: eyeRect)
    }
    ctx.restoreGState()

    // 4. Minimal dashed directional arrow centered between CatNotch.app (x=195) and Applications (x=465)
    let arrowY: CGFloat = 182
    let arrowStartX: CGFloat = 284
    let arrowEndX: CGFloat = 376
    ctx.saveGState()
    ctx.setStrokeColor(color(0xFFFFFF, alpha: 0.42))
    ctx.setLineWidth(2.6)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [6, 9])
    ctx.move(to: CGPoint(x: arrowStartX, y: arrowY))
    ctx.addLine(to: CGPoint(x: arrowEndX - 16, y: arrowY))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(color(0xFFFFFF, alpha: 0.72))
    ctx.setLineWidth(2.6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: arrowEndX - 14, y: arrowY + 7))
    ctx.addLine(to: CGPoint(x: arrowEndX - 2, y: arrowY))
    ctx.addLine(to: CGPoint(x: arrowEndX - 14, y: arrowY - 7))
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    try pngData.write(to: URL(fileURLWithPath: path))
}

let dirURL = URL(fileURLWithPath: outDir)
try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
try render(scale: 1.0, to: dirURL.appendingPathComponent("background-1x.png").path)
try render(scale: 2.0, to: dirURL.appendingPathComponent("background-2x.png").path)
print("Rendered DMG backgrounds in \(outDir)")
