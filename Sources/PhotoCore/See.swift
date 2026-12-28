import CoreGraphics
import Vision

/// Everything the app learns from one picture, on this Mac only.
public func measure(_ im: CGImage) throws -> Measure {
    var m = measurePixels(im)
    let score = VNCalculateImageAestheticsScoresRequest(), faces = VNDetectFaceRectanglesRequest()
    let labels = VNClassifyImageRequest(), text = VNRecognizeTextRequest()
    text.recognitionLevel = .accurate
    text.usesLanguageCorrection = false
    text.recognitionLanguages = ["ko-KR", "en-US"]
    try VNImageRequestHandler(cgImage: im).perform([score, faces, labels, text])
    m.score = Double(score.results?.first?.overallScore ?? 0)
    m.utility = score.results?.first?.isUtility ?? false
    m.faces = faces.results?.count ?? 0
    m.letters = (text.results ?? []).reduce(0) { $0 + ($1.topCandidates(1).first?.string.count ?? 0) }
    m.labels = Dictionary(uniqueKeysWithValues: (labels.results ?? []).filter { $0.confidence > 0.3 }.prefix(20).map { ($0.identifier, $0.confidence) })
    return m
}

public func knownSubjects() -> [String] { (try? VNClassifyImageRequest().supportedIdentifiers()) ?? [] }
