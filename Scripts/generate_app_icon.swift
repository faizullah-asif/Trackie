#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

private let canvasSize = CGSize(width: 1024, height: 1024)

private struct Palette {
    let backgroundTop: CGColor
    let backgroundBottom: CGColor
    let ring: [CGColor]
    let mark: [CGColor]
    let marker: CGColor
    let shadow: CGColor
}

private enum Appearance: String, CaseIterable {
    case standard = "AppIcon.png"
    case dark = "AppIconDark.png"
    case tinted = "AppIconTinted.png"

    var palette: Palette {
        switch self {
        case .standard:
            Palette(
                backgroundTop: color("#FBF8F0"),
                backgroundBottom: color("#F4F1E8"),
                ring: [
                    color("#36B6E8"),
                    color("#1FCF8A"),
                    color("#7F6BE8"),
                    color("#FF7A45")
                ],
                mark: [
                    color("#268FF0"),
                    color("#22C98A"),
                    color("#735FE4"),
                    color("#FF654F")
                ],
                marker: color("#FF665A"),
                shadow: color("#102B34", alpha: 0.18)
            )

        case .dark:
            Palette(
                backgroundTop: color("#172025"),
                backgroundBottom: color("#0B1013"),
                ring: [
                    color("#47C7FF"),
                    color("#2AE29B"),
                    color("#A58AFF"),
                    color("#FF8A5B")
                ],
                mark: [
                    color("#54B7FF"),
                    color("#31E5A0"),
                    color("#A287FF"),
                    color("#FF806C")
                ],
                marker: color("#FF7668"),
                shadow: color("#000000", alpha: 0.48)
            )

        case .tinted:
            Palette(
                backgroundTop: color("#F4F3F0"),
                backgroundBottom: color("#E8E7E3"),
                ring: [
                    color("#909094"),
                    color("#727277"),
                    color("#5D5D62"),
                    color("#3D3D42")
                ],
                mark: [
                    color("#5E5E63"),
                    color("#404045"),
                    color("#27272B"),
                    color("#17171A")
                ],
                marker: color("#303034"),
                shadow: color("#000000", alpha: 0.16)
            )
        }
    }
}

private func color(_ hex: String, alpha: CGFloat = 1) -> CGColor {
    let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard
        cleaned.count == 6,
        let value = UInt64(cleaned, radix: 16)
    else {
        fatalError("Invalid color: \(hex)")
    }

    return CGColor(
        red: CGFloat((value >> 16) & 0xFF) / 255,
        green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255,
        alpha: alpha
    )
}

private func gradient(_ colors: [CGColor], locations: [CGFloat]? = nil) -> CGGradient {
    guard let result = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: colors as CFArray,
        locations: locations
    ) else {
        fatalError("Unable to create gradient")
    }
    return result
}

private func drawGradientStroke(
    path: CGPath,
    lineWidth: CGFloat,
    colors: [CGColor],
    start: CGPoint,
    end: CGPoint,
    in context: CGContext
) {
    context.saveGState()
    context.addPath(path)
    context.setLineWidth(lineWidth)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(
        gradient(colors),
        start: start,
        end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()
}

private func drawShadowStroke(
    path: CGPath,
    lineWidth: CGFloat,
    shadow: CGColor,
    in context: CGContext
) {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: 20), blur: 28, color: shadow)
    context.setStrokeColor(color("#738087", alpha: 0.20))
    context.setLineWidth(lineWidth)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.addPath(path)
    context.strokePath()
    context.restoreGState()
}

private func drawIcon(_ appearance: Appearance, destination: URL) throws {
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil,
              width: Int(canvasSize.width),
              height: Int(canvasSize.height),
              bitsPerComponent: 8,
              bytesPerRow: Int(canvasSize.width) * 4,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
          )
    else {
        fatalError("Unable to create graphics context")
    }

    context.interpolationQuality = .high
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)

    // Work in the familiar top-left-origin coordinate system used by SwiftUI.
    context.translateBy(x: 0, y: canvasSize.height)
    context.scaleBy(x: 1, y: -1)

    let palette = appearance.palette

    // Walkie's warm, calm canvas—slightly dimensional without looking glossy.
    context.drawLinearGradient(
        gradient([palette.backgroundTop, palette.backgroundBottom]),
        start: CGPoint(x: 180, y: 80),
        end: CGPoint(x: 844, y: 944),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // The complete outer loop represents ongoing tracking and consistency.
    let ringRect = CGRect(x: 178, y: 178, width: 668, height: 668)
    let ringPath = CGPath(ellipseIn: ringRect, transform: nil)
    drawShadowStroke(path: ringPath, lineWidth: 52, shadow: palette.shadow, in: context)
    drawGradientStroke(
        path: ringPath,
        lineWidth: 52,
        colors: palette.ring,
        start: CGPoint(x: 184, y: 190),
        end: CGPoint(x: 846, y: 838),
        in: context
    )

    // A bespoke T whose stem resolves into a checkmark: Trackie + completion.
    let topBar = CGMutablePath()
    topBar.move(to: CGPoint(x: 316, y: 366))
    topBar.addLine(to: CGPoint(x: 646, y: 366))

    let checkedStem = CGMutablePath()
    checkedStem.move(to: CGPoint(x: 500, y: 370))
    checkedStem.addLine(to: CGPoint(x: 500, y: 615))
    checkedStem.addCurve(
        to: CGPoint(x: 606, y: 701),
        control1: CGPoint(x: 500, y: 652),
        control2: CGPoint(x: 548, y: 701)
    )
    checkedStem.addCurve(
        to: CGPoint(x: 765, y: 386),
        control1: CGPoint(x: 645, y: 701),
        control2: CGPoint(x: 704, y: 520)
    )

    for path in [topBar, checkedStem] {
        drawShadowStroke(path: path, lineWidth: 70, shadow: palette.shadow, in: context)
        drawGradientStroke(
            path: path,
            lineWidth: 70,
            colors: palette.mark,
            start: CGPoint(x: 300, y: 350),
            end: CGPoint(x: 776, y: 704),
            in: context
        )
    }

    // The completion node echoes Walkie's friendly punctuation dot.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: 14), blur: 20, color: palette.shadow)
    context.setFillColor(palette.marker)
    context.fillEllipse(in: CGRect(x: 570, y: 665, width: 72, height: 72))
    context.restoreGState()

    guard let image = context.makeImage() else {
        fatalError("Unable to create final icon image")
    }
    let bitmap = NSBitmapImageRep(cgImage: image)
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Unable to encode PNG")
    }
    try data.write(to: destination, options: .atomic)
}

let scriptDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let projectRoot = scriptDirectory.deletingLastPathComponent()
let iconDirectory = projectRoot
    .appendingPathComponent("Trackie")
    .appendingPathComponent("Assets.xcassets")
    .appendingPathComponent("AppIcon.appiconset")

try FileManager.default.createDirectory(
    at: iconDirectory,
    withIntermediateDirectories: true
)

for appearance in Appearance.allCases {
    let destination = iconDirectory.appendingPathComponent(appearance.rawValue)
    try drawIcon(appearance, destination: destination)
    print("Generated \(destination.path)")
}
