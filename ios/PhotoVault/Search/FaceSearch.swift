import CoreGraphics
import CoreML
import Foundation
import UIKit
import Vision

/// On-device face identity with SFace (MobileFaceNet, OpenCV Zoo,
/// Apache-2.0; ~9.8 MB int8 CoreML, fetched + converted at build time —
/// see ios/fetch-model.sh). Apple Vision has no public face-identity
/// API and its feature prints key on hair/light/background, so Vision
/// does detection + landmarks only; SFace produces the 128-d identity
/// embedding. No image ever leaves the device; embeddings live only
/// inside the encrypted manifest. An uploaded/camera face used for
/// search is ephemeral: embedding in memory only, discarded on clear,
/// new search, or lock — stored only via explicit Add person / Save.
///
/// Pipeline: VNDetectFaceLandmarksRequest -> 5-point similarity warp
/// to the canonical 112x112 template -> SFace -> L2-normalized 128-d.
/// Search is cosine similarity over stored embeddings; the blob stays
/// closed. (Embeddings from the old Vision feature-print build have a
/// different dimension and simply never match; re-import to re-index.)
enum FaceSearch {
    /// OpenCV's recommended cosine threshold for SFace.
    static let matchThreshold: Float = 0.363

    /// Largest face: embedding + tight face-only crop (for people chips).
    static func largestFace(in image: UIImage) -> (embedding: [Float], crop: UIImage)? {
        faceCrops(in: image).max { $0.crop.size.width * $0.crop.size.height
                                   < $1.crop.size.width * $1.crop.size.height }
    }

    static func embeddings(in image: UIImage) -> [[Float]] {
        faceCrops(in: image).map { $0.embedding }
    }

    private static func faceCrops(in image: UIImage)
        -> [(embedding: [Float], crop: UIImage)] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let faces = request.results, !faces.isEmpty else { return [] }
        let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
        var result: [(embedding: [Float], crop: UIImage)] = []
        for face in faces {
            guard let points = fivePoints(face, width: width, height: height),
                  let aligned = align(cgImage, points: points),
                  let embedding = SFaceEmbedder.shared.embedding(of: aligned)
            else { continue }
            // Face-only crop for chips: tight box, no padding.
            let box = face.boundingBox
            let rect = CGRect(x: max(0, box.minX * width),
                              y: max(0, (1 - box.maxY) * height),
                              width: min(width, box.width * width),
                              height: min(height, box.height * height))
            let crop = cgImage.cropping(to: rect).map(UIImage.init(cgImage:))
                ?? UIImage(cgImage: aligned)
            result.append((embedding, crop))
        }
        return result
    }

    /// Eyes, nose, mouth corners in image pixels (top-left origin).
    /// Vision landmarks are normalized to the face box, bottom-left.
    private static func fivePoints(_ face: VNFaceObservation,
                                   width: CGFloat, height: CGFloat) -> [CGPoint]? {
        guard let lm = face.landmarks,
              let leftEye = lm.leftEye, let rightEye = lm.rightEye,
              let nose = lm.nose, let lips = lm.outerLips else { return nil }
        func center(_ region: VNFaceLandmarkRegion2D) -> CGPoint {
            let pts = region.normalizedPoints
            let avg = pts.reduce(CGPoint.zero) {
                CGPoint(x: $0.x + $1.x / CGFloat(pts.count),
                        y: $0.y + $1.y / CGFloat(pts.count))
            }
            return imagePoint(avg, face: face, width: width, height: height)
        }
        let lipPts = lips.normalizedPoints.map {
            imagePoint($0, face: face, width: width, height: height)
        }
        guard let mouthLeft = lipPts.min(by: { $0.x < $1.x }),
              let mouthRight = lipPts.max(by: { $0.x < $1.x }) else { return nil }
        return [center(leftEye), center(rightEye), center(nose),
                mouthLeft, mouthRight]
    }

    private static func imagePoint(_ p: CGPoint, face: VNFaceObservation,
                                   width: CGFloat, height: CGFloat) -> CGPoint {
        let box = face.boundingBox
        return CGPoint(x: (box.minX + p.x * box.width) * width,
                       y: (1 - (box.minY + p.y * box.height)) * height)
    }

    /// Canonical 112x112 five-point template (ArcFace/SFace alignment).
    private static let template: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), CGPoint(x: 73.5318, y: 51.5014),
        CGPoint(x: 56.0252, y: 71.7366), CGPoint(x: 41.5493, y: 92.3655),
        CGPoint(x: 70.7299, y: 92.2041),
    ]

    /// Least-squares similarity transform (scale+rotation+translation,
    /// no reflection) from source points onto the template, then warp.
    private static func align(_ cgImage: CGImage, points: [CGPoint]) -> CGImage? {
        let n = CGFloat(points.count)
        let srcC = points.reduce(CGPoint.zero) {
            CGPoint(x: $0.x + $1.x / n, y: $0.y + $1.y / n) }
        let dstC = template.reduce(CGPoint.zero) {
            CGPoint(x: $0.x + $1.x / n, y: $0.y + $1.y / n) }
        var numR: CGFloat = 0, numI: CGFloat = 0, den: CGFloat = 0
        for (s, d) in zip(points, template) {
            let sx = s.x - srcC.x, sy = s.y - srcC.y
            let dx = d.x - dstC.x, dy = d.y - dstC.y
            numR += dx * sx + dy * sy
            numI += dy * sx - dx * sy
            den += sx * sx + sy * sy
        }
        guard den > 0 else { return nil }
        let a = numR / den, b = numI / den  // dst = (a+bi) * src + t
        let tx = dstC.x - (a * srcC.x - b * srcC.y)
        let ty = dstC.y - (b * srcC.x + a * srcC.y)
        // CGContext is bottom-left; flip y around the 112 canvas.
        let transform = CGAffineTransform(a: a, b: -b, c: b, d: a,
                                          tx: tx, ty: 112 - ty)
        guard let ctx = CGContext(data: nil, width: 112, height: 112,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.concatenate(transform)
        // Draw image in top-left terms: flip within its own height.
        ctx.translateBy(x: 0, y: CGFloat(cgImage.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width,
                                     height: cgImage.height))
        return ctx.makeImage()
    }
    /// Best cosine score of any face in the item vs the query faces.
    static func bestScore(item: VaultItem, query: [[Float]]) -> Float {
        var best: Float = 0
        for embedding in item.faceEmbeddings {
            for q in query where embedding.count == q.count {
                let dot = zip(embedding, q).reduce(Float(0)) { $0 + $1.0 * $1.1 }
                best = max(best, dot)
            }
        }
        return best
    }

    static func matches(item: VaultItem, query: [[Float]],
                        threshold: Float = matchThreshold) -> Bool {
        bestScore(item: item, query: query) >= threshold
    }

    /// Rank vault items by best face match against the query embeddings.
    static func rank(items: [VaultItem], query: [[Float]], threshold: Float = matchThreshold)
        -> [(item: VaultItem, score: Float)] {
        guard !query.isEmpty else { return [] }
        return items.compactMap { item in
            var best: Float = 0
            for embedding in item.faceEmbeddings {
                for q in query where embedding.count == q.count {
                    let dot = zip(embedding, q).reduce(Float(0)) { $0 + $1.0 * $1.1 }
                    best = max(best, dot)
                }
            }
            return best >= threshold ? (item, best) : nil
        }.sorted { $0.score > $1.score }
    }
}


