import AlarmKit
import Foundation

/// AlarmKitに渡すメタデータ。
/// どの種類のアラームかを区別するために使う。
struct MezameAlarmMetadata: AlarmMetadata, Codable, Hashable, Sendable {
    /// "soft"（できれば）/ "absolute"（絶対）/ "check"（二度寝チェック）/ "test"
    var kind: String
}

/// 自分で追加する「できれば」アラーム1件。
struct ExtraSoftAlarm: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var hour: Int = 8
    var minute: Int = 30
    var enabled: Bool = true
}

/// UserDefaultsに保存する設定一式。
struct SavedSettings: Codable {
    var absoluteHour: Int = 7
    var absoluteMinute: Int = 0
    var absoluteEnabled: Bool = true
    var softEnabled: Bool = true
    /// 自分で追加した「できれば」アラーム（複数可）
    var extraSoftAlarms: [ExtraSoftAlarm] = []
    /// 繰り返す曜日。Calendarのweekday（1=日曜 ... 7=土曜）。空なら1回限り。
    var weekdays: [Int] = []
    /// スケジュール済みアラームのID（UUID文字列）
    var scheduledIDs: [String] = []
    /// そのうち二度寝チェックアラームのID
    var checkIDs: [String] = []
    /// 起床ミッション完了の記録（日時）
    var wakeLogs: [Date] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        absoluteHour = try c.decodeIfPresent(Int.self, forKey: .absoluteHour) ?? 7
        absoluteMinute = try c.decodeIfPresent(Int.self, forKey: .absoluteMinute) ?? 0
        absoluteEnabled = try c.decodeIfPresent(Bool.self, forKey: .absoluteEnabled) ?? true
        softEnabled = try c.decodeIfPresent(Bool.self, forKey: .softEnabled) ?? true
        extraSoftAlarms = try c.decodeIfPresent([ExtraSoftAlarm].self, forKey: .extraSoftAlarms) ?? []
        weekdays = try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? []
        scheduledIDs = try c.decodeIfPresent([String].self, forKey: .scheduledIDs) ?? []
        checkIDs = try c.decodeIfPresent([String].self, forKey: .checkIDs) ?? []
        wakeLogs = try c.decodeIfPresent([Date].self, forKey: .wakeLogs) ?? []
    }
}

/// 時刻（時・分）と、基準日から何日ずれるかをまとめたもの。
/// 例: 絶対 0:10 の20分前は 23:50 で dayOffset = -1（前日）。
struct ShiftedTime {
    var hour: Int
    var minute: Int
    var dayOffset: Int
}

enum TimeMath {
    /// 「絶対」時刻から offsetMinutes 分ずらした時刻を返す。
    static func shifted(hour: Int, minute: Int, offsetMinutes: Int) -> ShiftedTime {
        let total = hour * 60 + minute + offsetMinutes
        // 負の値でも正しく割れるよう、床除算にする
        let dayOffset = Int(floor(Double(total) / 1440.0))
        let normalized = total - dayOffset * 1440
        return ShiftedTime(hour: normalized / 60, minute: normalized % 60, dayOffset: dayOffset)
    }

    /// Calendarのweekday（1=日曜...7=土曜）を dayOffset 日ずらす。
    static func shiftedWeekday(_ weekday: Int, dayOffset: Int) -> Int {
        let zeroBased = weekday - 1 + dayOffset
        return ((zeroBased % 7) + 7) % 7 + 1
    }

    /// Calendarのweekdayを Locale.Weekday に変換する。
    static func localeWeekday(fromCalendarWeekday weekday: Int) -> Locale.Weekday {
        switch weekday {
        case 1: return .sunday
        case 2: return .monday
        case 3: return .tuesday
        case 4: return .wednesday
        case 5: return .thursday
        case 6: return .friday
        default: return .saturday
        }
    }

    /// 「絶対」基準の曜日集合を dayOffset 日ずらした集合（Calendar形式）を返す。
    static func shiftedWeekdays(_ weekdays: Set<Int>, dayOffset: Int) -> Set<Int> {
        Set(weekdays.map { shiftedWeekday($0, dayOffset: dayOffset) })
    }

    /// 曜日集合（Calendar形式）を Locale.Weekday の配列に変換する。
    static func localeWeekdays(fromCalendarWeekdays weekdays: Set<Int>) -> [Locale.Weekday] {
        weekdays.sorted().map { localeWeekday(fromCalendarWeekday: $0) }
    }

    /// 次にその時刻が来る日時を目安として計算する（表示用）。
    /// - weekdays: このアラーム自体の曜日（ずらし済み、Calendar形式）。空なら直近のその時刻。
    static func nextDate(hour: Int, minute: Int, weekdays: Set<Int>, from now: Date = Date()) -> Date? {
        let calendar = Calendar.current
        for dayDelta in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: dayDelta, to: now) else { continue }
            if !weekdays.isEmpty {
                let weekday = calendar.component(.weekday, from: day)
                guard weekdays.contains(weekday) else { continue }
            }
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = hour
            components.minute = minute
            components.second = 0
            if let candidate = calendar.date(from: components), candidate > now {
                return candidate
            }
        }
        return nil
    }
}
