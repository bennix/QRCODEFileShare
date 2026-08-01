import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

enum QRCodeRenderer {
    /// Handshake QR: keep payload tiny so module count stays ≤ 512 (version 1 = 441).
    static func handshakeImage(for text: String, dimension: CGFloat = 512) -> Image? {
        guard let data = text.data(using: .utf8) else { return nil }
        // ECC M fits our 15-char alphanumeric handshake; keeps version 1.
        guard let cgImage = cgImage(for: data, dimension: dimension, correctionLevel: "M") else {
            return nil
        }
#if canImport(AppKit) && !targetEnvironment(macCatalyst)
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        return Image(nsImage: nsImage)
#elseif canImport(UIKit)
        return Image(uiImage: UIImage(cgImage: cgImage))
#else
        return Image(decorative: cgImage, scale: 1)
#endif
    }

    static func estimatedModuleCount(forText text: String) -> Int {
        // Handshake payloads are forced into version-1 territory.
        _ = text
        return TransferConstants.qrModules
    }

    static func cgImage(
        for data: Data,
        dimension: CGFloat,
        correctionLevel: String
    ) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = correctionLevel
        guard let output = filter.outputImage else { return nil }

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        guard let small = ciContext.createCGImage(output, from: output.extent) else { return nil }

        // Handshake strings are sized for QR v1 (21×21=441 ≤ 512). Core Image may add a
        // quiet zone, so pixel side can be slightly larger than 21 — still reject big codes.
        let nativeSide = max(small.width, 1)
        guard nativeSide <= 32 else { return nil }

        let target = max(Int(dimension.rounded()), nativeSide * 10)
        let scale = max(1, target / nativeSide)
        let width = nativeSide * scale
        let height = nativeSide * scale

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return small
        }
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        context.draw(small, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? small
    }
}