/// SFace CoreML wrapper. Model is fetched + converted at build time
/// (ios/fetch-model.sh, SHA-256 pinned) and compiled by Xcode into
/// SFace.mlmodelc in the bundle. Loaded once, on-device only.
final class SFaceEmbedder {
    static let shared = SFaceEmbedder()
    private let model: MLModel?
    private init() {
        if let url = Bundle.main.url(forResource: "SFace", withExtension: "mlmodelc") {
            let config = MLModelConfiguration()
            config.computeUnits = .all
            model = try? MLModel(contentsOf: url, configuration: config)
        } else { model = nil }
    }

    /// 128-d L2-normalized embedding of an aligned 112x112 face.
    func embedding(of aligned: CGImage) -> [Float]? {
        guard let model,
              let inputName = model.modelDescription.inputDescriptionsByName.keys.first,
              let outputName = model.modelDescription.outputDescriptionsByName.keys.first,
              let buffer = pixelBuffer(from: aligned) else { return nil }
        let provider = try? MLDictionaryFeatureProvider(dictionary: [
            inputName: MLFeatureValue(pixelBuffer: buffer)])
        guard let provider,
              let out = try? model.prediction(from: provider),
              let array = out.featureValue(for: outputName)?.multiArrayValue
        else { return nil }
        var floats = [Float](repeating: 0, count: array.count)
        for i in 0..<array.count { floats[i] = array[i].floatValue }
        let norm = sqrt(floats.reduce(0) { $0 + $1 * $1 })
        guard norm > 0, floats.count == 128 else { return nil }
        return floats.map { $0 / norm }
    }

    private func pixelBuffer(from cgImage: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
        guard CVPixelBufferCreate(kCFAllocatorDefault, 112, 112,
                                  kCVPixelFormatType_32BGRA,
                                  attrs as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: 112, height: 112,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: 112, height: 112))
        return buffer
    }
}

