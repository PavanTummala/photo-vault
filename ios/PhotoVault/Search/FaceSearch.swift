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
    static func embeddings(in image: UIImage) -> [[Float]] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let faces = request.results, !faces.isEmpty else { return [] }

        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        var result: [[Float]] = []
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
            result.append(embedding)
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
