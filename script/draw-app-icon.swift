// Draws the app icon. Run from the repository root:
// swift script/draw-app-icon.swift resources/Assets.xcassets/AppIcon.appiconset/icon.png
import AppKit
import SwiftUI

func c(_ hex: UInt32) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
}

/// An R made of three tiled windows. The bright tile is the focused one.
struct Icon: View {
    func tile(_ colors: [Color], _ r: RectangleCornerRadii) -> some View {
        let s = UnevenRoundedRectangle(cornerRadii: r, style: .continuous)
        return s.fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .overlay { s.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .center), lineWidth: 4) }
            .shadow(color: .black.opacity(0.28), radius: 14, y: 10)
    }
    var body: some View {
        let body = RoundedRectangle(cornerRadius: 186, style: .continuous)
        ZStack {
            body.fill(LinearGradient(colors: [c(0x26313d), c(0x0c1117)], startPoint: .top, endPoint: .bottom))
                .overlay { body.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 5) }
                .shadow(color: .black.opacity(0.3), radius: 14, y: 12)
            HStack(spacing: 28) {
                tile([c(0xf4f8fc), c(0xc9d6e2)], .init(topLeading: 48, bottomLeading: 48, bottomTrailing: 20, topTrailing: 20)).frame(width: 170)
                VStack(alignment: .leading, spacing: 28) {
                    tile([c(0xffc468), c(0xff9a2e)], .init(topLeading: 20, bottomLeading: 20, bottomTrailing: 138, topTrailing: 138)).frame(width: 300, height: 276)
                    tile([c(0x8fa3b5), c(0x5f7487)], .init(topLeading: 20, bottomLeading: 20, bottomTrailing: 48, topTrailing: 190)).frame(width: 300, height: 224)
                }
            }
            .frame(height: 528)
        }
        .frame(width: 824, height: 824).frame(width: 1024, height: 1024)
    }
}
MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: Icon())
    renderer.scale = 1
    let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(filePath: CommandLine.arguments[1]))
}
