// Draws the floweR app icon from resources/mark.svg. Run from the repository root:
// swift script/draw-app-icon.swift resources/Assets.xcassets/AppIcon.appiconset/icon.png
import AppKit
import Foundation
import SwiftUI

func c(_ hex: UInt32) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
}

func renderMarkImage() -> NSImage {
    let svgPath = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "resources/mark.svg")
    let tempPng = FileManager.default.temporaryDirectory.appending(path: "flower-mark-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: tempPng) }
    let rsvg = ["/opt/homebrew/bin/rsvg-convert", "/usr/local/bin/rsvg-convert"].first { FileManager.default.isExecutableFile(atPath: $0) }
    if let rsvg {
        let proc = Process()
        proc.executableURL = URL(filePath: rsvg)
        proc.arguments = ["-w", "720", "-h", "720", svgPath.path, "-o", tempPng.path]
        try? proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus == 0, let img = NSImage(contentsOf: tempPng) {
            return img
        }
    }
    return NSImage(contentsOf: svgPath)!
}

struct Icon: View {
    let mark: NSImage

    var body: some View {
        let body = RoundedRectangle(cornerRadius: 186, style: .continuous)
        ZStack {
            body.fill(LinearGradient(colors: [c(0xF9F8F5), c(0xE8E5DE)], startPoint: .top, endPoint: .bottom))
                .overlay {
                    body.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.9), .black.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 5,
                    )
                }
                .shadow(color: .black.opacity(0.24), radius: 14, y: 12)
            Image(nsImage: mark)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 630, height: 630)
                .shadow(color: c(0x132A41).opacity(0.14), radius: 12, y: 8)
        }
        .frame(width: 824, height: 824)
        .frame(width: 1024, height: 1024)
    }
}

MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: Icon(mark: renderMarkImage()))
    renderer.scale = 1
    let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(filePath: CommandLine.arguments[1]))
}
