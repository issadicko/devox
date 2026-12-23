import Foundation

public enum TimeTools {
    static func formatter(_ format: String, _ zone: TimeZone, locale: String = "en_US_POSIX") -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter
    }

    public static func local(_ date: Date, zone: TimeZone = .current) -> String {
        formatter("EEEE d MMMM yyyy 'à' HH:mm:ss", zone, locale: "fr_FR").string(from: date)
    }

    public static func relative(_ date: Date, to now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter.localizedString(for: date, relativeTo: now)
    }

    public static func parse(_ text: String, now: Date, zone: TimeZone) -> (date: Date, format: String)? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text.lowercased() == "now" { return (now, "Maintenant") }
        if text.range(of: #"^-?\d{1,19}(\.\d+)?$"#, options: .regularExpression) != nil, let value = Double(text) {
            let digits = text.prefix { $0 != "." }.filter(\.isNumber).count
            switch digits {
            case ...11: return (Date(timeIntervalSince1970: value), "Timestamp en secondes")
            case 12...14: return (Date(timeIntervalSince1970: value / 1e3), "Timestamp en millisecondes")
            case 15...17: return (Date(timeIntervalSince1970: value / 1e6), "Timestamp en microsecondes")
            default: return (Date(timeIntervalSince1970: value / 1e9), "Timestamp en nanosecondes")
            }
        }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return (date, "ISO 8601") }
        iso.formatOptions.insert(.withFractionalSeconds)
        if let date = iso.date(from: text) { return (date, "ISO 8601") }
        for (format, label) in [("yyyy-MM-dd HH:mm:ss", "Date et heure"), ("yyyy-MM-dd'T'HH:mm:ss", "Date et heure"),
                                ("yyyy-MM-dd HH:mm", "Date et heure"), ("yyyy-MM-dd'T'HH:mm", "Date et heure"),
                                ("yyyy-MM-dd", "Date"), ("dd/MM/yyyy HH:mm:ss", "Date française"),
                                ("dd/MM/yyyy HH:mm", "Date française"), ("dd/MM/yyyy", "Date française"),
                                ("EEE, dd MMM yyyy HH:mm:ss Z", "RFC 2822"), ("EEE, dd MMM yyyy HH:mm:ss zzz", "En-tête HTTP")] {
            if let date = formatter(format, zone).date(from: text) { return (date, label) }
        }
        return nil
    }

    public static func rows(_ text: String, utc: Bool, now: Date = Date()) throws -> [ResultRow] {
        let utcZone = TimeZone(identifier: "UTC")!
        guard let (date, format) = parse(text, now: now, zone: utc ? utcZone : .current) else {
            throw ToolError("Format de date inconnu. Essaie 1767225600, 2026-01-01T00:00:00Z ou 01/01/2026 08:30.")
        }
        let seconds = date.timeIntervalSince1970
        guard abs(seconds) < 1e12 else { throw ToolError("Cette date est hors limites.") }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return [
            ResultRow("Format reconnu", format),
            ResultRow("Heure locale", local(date) + " (\(TimeZone.current.identifier))"),
            ResultRow("Heure UTC", local(date, zone: utcZone)),
            ResultRow("Écart", relative(date, to: now)),
            ResultRow("Secondes", String(Int64(seconds.rounded(.down)))),
            ResultRow("Millisecondes", String(Int64((seconds * 1000).rounded()))),
            ResultRow("ISO 8601 UTC", formatter("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", utcZone).string(from: date)),
            ResultRow("ISO 8601 local", formatter("yyyy-MM-dd'T'HH:mm:ssxxx", .current).string(from: date)),
            ResultRow("RFC 2822", formatter("EEE, dd MMM yyyy HH:mm:ss Z", .current).string(from: date)),
            ResultRow("Semaine", "Semaine \(calendar.component(.weekOfYear, from: date)), jour \(calendar.ordinality(of: .day, in: .year, for: date) ?? 0) de l'année"),
        ]
    }
}

public struct Cron {
    struct Field { let values: Set<Int>; let isAny: Bool; let source: String }
    let minute, hour, day, month, weekday: Field

