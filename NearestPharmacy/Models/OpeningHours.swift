import Foundation

/// A weekly schedule parsed from an OpenStreetMap `opening_hours` value.
///
/// Only the part of the syntax that pharmacies commonly use is supported: weekday rules with
/// time ranges, `off` and `24/7`. Everything else fails to parse, so the app can say that the
/// hours are unknown instead of giving a wrong answer.
struct OpeningHours: Equatable, Sendable {
    /// Minutes from midnight. `close` is greater than 1440 when the place stays open past midnight.
    struct Interval: Equatable, Sendable {
        let open: Int
        let close: Int
    }

    enum Weekday: Int, CaseIterable, Sendable {
        case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday
    }

    /// One entry per weekday, Monday first, each sorted by opening time.
    private var week: [[Interval]] = Array(repeating: [], count: Weekday.allCases.count)

    /// `nil` when the value uses syntax this parser does not support, so the caller shows
    /// "hours unknown" rather than a wrong answer.
    init?(osm: String) {
        var appliedARule = false

        for part in osm.split(separator: ";") {
            guard let rules = Self.rules(in: part) else { return nil }

            // A later rule replaces earlier ones for the weekdays it names. Rules joined by a
            // comma add to a day instead (`Mo-Fr 09:00-12:00, We 14:00-18:00`), which this
            // parser does not model, so such a value counts as unknown.
            var namedInThisPart = Set<Weekday>()
            for rule in rules {
                guard let weekdays = rule.targetWeekdays else { continue }
                guard namedInThisPart.isDisjoint(with: weekdays) else { return nil }
                namedInThisPart.formUnion(weekdays)
                for weekday in weekdays {
                    week[weekday.rawValue - 1] = rule.intervals.sorted { $0.open < $1.open }
                }
                appliedARule = true
            }
        }

        guard appliedARule else { return nil }
    }

    /// The opening times that start on `weekday`, sorted by opening time.
    func intervals(on weekday: Weekday) -> [Interval] {
        week[weekday.rawValue - 1]
    }

    /// Whether the place is open at `date`. Opening hours are local times, so they are
    /// evaluated in the time zone of the place, not of the device.
    func status(at date: Date, in timeZone: TimeZone) -> OpenStatus {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let periods = Self.merged(openPeriods(around: date, calendar: calendar))

        if let current = periods.first(where: { $0.start <= date && date < $0.end }) {
            // The schedule repeats weekly, so a place still open a week from now never closes.
            let weekFromNow = calendar.date(byAdding: .day, value: Self.lookAheadDays, to: date) ?? .distantFuture
            return .open(until: current.end >= weekFromNow ? nil : current.end)
        }
        return .closed(opens: periods.first { $0.start > date }?.start)
    }
}

/// Whether a place is open, and when that next changes.
enum OpenStatus: Equatable, Sendable {
    /// `until` is `nil` when the place is open around the clock.
    case open(until: Date?)
    /// `opens` is `nil` when the place does not open in the next 7 days.
    case closed(opens: Date?)

    var isOpen: Bool {
        if case .open = self { true } else { false }
    }
}

// MARK: - Evaluating

private extension OpeningHours {
    static let lookAheadDays = 7

    /// The schedule as real dates, from the day before `date` (whose hours may run past
    /// midnight) to a week ahead.
    func openPeriods(around date: Date, calendar: Calendar) -> [DateInterval] {
        let today = calendar.startOfDay(for: date)

        return (-1...Self.lookAheadDays).flatMap { offset -> [DateInterval] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let weekday = Weekday(calendarWeekday: calendar.component(.weekday, from: day))
            else { return [] }

            return intervals(on: weekday).compactMap { interval in
                guard let start = Self.date(minutes: interval.open, into: day, calendar: calendar),
                      let end = Self.date(minutes: interval.close, into: day, calendar: calendar),
                      start < end
                else { return nil }
                return DateInterval(start: start, end: end)
            }
        }
    }

    /// The wall-clock time `minutes` after midnight on `day`. Setting the hour, rather than
    /// adding minutes, keeps "08:00" at 08:00 on days when the clocks change.
    static func date(minutes: Int, into day: Date, calendar: Calendar) -> Date? {
        guard let date = calendar.date(byAdding: .day, value: minutes / minutesPerDay, to: day) else { return nil }
        let minuteOfDay = minutes % minutesPerDay
        return calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: date)
    }

    /// Joins periods that touch or overlap, so "until 24:00" followed by "from 00:00" is one run.
    static func merged(_ periods: [DateInterval]) -> [DateInterval] {
        periods.sorted { $0.start < $1.start }.reduce(into: [DateInterval]()) { runs, period in
            if let last = runs.last, period.start <= last.end {
                runs[runs.count - 1] = DateInterval(start: last.start, end: max(last.end, period.end))
            } else {
                runs.append(period)
            }
        }
    }
}

