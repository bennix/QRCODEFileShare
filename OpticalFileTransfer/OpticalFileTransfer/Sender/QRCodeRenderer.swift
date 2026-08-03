import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

enum QRCodeRenderer {
    /// Handshake QR: OFT4 may grow to version 6 when an SSID uses all 32 bytes.
    static func handshakeImage(for text: String, dimension: CGFloat = 512) -> Image? {
        guard let data = text.data(using: .utf8) else { return nil }
        // ECC M keeps useful damage resistance while allowing the OFT4 SSID field.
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
        let bytes = text.lengthOfBytes(using: .utf8)
        // Conservative byte-mode capacities at ECC M.
        let side: Int
        switch bytes {
        case ...14: side = TransferConstants.qrVersion1Side
        case ...26: side = TransferConstants.qrVersion2Side
        case ...42: side = TransferConstants.qrVersion3Side
        case ...62: side = TransferConstants.qrVersion4Side
        case ...84: side = TransferConstants.qrVersion5Side
        default: side = TransferConstants.qrVersion6Side
        }
        return side * side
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

        // OFT4 is capped at QR v6 (41×41) for reliable phone-camera scanning.
        let nativeSide = max(small.width, 1)
        guard nativeSide <= TransferConstants.qrVersion6Side else { return nil }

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
