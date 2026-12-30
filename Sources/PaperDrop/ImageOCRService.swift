import Foundation
import AppKit
import Vision
import UniformTypeIdentifiers

/// Handles lossless local image saving into `<folder>/assets/`, offline macOS Vision OCR (zh-Hans + en-US),
/// and compact JPEG base64 encoding for multimodal cloud APIs.
enum ImageOCRService {
    struct ProcessedImage {
        let relativePath: String
        let savedURL: URL
        let ocrText: String
        let multimodalBase64JPEG: String?
    }

    /// Extract image bytes + extension from an AppKit pasteboard (drag-and-drop or clipboard).
    static func extractImage(from pasteboard: NSPasteboard) -> (data: Data, ext: String)? {
        // 1. File URL pointing to an image (Finder / Preview / Desktop screenshot drag)
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                   type.conforms(to: .image),
                   let data = try? Data(contentsOf: url), !data.isEmpty {
                    let ext = normalizedExtension(url.pathExtension)
                    return (data, ext)
                }
                let extLower = url.pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "gif", "bmp"].contains(extLower),
                   let data = try? Data(contentsOf: url), !data.isEmpty {
                    return (data, normalizedExtension(extLower))
                }
            }
        }

        // 2. Direct PNG bytes
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return (png, "png")
        }

        // 3. Direct TIFF bytes (common from browsers / macOS screenshots) -> convert losslessly to PNG
        if let tiff = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return (png, "png")
        }

        return nil
    }

    /// Save full-resolution original image into `<directory>/assets/<uuid>.<ext>` without compression loss.
    static func saveOriginalImage(data: Data, ext: String, into directoryURL: URL) throws -> (relativePath: String, fileURL: URL) {
        let assetsDir = directoryURL.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let cleanExt = normalizedExtension(ext)
        let filename = "\(UUID().uuidString.lowercased()).\(cleanExt)"
        let fileURL = assetsDir.appendingPathComponent(filename)
        try data.write(to: fileURL, options: .atomic)
        return ("assets/\(filename)", fileURL)
    }

    /// Run native macOS Vision OCR (zh-Hans, zh-Hant, en-US) completely offline.
    static func recognizeText(from imageData: Data) async -> String {
        await Task.detached(priority: .userInitiated) {
            guard let nsImage = NSImage(data: imageData),
                  let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return ""
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return ""
            }
        }.value
    }

    /// Prepare a compact resized JPEG base64 string (max 1280px edge) ONLY for multimodal cloud APIs.
    static func makeMultimodalBase64JPEG(from imageData: Data, maxDimension: CGFloat = 1280) -> String? {
        guard let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        guard srcW > 0, srcH > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(srcW, srcH))
        let targetW = max(1, Int((srcW * scale).rounded()))
        let targetH = max(1, Int((srcH * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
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
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: cgImage, size: NSSize(width: targetW, height: targetH))
            .draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH))
        NSGraphicsContext.restoreGraphicsState()

        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.80]) else {
            return nil
        }
        return jpeg.base64EncodedString()
    }

    private static func normalizedExtension(_ raw: String) -> String {
        let lower = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch lower {
        case "jpg", "jpeg": return "jpg"
        case "webp": return "webp"
        case "heic": return "heic"
        case "gif": return "gif"
        default: return "png"
        }
    }
}
