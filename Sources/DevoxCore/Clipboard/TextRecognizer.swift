import Foundation
import Vision

/// Lit le texte d'une image sur le Mac, avec le moteur Vision de macOS.
public enum TextRecognizer {
    /// Travail long (0,2 à 2 s) : à appeler hors du thread principal.
    public static func text(in image: Data) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["fr-FR", "en-US"]
        // La correction linguistique « répare » les noms de variables et les chemins : elle abîmerait du code.
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(data: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
