// Turns a photo of a handwritten sheet upright before it is checked (used by orient/main.swift).
// Uses Apple's on-device text recognition (Vision): reads the photo at 0°, 90°, 180° and 270°
// and keeps the angle at which the most text is recognised with the highest confidence.

import Foundation
import Vision
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum Uprighter {
    private static let ci = CIContext()

    struct Result {
        let image: CGImage
        let degrees: Int            // clockwise rotation applied (0, 90, 180, 270)
        let scores: [Int: Double]   // recognition score per tried angle
    }

    private static let options: [(Int, CGImagePropertyOrientation)] =
        [(0, .up), (90, .right), (180, .down), (270, .left)]

    static func upright(_ image: CGImage) -> Result {
        let small = downscale(image, maxSide: 1400) ?? image
        var scores: [Int: Double] = [:]
        for (deg, o) in options { scores[deg] = score(small, o) }
        let up = scores[0] ?? 0
        let best = scores.max { $0.value < $1.value }
        let bestDeg = best?.key ?? 0
        let bestScore = best?.value ?? 0
        // Rotate only when another angle reads clearly better than the photo as it is.
        guard bestDeg != 0, bestScore > max(4, up * 1.3),
              let o = options.first(where: { $0.0 == bestDeg })?.1 else {
            return Result(image: image, degrees: 0, scores: scores)
        }
        var turned = CIImage(cgImage: image).oriented(o)
        turned = turned.transformed(by: CGAffineTransform(translationX: -turned.extent.origin.x,
                                                          y: -turned.extent.origin.y))
        guard let cg = ci.createCGImage(turned, from: turned.extent) else {
            return Result(image: image, degrees: 0, scores: scores)
        }
        return Result(image: cg, degrees: bestDeg, scores: scores)
    }

    static func score(_ image: CGImage, _ orientation: CGImagePropertyOrientation) -> Double {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        do { try handler.perform([request]) } catch { return 0 }
        var total = 0.0
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let useful = candidate.string.filter { $0.isLetter || $0.isNumber || "+-=()^/*".contains($0) }.count
            total += Double(candidate.confidence) * Double(useful)
        }
        return total
    }

    static func downscale(_ image: CGImage, maxSide: CGFloat) -> CGImage? {
        let s = maxSide / CGFloat(max(image.width, image.height))
        if s >= 1 { return image }
        let scaled = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: s, y: s))
        return ci.createCGImage(scaled, from: scaled.extent)
    }

    static func jpeg(_ image: CGImage, quality: Double = 0.85) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
