import Foundation

/// Which photos become candidates.
public struct Criterion: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case same, sameButDifferent, similar, blur, unclear, dark, screenshot, custom
    }
    public var id: String
    public var kind: Kind
    public var name: String
    public var sentence: String
    public var strength = 0             // -2 (only the worst) ... 2 (wider)
    public var maxSeconds = 60.0        // similar only
    public var filter = Filter()

    public init(id: String, kind: Kind, name: String, sentence: String, strength: Int = 0,
                maxSeconds: Double = 60, filter: Filter = Filter()) {
        (self.id, self.kind, self.name, self.sentence) = (id, kind, name, sentence)
        (self.strength, self.maxSeconds, self.filter) = (strength, maxSeconds, filter)
    }

    /// Each built-in criterion with its English and Korean name and description.
    private static let builtIn: [(kind: Kind, name: (String, String), sentence: (String, String))] = [
        (.same, ("Duplicates", "똑같은 사진"), ("The same photo stored more than once", "같은 사진이 두 번 이상 들어 있는 묶음")),
        (.sameButDifferent, ("Duplicates, different info", "똑같지만 정보가 다름"), ("The same photo with a different date, place or album", "같은 사진인데 날짜, 위치 또는 앨범이 서로 다른 묶음")),
        (.similar, ("Similar", "비슷한 사진"), ("Almost the same scene, taken within 60 seconds", "60초 안에 찍은 거의 같은 장면")),
        (.blur, ("Blurry", "흔들림"), ("Shaky or out-of-focus photos", "흔들렸거나 초점이 안 맞는 사진")),
        (.unclear, ("Unclear", "알아보기 어려움"), ("Photos where it is hard to tell what they show", "무엇을 찍었는지 알아보기 어려운 사진")),
        (.dark, ("Dark", "어두움"), ("Photos that are too dark or almost one colour", "너무 어둡거나 거의 한 가지 색인 사진")),
        (.screenshot, ("Screenshots", "스크린샷"), ("Screenshots, oldest first", "스크린샷, 오래된 것부터")),
    ]
    public static let defaults: [Criterion] = builtIn.map {
        .init(id: $0.kind.rawValue, kind: $0.kind, name: tr($0.name.0, $0.name.1), sentence: tr($0.sentence.0, $0.sentence.1))
    }
    /// Built-in names follow the Mac's language, even when saved in the other one.
    public var inThisLanguage: Criterion {
        guard let b = Self.builtIn.first(where: { $0.kind == kind }) else { return self }
        var c = self
        c.name = tr(b.name.0, b.name.1)
        if sentence == b.sentence.0 || sentence == b.sentence.1 { c.sentence = tr(b.sentence.0, b.sentence.1) }
        return c
    }
    public var isGrouped: Bool { kind == .same || kind == .sameButDifferent || kind == .similar }
    public var original: Criterion? { Self.defaults.first { $0.id == id } }
}

public struct Region: Codable, Sendable, Equatable {
    public var south: Double, north: Double, west: Double, east: Double
    public init(south: Double, north: Double, west: Double, east: Double) {
        (self.south, self.north, self.west, self.east) = (south, north, west, east)
    }
    func has(_ la: Double, _ lo: Double) -> Bool {
        la >= south && la <= north && (west <= east ? lo >= west && lo <= east : lo >= west || lo <= east)
    }
}

/// Conditions that must all hold. An empty filter lets everything through.
public struct Filter: Codable, Sendable, Equatable {
    public var older_than_years: Double?
    public var newer_than_years: Double?
    public var from: String?            // yyyy-MM-dd, included
    public var to: String?              // yyyy-MM-dd, included
    public var months: [Int]?
    public var regions: [Region]?
    public var subjects_any: [String]?
    public var subjects_none: [String]?
    public var min_faces: Int?
    public var max_faces: Int?
    public var has_text: Bool?
    public var screenshot: Bool?
    public var blurry: Bool?
    public var dark: Bool?
    public var low_quality: Bool?
    public var edited: Bool?
    public init() {}
    public var isEmpty: Bool { self == Filter() }

    static func day(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    func passes(_ i: Item, now: Date) -> Bool {
        let p = i.photo, m = i.measure, d = Date(timeIntervalSince1970: p.date), year = 365.2425 * 86400
        if let y = older_than_years, now.timeIntervalSince(d) < y * year { return false }
        if let y = newer_than_years, now.timeIntervalSince(d) > y * year { return false }
        if let s = from.flatMap(Self.day), d < s { return false }
        if let s = to.flatMap(Self.day), d >= s.addingTimeInterval(86400) { return false }
        if let months, !months.contains(Calendar(identifier: .gregorian).component(.month, from: d)) { return false }
        if let regions {
            guard let la = p.lat, let lo = p.lon, regions.contains(where: { $0.has(la, lo) }) else { return false }
        }
        let sees = { (s: String) in (m.labels[s] ?? 0) >= 0.4 }
        if let subjects_any, !subjects_any.contains(where: sees) { return false }
        if let subjects_none, subjects_none.contains(where: sees) { return false }
        if let n = min_faces, m.faces < n { return false }
        if let n = max_faces, m.faces > n { return false }
        if let b = has_text, (m.letters >= 20) != b { return false }
        if let b = screenshot, p.screenshot != b { return false }
        if let b = blurry, isBlurry(m, 0) != b { return false }
        if let b = dark, isDark(m, 0) != b { return false }
        if let b = low_quality, (m.score < -0.2) != b { return false }
        if let b = edited, p.edited != b { return false }
        return true
    }
}

func isBlurry(_ m: Measure, _ strength: Int) -> Bool {
    let k = 1 + 0.12 * Double(strength)
    return m.sd >= 6 && m.crete >= 0
        && ((m.crete < 0.42 * k && m.lap95 < 24 * k) || (m.crete < 0.5 * k && m.lap95 < 14 * k))
}
func isDark(_ m: Measure, _ strength: Int) -> Bool {
    let k = 1 + 0.25 * Double(strength)
    return m.mean < 14 * k || m.sd < 7 * k
}