    public init(_ text: String) throws {
        let shortcuts = ["@hourly": "0 * * * *", "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@weekly": "0 0 * * 0",
                         "@monthly": "0 0 1 * *", "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *"]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = (shortcuts[trimmed.lowercased()] ?? trimmed).split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5 else {
            throw ToolError("Une expression cron a 5 champs : minute, heure, jour, mois, jour de la semaine. Celle-ci en a \(parts.count).")
        }
        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        let days = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]
        minute = try Self.field(parts[0], 0...59, "Minute")
        hour = try Self.field(parts[1], 0...23, "Heure")
        day = try Self.field(parts[2], 1...31, "Jour")
        month = try Self.field(parts[3], 1...12, "Mois", names: months, base: 1)
        // 0 et 7 désignent tous les deux dimanche.
        let raw = try Self.field(parts[4], 0...7, "Jour de la semaine", names: days, base: 0)
        weekday = Field(values: Set(raw.values.map { $0 % 7 }), isAny: raw.isAny, source: raw.source)
    }

    private static func field(_ text: String, _ range: ClosedRange<Int>, _ name: String,
                              names: [String] = [], base: Int = 0) throws -> Field {
        func number(_ part: Substring) throws -> Int {
            if let index = names.firstIndex(of: part.uppercased()) { return index + base }
            guard let value = Int(part), range.contains(value) else {
                throw ToolError("\(name) : « \(part) » doit être entre \(range.lowerBound) et \(range.upperBound).")
            }
            return value
        }
        var values = Set<Int>()
        for item in text.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = item.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            var step = 1
            if pieces.count == 2 {
                guard let value = Int(pieces[1]), value > 0 else { throw ToolError("\(name) : le pas « \(pieces[1]) » doit être un entier positif.") }
                step = value
            }
            let bounds: ClosedRange<Int>
            if pieces[0] == "*" { bounds = range }
            else if pieces[0].contains("-") {
                let ends = pieces[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
                let low = try number(ends[0]), high = try number(ends[1])
                guard low <= high else { throw ToolError("\(name) : l'intervalle « \(pieces[0]) » est à l'envers.") }
                bounds = low...high
            } else {
                let value = try number(pieces[0])
                bounds = pieces.count == 2 ? value...range.upperBound : value...value
            }
            values.formUnion(stride(from: bounds.lowerBound, through: bounds.upperBound, by: step))
        }
        return Field(values: values, isAny: text.hasPrefix("*"), source: text)
    }

    public func nextRuns(_ count: Int, after date: Date, calendar: Calendar = .current) -> [Date] {
        var runs: [Date] = [], start = calendar.startOfDay(for: date)
        let hours = hour.values.sorted(), minutes = minute.values.sorted()
        // 8 ans suffisent : c'est le plus long écart entre deux 29 février.
        for _ in 0..<(366 * 8 + 2) {
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: start)
            let dayMatches = day.values.contains(parts.day!), weekdayMatches = weekday.values.contains(parts.weekday! - 1)
            // Règle historique de cron : si jour et jour de la semaine sont tous deux fixés, un seul suffit.
            let matches = day.isAny || weekday.isAny ? dayMatches && weekdayMatches : dayMatches || weekdayMatches
            if month.values.contains(parts.month!), matches {
                for hour in hours {
                    for minute in minutes {
                        guard let run = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day,
                                                                           hour: hour, minute: minute)),
                              run > date, calendar.component(.hour, from: run) == hour else { continue }
                        runs.append(run)
                        if runs.count == count { return runs }
                    }
                }
            }
            start = calendar.date(byAdding: .day, value: 1, to: start)!
        }
        return runs
    }

    public var summary: String {
        let dayNames = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"]
        let monthNames = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"]
        func list(_ items: [String]) -> String {
            items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " et " + items.last!
        }
        func step(_ field: Field) -> Int? { field.source.hasPrefix("*/") ? Int(field.source.dropFirst(2)) : nil }
        let hours = hour.values.sorted(), minutes = minute.values.sorted()

        var text: String
        if hours.count * minutes.count <= 6 {
            text = "À " + list(hours.flatMap { h in minutes.map { String(format: "%02d:%02d", h, $0) } })
        } else {
            if minute.source == "*" { text = "Chaque minute" }
            else if let step = step(minute) { text = "Toutes les \(step) minutes" }
            else { text = "À la minute " + list(minutes.map(String.init)) }
            if let step = step(hour) { text += ", toutes les \(step) heures" }
            else if hour.source != "*" {
                let contiguous = hours.count > 2 && hours.last! - hours.first! == hours.count - 1
                text += contiguous ? ", de \(hours.first!) h à \(hours.last!) h" : ", à " + list(hours.map { "\($0) h" })
            } else if step(minute) == nil, minute.source != "*" { text += " de chaque heure" }
        }
        let weekdays = weekday.values.sorted { ($0 + 6) % 7 < ($1 + 6) % 7 }
        let weekdayText = weekdays == [1, 2, 3, 4, 5] ? "du lundi au vendredi" : "le " + list(weekdays.map { dayNames[$0] })
        let dayText = "le " + list(day.values.sorted().map(String.init)) + " du mois"
        switch (day.isAny && day.values.count == 31, weekday.isAny && weekday.values.count == 7) {
        case (true, true): text += ", tous les jours"
        case (true, false): text += ", \(weekdayText)"
        case (false, true): text += ", \(dayText)"
        case (false, false): text += day.isAny || weekday.isAny ? ", \(dayText) et seulement \(weekdayText)" : ", \(dayText) ou \(weekdayText)"
        }
        if month.values.count < 12 { text += ", en " + list(month.values.sorted().map { monthNames[$0 - 1] }) }
        return text + "."
    }

    public static func rows(_ text: String, now: Date = Date()) throws -> [ResultRow] {
        let cron = try Cron(text)
        let runs = cron.nextRuns(5, after: now)
        guard !runs.isEmpty else { throw ToolError("Cette expression ne se déclenche jamais, par exemple un 30 février.") }
        return [ResultRow("Description", cron.summary)] + runs.enumerated().map {
            ResultRow($0.offset == 0 ? "Prochaine exécution" : "Puis", "\(TimeTools.local($0.element)) (\(TimeTools.relative($0.element, to: now)))")
        }
    }
}
