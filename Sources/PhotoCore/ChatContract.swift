import Foundation

/// How the chat hands a criterion to the app: ordinary text that ends with one ```criterion block of JSON.
public struct Proposal: Codable, Sendable, Equatable {
    public var target: String?          // id of an existing criterion to change; nil = new
    public var name: String
    public var sentence: String
    public var strength: Int?
    public var max_seconds: Double?
    public var filter: Filter?
}

public enum ChatContract {
    public struct Answer: Sendable, Equatable {
        public var text: String
        public var proposal: Proposal?
        public var problem: String?     // told to the chat so that it can fix its proposal
    }

    public static func instructions(criteria: [Criterion], subjects: [String], today: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let language = tr("Answer in the language the person writes in.", "Answer in polite, simple Korean (존댓말), unless the person writes in another language.")
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let now = criteria.map { c in
            "- id \(c.id) | \(c.name) | \(c.sentence) | strength \(c.strength)" + (c.kind == .similar ? " | max_seconds \(Int(c.maxSeconds))" : "")
                + (c.filter.isEmpty ? "" : " | filter " + String(decoding: (try? e.encode(c.filter)) ?? Data(), as: UTF8.self))
        }.joined(separator: "\n")
        return """
        You help inside a Mac app for tidying up photos. The person describes in words which photos they may want to discard, and you turn that into a 'criterion'. They are not technical.
        Today is \(f.string(from: today)).

        How to talk:
        - \(language)
        - Keep it short and plain. Never mention technical terms, field names or settings.
        - If the meaning is unclear, ask one question at a time. If it is clear, propose right away without asking.
        - You cannot see photos and do not know how many match. The app does the searching. Only the person deletes photos.
        - A criterion can never include favourites or delete anything automatically.
        - If something cannot be expressed with the conditions below (such as photos where I look bad, a particular person, or photos without memories), say so honestly and offer the closest criterion.

        How to propose: sum up the criterion in one sentence, ask whether that is right, then end your answer with exactly one block in this form. Leave the block out when you are only asking a question.
        ```criterion
        {"target": null, "name": "Old food photos", "sentence": "Food photos more than 2 years old", "filter": {"older_than_years": 2, "subjects_any": ["food"]}}
        ```
        - target: null for a new criterion, or the id of the one below that you are changing. When changing one, repeat every value that stays the same.
        - name: at most 24 characters (12 in Korean). sentence: the description the person reads. Write both in the person's language.
        - strength: from -2 (only the worst) to 2 (wider). Only for the ids similar, blur, unclear and dark.
        - max_seconds: only for the id similar: how many seconds apart photos may be to form a group. 5 to 600.
        - All conditions in filter must hold. On an existing criterion, filter narrows its results. Allowed conditions:
          older_than_years, newer_than_years (number)
          from, to (like "2024-07-01", inclusive)
          months ([12, 1, 2])
          regions ([{"south":33.1,"north":33.6,"west":126.1,"east":127.0}], latitude and longitude. You translate place names. Photos without a location are left out)
          subjects_any (at least one is visible), subjects_none (none is visible): only names from the list below
          min_faces, max_faces (number of faces. For photos without people use max_faces 0 and subjects_none ["people"])
          has_text, screenshot, blurry, dark, low_quality, edited (true or false)

        Current criteria:
        \(now)

        Names allowed in subjects:
        \(subjects.joined(separator: " "))
        """
    }

    public static func read(_ raw: String, criteria: [Criterion], subjects: Set<String>) -> Answer {
        guard let open = raw.range(of: "```criterion") else {
            return Answer(text: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let after = raw[open.upperBound...], close = after.range(of: "```")
        let text = (raw[..<open.lowerBound] + (close.map { after[$0.upperBound...] } ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
        let json = after[..<(close?.lowerBound ?? after.endIndex)]
        guard let p = try? JSONDecoder().decode(Proposal.self, from: Data(json.utf8)) else {
            return Answer(text: text, problem: "The JSON in the block could not be read.")
        }
        if let bad = check(p, criteria, subjects) { return Answer(text: text, problem: bad) }
        return Answer(text: text, proposal: p)
    }

    static func check(_ p: Proposal, _ criteria: [Criterion], _ subjects: Set<String>) -> String? {
        let f = p.filter ?? Filter()
        if p.name.isEmpty || p.sentence.isEmpty { return "name and sentence are required." }
        let old = p.target.flatMap { t in criteria.first { $0.id == t } }
        if let t = p.target, old == nil { return "There is no criterion with target \(t)." }
        if (old?.kind ?? .custom) == .custom, f.isEmpty { return "filter needs at least one condition." }
        let unknown = ((f.subjects_any ?? []) + (f.subjects_none ?? [])).filter { !subjects.contains($0) }
        if !unknown.isEmpty { return "These subjects are not in the list: \(unknown.joined(separator: ", "))" }
        if f.subjects_any?.isEmpty == true || f.regions?.isEmpty == true || f.months?.isEmpty == true { return "Lists may not be empty." }
        if let m = f.months, !m.allSatisfy((1...12).contains) { return "months must be from 1 to 12." }
        for d in [f.from, f.to].compactMap({ $0 }) where Filter.day(d) == nil { return "The date \(d) could not be read." }
        if let a = f.from.flatMap(Filter.day), let b = f.to.flatMap(Filter.day), a > b { return "from is later than to." }
        for r in f.regions ?? [] where r.south >= r.north || abs(r.south) > 90 || abs(r.north) > 90 || abs(r.west) > 180 || abs(r.east) > 180 {
            return "The range in regions is wrong."
        }
        return nil
    }

    /// The criterion as it would be after this proposal. `newID` is used for a new one.
    public static func apply(_ p: Proposal, to criteria: [Criterion], newID: String) -> Criterion {
        var c = p.target.flatMap { t in criteria.first { $0.id == t } } ?? Criterion(id: newID, kind: .custom, name: p.name, sentence: p.sentence)
        if c.kind == .custom { c.name = p.name }
        c.sentence = p.sentence
        c.filter = p.filter ?? Filter()
        c.strength = max(-2, min(2, p.strength ?? c.strength))
        c.maxSeconds = max(5, min(longestGap, p.max_seconds ?? c.maxSeconds))
        return c
    }
}