// MARK: - Parsing

private let minutesPerDay = 24 * 60

/// One rule, such as `Mo-Fr 08:00-20:00` or `Sa,Su off`.
private struct Rule {
    var weekdays: Set<OpeningHours.Weekday> = []
    var namesHoliday = false
    var intervals: [OpeningHours.Interval] = []
    var isClosed = false

    var hasSelector: Bool { !weekdays.isEmpty || namesHoliday }
    var hasBody: Bool { isClosed || !intervals.isEmpty }

    /// The weekdays the rule sets hours for. No selector means every day. `nil` when the rule
    /// is only about holidays, which cannot be resolved without a holiday calendar.
    var targetWeekdays: [OpeningHours.Weekday]? {
        if !weekdays.isEmpty { return Array(weekdays) }
        return namesHoliday ? nil : OpeningHours.Weekday.allCases
    }
}

/// One word of a rule.
private enum Token {
    case weekdays([OpeningHours.Weekday])
    /// `PH` or `SH`: public or school holidays.
    case holiday
    case hours(OpeningHours.Interval)
    case closed

    init?(_ word: Substring) {
        switch word {
        case "off", "closed":
            self = .closed
        case "PH", "SH":
            self = .holiday
        case "24/7":
            self = .hours(OpeningHours.Interval(open: 0, close: minutesPerDay))
        default:
            if let interval = OpeningHours.Interval(osm: word) {
                self = .hours(interval)
            } else if let weekdays = OpeningHours.Weekday.selection(osm: word) {
                self = .weekdays(weekdays)
            } else {
                return nil
            }
        }
    }
}

private extension OpeningHours {
    /// The rules in one `;`-separated part, or `nil` if any word in it is not understood.
    ///
    /// Usually that is a single rule. Mappers also write a comma where a semicolon belongs,
    /// as in `Mo-Fr 10:00-18:00, Sa 10:00-15:00`, so a weekday that follows hours starts
    /// the next rule.
    static func rules(in part: Substring) -> [Rule]? {
        var finished: [Rule] = []
        var rule = Rule()

        for word in part.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            guard let token = Token(word) else { return nil }

            switch token {
            case .weekdays(let weekdays):
                if rule.hasBody {
                    finished.append(rule)
                    rule = Rule()
                }
                rule.weekdays.formUnion(weekdays)
            case .holiday:
                if rule.hasBody {
                    finished.append(rule)
                    rule = Rule()
                }
                rule.namesHoliday = true
            case .hours(let interval):
                guard !rule.isClosed else { return nil }
                rule.intervals.append(interval)
            case .closed:
                guard !rule.hasBody else { return nil }
                rule.isClosed = true
            }
        }

        if rule.hasBody {
            finished.append(rule)
        } else if rule.hasSelector {
            // Days without hours, such as a bare "Mo-Fr".
            return nil
        }
        return finished
    }
}

private extension OpeningHours.Interval {
    /// `08:00-20:00`. A range that ends at or before its start, such as `22:00-02:00`,
    /// closes on the next day.
    init?(osm: Substring) {
        let ends = osm.split(separator: "-", omittingEmptySubsequences: false)
        guard ends.count == 2,
              let open = Self.minutes(ends[0]), open < minutesPerDay,
              let close = Self.minutes(ends[1])
        else { return nil }

        self.init(open: open, close: close > open ? close : close + minutesPerDay)
    }

    /// `08:30` as minutes from midnight. `24:00` is allowed, as the end of a day.
    private static func minutes(_ time: Substring) -> Int? {
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              minute < 60, hour < 24 || (hour == 24 && minute == 0)
        else { return nil }

        return hour * 60 + minute
    }
}

private extension OpeningHours.Weekday {
    private static let abbreviations = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]

    init?(abbreviation: Substring) {
        guard let index = Self.abbreviations.firstIndex(of: String(abbreviation)) else { return nil }
        self.init(rawValue: index + 1)
    }

    /// `Calendar` numbers weekdays from Sunday = 1.
    init?(calendarWeekday: Int) {
        self.init(rawValue: (calendarWeekday + 5) % 7 + 1)
    }

    /// A single day (`Sa`) or a range (`Mo-Fr`). A range may wrap around the week: `Sa-Mo`.
    static func selection(osm: Substring) -> [Self]? {
        let ends = osm.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(ends.count),
              let first = Self(abbreviation: ends[0]),
              let last = Self(abbreviation: ends[ends.count - 1])
        else { return nil }

        let count = (last.rawValue - first.rawValue + 7) % 7 + 1
        return (0..<count).compactMap { Self(rawValue: (first.rawValue - 1 + $0) % 7 + 1) }
    }
}