// MARK: - Semantic search (Apple Vision labels + OCR, no bundled model)
//
// "golden temple" / "coffee" style queries without MobileCLIP: at import,
// VNClassifyImageRequest (Apple's on-device scene/object classifier) and
// VNRecognizeTextRequest (OCR) run once; top labels + OCR text live in the
// encrypted manifest index. Search expands query words through a synonym
// map and ranks by label confidence. Zero added app size — Vision's models
// ship with iOS/macOS. MobileCLIP remains the future upgrade (~50 MB,
// against the <15 MB size budget; see docs/DESIGN.md).
enum SemanticIndexer {
    struct Result {
        var labels: [SemanticLabel] = []
        var ocrText: String?
    }

    static func index(_ image: UIImage) -> Result {
        guard let cgImage = image.cgImage else { return Result() }
        let classify = VNClassifyImageRequest()
        let ocr = VNRecognizeTextRequest()
        ocr.recognitionLevel = .fast
        ocr.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        _ = try? handler.perform([classify, ocr])
        var result = Result()
        result.labels = (classify.results ?? [])
            .filter { $0.confidence >= 0.08 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(12)
            .map { SemanticLabel(label: $0.identifier, confidence: $0.confidence) }
        let lines = (ocr.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        if !lines.isEmpty {
            result.ocrText = String(lines.joined(separator: " ").prefix(2000))
        }
        return result
    }

    /// Merge per-frame results for videos: best confidence per label.
    static func merge(_ results: [Result]) -> Result {
        var best: [String: Float] = [:]
        var ocr: [String] = []
        for r in results {
            for l in r.labels { best[l.label] = max(best[l.label] ?? 0, l.confidence) }
            if let t = r.ocrText { ocr.append(t) }
        }
        return Result(
            labels: best.map { SemanticLabel(label: $0.key, confidence: $0.value) }
                .sorted { $0.confidence > $1.confidence }.prefix(12).map { $0 },
            ocrText: ocr.isEmpty ? nil : String(ocr.joined(separator: " ").prefix(2000)))
    }
}

enum SemanticSearch {
    /// Query word -> Vision-label words that should also match.
    static let synonyms: [String: [String]] = [
        "temple": ["temple", "building", "structure", "architecture", "worship", "shrine", "landmark"],
        "golden": ["golden", "yellow", "orange", "sunset", "sphere", "dome"],
        "beach": ["beach", "sea", "ocean", "sand", "coast", "water", "shore"],
        "sea": ["sea", "ocean", "water", "beach"],
        "coffee": ["coffee", "cafe", "cup", "drink", "beverage", "restaurant", "food"],
        "cafe": ["cafe", "coffee", "restaurant", "cup", "drink"],
        "birthday": ["birthday", "cake", "party", "celebration", "candle", "dessert"],
        "cake": ["cake", "dessert", "birthday", "food"],
        "sunset": ["sunset", "sky", "sun", "orange", "evening", "dusk"],
        "sunrise": ["sunrise", "sky", "sun", "morning"],
        "dog": ["dog", "animal", "pet", "mammal"],
        "cat": ["cat", "animal", "pet", "mammal"],
        "food": ["food", "meal", "dish", "restaurant", "cuisine"],
        "car": ["car", "vehicle", "automobile", "road"],
        "bike": ["bicycle", "motorcycle", "vehicle", "bike"],
        "mountain": ["mountain", "hill", "peak", "landscape", "nature"],
        "nature": ["nature", "tree", "plant", "forest", "landscape", "outdoor"],
        "tree": ["tree", "plant", "forest", "nature"],
        "flower": ["flower", "plant", "garden", "nature"],
        "city": ["city", "building", "street", "urban", "architecture"],
        "selfie": ["person", "face", "portrait", "people"],
        "portrait": ["portrait", "person", "face", "people"],
        "baby": ["baby", "child", "person", "infant"],
        "wedding": ["wedding", "celebration", "party", "people", "dress"],
        "receipt": ["receipt", "document", "text", "paper"],
        "document": ["document", "text", "paper", "page"],
    ]

    /// Score one item against semantic query terms. 0 = no match.
    /// Label matches weigh by Vision confidence; OCR/name/place text
    /// matches add a flat boost. Index only — nothing is decoded.
    static func score(item: VaultItem, terms: [String]) -> Float {
        guard !terms.isEmpty else { return 0 }
        var total: Float = 0
        let labels = item.semanticLabels ?? []
        for term in terms {
            let expanded = Set(synonyms[term] ?? [term])
            var best: Float = 0
            for entry in labels {
                let parts = Set(entry.label.lowercased()
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { !$0.isEmpty })
                if !parts.isDisjoint(with: expanded) {
                    best = max(best, entry.confidence)
                }
            }
            total += best
            let haystack = "\(item.name) \(item.placeName ?? "") \(item.ocrText ?? "")".lowercased()
            if haystack.contains(term) { total += 0.6 }
        }
        return total
    }
}
