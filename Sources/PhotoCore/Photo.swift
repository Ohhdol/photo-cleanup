import Foundation

/// What the photo library says about a photo. Read again on every launch.
public struct Photo: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var date: Double            // seconds since 1970
    public var width: Int
    public var height: Int
    public var name: String
    public var favourite: Bool
    public var edited: Bool
    public var screenshot: Bool
    public var lat: Double?
    public var lon: Double?
    public var albums: [String]
    public var modified: Double

    public init(id: String, date: Double = 0, width: Int = 4000, height: Int = 3000, name: String = "",
                favourite: Bool = false, edited: Bool = false, screenshot: Bool = false,
                lat: Double? = nil, lon: Double? = nil, albums: [String] = [], modified: Double = 0) {
        (self.id, self.date, self.width, self.height, self.name) = (id, date, width, height, name)
        (self.favourite, self.edited, self.screenshot) = (favourite, edited, screenshot)
        (self.lat, self.lon, self.albums, self.modified) = (lat, lon, albums, modified)
    }
    public var pixels: Double { Double(width * height) }
}

/// What was measured from the picture itself. Kept in the cache.
public struct Measure: Codable, Sendable, Equatable {
    public var mean = 128.0            // brightness 0...255
    public var sd = 50.0               // contrast
    public var lap95 = 100.0           // detail in the sharpest parts
    public var crete = 0.9             // sharpness 0...1, -1 = cannot tell
    public var score = 0.5             // Apple Vision, -1...1
    public var utility = false         // Apple Vision: documents, receipts and so on
    public var faces = 0
    public var letters = 0
    public var labels: [String: Float] = [:]
    public var signature: [UInt8] = [] // 32 x 32 grey
    public init() {}

    /// Small previews make some photos look worse than they are, so these deserve a look at a larger picture.
    public var doubtful: Bool { letters < 20 && !isDark(self, 0) && (isBlurry(self, 1) || score < -0.15) }
}

public struct Item: Sendable, Identifiable {
    public var photo: Photo
    public var measure: Measure
    public var id: String { photo.id }
    public init(_ p: Photo, _ m: Measure) { photo = p; measure = m }
    public var textHeavy: Bool { photo.screenshot || measure.letters >= 20 }
}
