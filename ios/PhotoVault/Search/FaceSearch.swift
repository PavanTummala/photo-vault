import CoreGraphics
import Foundation
import UIKit
import Vision

/// On-device face detection + embeddings with Vision. No image ever leaves
/// the device; embeddings live only inside the encrypted manifest.
///
/// Pipeline: VNDetectFaceRectanglesRequest finds faces, each face is cropped
/// and VNGenerateImageFeaturePrintRequest produces an embedding. Search is
/// cosine similarity over stored embeddings — the blob stays closed.
enum FaceSearch {
    /// Largest face: embedding + tight face-only crop (for the people bar).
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
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let faces = request.results, !faces.isEmpty else { return [] }

        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        var result: [(embedding: [Float], crop: UIImage)] = []
        for face in faces {
            // Vision boxes are normalized with a bottom-left origin; pad a
            // little so the feature print sees context around the face.
            let box = face.boundingBox.insetBy(dx: -0.05, dy: -0.05)
            let rect = CGRect(
                x: max(0, box.minX * width),
                y: max(0, (1 - box.maxY) * height),
                width: min(width, box.width * width),
                height: min(height, box.height * height)
            )
            guard let crop = cgImage.cropping(to: rect),
                  let embedding = featurePrint(of: crop) else { continue }
            result.append((embedding, UIImage(cgImage: crop)))
        }
        return result
    }

    private static func featurePrint(of cgImage: CGImage) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first else { return nil }
        let data = observation.data
        let count = data.count / MemoryLayout<Float>.size
        var floats = [Float](repeating: 0, count: count)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        let norm = sqrt(floats.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return nil }
        return floats.map { $0 / norm }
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
                        threshold: Float = 0.55) -> Bool {
        bestScore(item: item, query: query) >= threshold
    }

    /// Rank vault items by best face match against the query embeddings.
    static func rank(items: [VaultItem], query: [[Float]], threshold: Float = 0.55)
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
