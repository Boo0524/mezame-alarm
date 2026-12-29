import AlarmKit
import AppIntents
import Combine
import Foundation
import SwiftUI

/// アラームの設定・スケジュール・保存をまとめて担当する。
@MainActor
final class AlarmStore: ObservableObject {
    // MARK: - 設定（変更のたびに保存する）

    @Published var absoluteDate: Date { didSet { save() } }
    @Published var absoluteEnabled: Bool { didSet { save() } }
    @Published var softEnabled: Bool { didSet { save() } }
    /// 自分で追加した「できれば」アラーム（複数可）
    @Published var extraSoftAlarms: [ExtraSoftAlarm] { didSet { save() } }
    /// 繰り返す曜日（Calendar形式 1=日曜...7=土曜）。空なら1回限り。
    @Published var weekdays: Set<Int> { didSet { save() } }
    @Published var wakeLogs: [Date] { didSet { save() } }

    // MARK: - 表示用の状態

    @Published var statusMessage: String = ""
    @Published var authorizationText: String = "未確認"
    @Published var registeredCount: Int = 0

    private var scheduledIDs: [String]
    private var checkIDs: [String]
    private let defaultsKey = "mezameAlarm.settings.v1"

    init() {
        var settings = SavedSettings()
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(SavedSettings.self, from: data) {
            settings = decoded
        }
        absoluteDate = Calendar.current.date(
            bySettingHour: settings.absoluteHour,
            minute: settings.absoluteMinute,
            second: 0,
            of: Date()
        ) ?? Date()
        absoluteEnabled = settings.absoluteEnabled
        softEnabled = settings.softEnabled
        extraSoftAlarms = settings.extraSoftAlarms
        weekdays = Set(settings.weekdays)
        wakeLogs = settings.wakeLogs
        scheduledIDs = settings.scheduledIDs
        checkIDs = settings.checkIDs
        authorizationText = Self.text(for: AlarmManager.shared.authorizationState)
        registeredCount = (try? AlarmManager.shared.alarms.count) ?? 0
    }

    // MARK: - 時刻の計算

    var absoluteHour: Int { Calendar.current.component(.hour, from: absoluteDate) }
    var absoluteMinute: Int { Calendar.current.component(.minute, from: absoluteDate) }

    /// 「できれば」= 絶対の20分前（前日になることもある）
    var softTime: ShiftedTime {
        TimeMath.shifted(hour: absoluteHour, minute: absoluteMinute, offsetMinutes: -20)
    }

    /// 二度寝チェック1回目 = 絶対の5分後
    var check1Time: ShiftedTime {
        TimeMath.shifted(hour: absoluteHour, minute: absoluteMinute, offsetMinutes: 5)
    }

    /// 二度寝チェック2回目 = 絶対の15分後
    var check2Time: ShiftedTime {
        TimeMath.shifted(hour: absoluteHour, minute: absoluteMinute, offsetMinutes: 15)
    }

    var absoluteTimeText: String { Self.timeText(hour: absoluteHour, minute: absoluteMinute) }

    var softTimeText: String {
        let prefix = softTime.dayOffset < 0 ? "前日 " : ""
        return prefix + Self.timeText(hour: softTime.hour, minute: softTime.minute)
    }

    /// 次に鳴る時刻の目安（セット済みの場合のみ）。
    var nextAlarmText: String {
        guard !scheduledIDs.isEmpty else { return "未セット" }
        var candidates: [(date: Date, label: String)] = []
        if softEnabled,
           let date = TimeMath.nextDate(
               hour: softTime.hour,
               minute: softTime.minute,
               weekdays: TimeMath.shiftedWeekdays(weekdays, dayOffset: softTime.dayOffset)
           ) {
            candidates.append((date, "できれば"))
        }
        for extra in extraSoftAlarms where extra.enabled {
            if let date = TimeMath.nextDate(hour: extra.hour, minute: extra.minute, weekdays: weekdays) {
                candidates.append((date, "できれば（追加）"))
            }
        }
        if absoluteEnabled {
            if let date = TimeMath.nextDate(hour: absoluteHour, minute: absoluteMinute, weekdays: weekdays) {
                candidates.append((date, "絶対"))
            }
            for (time, label) in [(check1Time, "チェック1回目"), (check2Time, "チェック2回目")] {
                if let date = TimeMath.nextDate(
                    hour: time.hour,
                    minute: time.minute,
                    weekdays: TimeMath.shiftedWeekdays(weekdays, dayOffset: time.dayOffset)
                ) {
                    candidates.append((date, label))
                }
            }
        }
        guard let next = candidates.min(by: { $0.date < $1.date }) else { return "未セット" }
        return "\(Self.dateText(next.date))（\(next.label)）"
    }

    // MARK: - 許可

    func refreshStatus() {
        authorizationText = Self.text(for: AlarmManager.shared.authorizationState)
        registeredCount = (try? AlarmManager.shared.alarms.count) ?? 0
    }

    private func requestAuthorization() async -> Bool {
        do {
            let state = try await AlarmManager.shared.requestAuthorization()
            authorizationText = Self.text(for: state)
            switch state {
            case .authorized:
                return true
            case .denied:
                statusMessage = "アラームの許可が拒否されています。iPhoneの「設定」→「アプリ」→「MezameAlarm」からアラームを許可してください。"
                return false
            case .notDetermined:
                statusMessage = "アラームの許可がまだ決まっていません。もう一度「アラームをセット」を押してください。"
                return false
            @unknown default:
                statusMessage = "許可状態を確認できませんでした。"
                return false
            }
        } catch {
            statusMessage = "許可のリクエストに失敗しました: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - スケジュール

    /// 設定に基づいて、できれば・絶対・二度寝チェックをまとめてセットする。
    func scheduleAll() async {
        guard await requestAuthorization() else {
            refreshStatus()
            return
        }
        do {
            try cancelAllExisting()

            var newIDs: [String] = []
            var newCheckIDs: [String] = []

            if softEnabled {
                let id = UUID()
                try await scheduleSoftAlarm(id: id, hour: softTime.hour, minute: softTime.minute, dayOffset: softTime.dayOffset)
                newIDs.append(id.uuidString)
            }

            for extra in extraSoftAlarms where extra.enabled {
                let id = UUID()
                try await scheduleSoftAlarm(id: id, hour: extra.hour, minute: extra.minute, dayOffset: 0)
                newIDs.append(id.uuidString)
            }

            if absoluteEnabled {
                let absoluteID = UUID()
                try await scheduleOpenAppAlarm(
                    id: absoluteID,
                    title: "絶対に起きる時間です",
                    kind: "absolute",
                    tintColor: .orange,
                    hour: absoluteHour,
                    minute: absoluteMinute,
                    shiftedWeekdays: weekdays
                )
                newIDs.append(absoluteID.uuidString)

                for time in [check1Time, check2Time] {
                    let checkID = UUID()
                    try await scheduleOpenAppAlarm(
                        id: checkID,
                        title: "起きていますか？",
                        kind: "check",
                        tintColor: .red,
                        hour: time.hour,
                        minute: time.minute,
                        shiftedWeekdays: TimeMath.shiftedWeekdays(weekdays, dayOffset: time.dayOffset)
                    )
                    newIDs.append(checkID.uuidString)
                    newCheckIDs.append(checkID.uuidString)
                }
            }

            scheduledIDs = newIDs
            checkIDs = newCheckIDs
            save()

            if newIDs.isEmpty {
                statusMessage = "有効なアラームがないため、何もセットしませんでした。"
            } else {
                var message = "セットしました。次に鳴るのは \(nextAlarmText) の目安です。"
                message += "YouTubeを前面にしても、マナーモードでも鳴ります。"
                if !absoluteEnabled {
                    message += "（「絶対」がオフのため、二度寝チェックはセットしていません）"
                }
                statusMessage = message
            }
        } catch {
            statusMessage = "セットに失敗しました: \(error.localizedDescription)"
        }
        refreshStatus()
    }

    /// 実機確認用のテストアラーム（約1〜2分後、1回限り）。
    func scheduleTestAlarm() async {
        guard await requestAuthorization() else {
            refreshStatus()
            return
        }
        do {
            let target = Date().addingTimeInterval(120)
            let components = Calendar.current.dateComponents([.hour, .minute], from: target)
            let id = UUID()
            try await scheduleOpenAppAlarm(
                id: id,
                title: "テストアラームです",
                kind: "test",
                tintColor: .blue,
                hour: components.hour ?? 0,
                minute: components.minute ?? 0,
                shiftedWeekdays: []
            )
            scheduledIDs.append(id.uuidString)
            save()
            statusMessage = "テストアラームをセットしました。約1〜2分後に鳴ります。YouTubeを前面にしたり、画面をロックしたりして待ってみてください。"
        } catch {
            statusMessage = "テストアラームのセットに失敗しました: \(error.localizedDescription)"
        }
        refreshStatus()
    }

    /// 「できれば」アラーム（停止ボタン＋5分スヌーズ）。
    private func scheduleSoftAlarm(id: UUID, hour: Int, minute: Int, dayOffset: Int) async throws {
        let time = ShiftedTime(hour: hour, minute: minute, dayOffset: dayOffset)
        // 停止ボタンはシステムが自動で表示する（stopButton付き初期化子はdeprecated）。
        let alert = AlarmPresentation.Alert(
            title: "できれば起きる時間です",
            stopButton: AlarmButton(
                text: "停止",
                textColor: .white,
                systemImageName: "stop.fill"
            ),
            secondaryButton: AlarmButton(
                text: "スヌーズ",
                textColor: .white,
                systemImageName: "repeat"
            ),
            secondaryButtonBehavior: .countdown
        )
        let countdown = AlarmPresentation.Countdown(
            title: "スヌーズ中"
        )
        let paused = AlarmPresentation.Paused(
            title: "スヌーズを一時停止中",
            resumeButton: AlarmButton(
                text: "再開",
                textColor: .white,
                systemImageName: "play.circle"
            )
        )
        let presentation = AlarmPresentation(alert: alert, countdown: countdown, paused: paused)
        let attributes = AlarmAttributes(
            presentation: presentation,
            metadata: MezameAlarmMetadata(kind: "soft"),
            tintColor: .teal
        )
        let shifted = TimeMath.shiftedWeekdays(weekdays, dayOffset: time.dayOffset)
        let schedule = Alarm.Schedule.relative(
            .init(
                time: .init(hour: time.hour, minute: time.minute),
                repeats: shifted.isEmpty ? .never : .weekly(TimeMath.localeWeekdays(fromCalendarWeekdays: shifted))
            )
        )
        let configuration = AlarmManager.AlarmConfiguration(
            countdownDuration: Alarm.CountdownDuration(preAlert: nil, postAlert: 300),
            schedule: schedule,
            attributes: attributes,
            stopIntent: nil,
            secondaryIntent: nil,
            sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    /// 停止ボタン＋「アプリを開く」ボタンのアラーム（絶対・チェック・テスト共通）。
    private func scheduleOpenAppAlarm(
        id: UUID,
        title: LocalizedStringResource,
        kind: String,
        tintColor: Color,
        hour: Int,
        minute: Int,
        shiftedWeekdays: Set<Int>
    ) async throws {
        let alert = AlarmPresentation.Alert(
            title: title,
            stopButton: AlarmButton(
                text: "停止",
                textColor: .white,
                systemImageName: "stop.fill"
            ),
            secondaryButton: AlarmButton(
                text: "アプリを開く",
                textColor: .white,
                systemImageName: "arrow.up.forward.app"
            ),
            secondaryButtonBehavior: .custom
        )
        let presentation = AlarmPresentation(alert: alert)
        let attributes = AlarmAttributes(
            presentation: presentation,
            metadata: MezameAlarmMetadata(kind: kind),
            tintColor: tintColor
        )
        let schedule = Alarm.Schedule.relative(
            .init(
                time: .init(hour: hour, minute: minute),
                repeats: shiftedWeekdays.isEmpty
                    ? .never
                    : .weekly(TimeMath.localeWeekdays(fromCalendarWeekdays: shiftedWeekdays))
            )
        )
        let configuration = AlarmManager.AlarmConfiguration(
            countdownDuration: nil,
            schedule: schedule,
            attributes: attributes,
            stopIntent: nil,
            secondaryIntent: OpenMezameAppIntent(),
            sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    // MARK: - 追加の「できれば」

    func addExtraSoftAlarm() {
        guard extraSoftAlarms.count < 10 else {
            statusMessage = "追加できる「できれば」は10件までです。"
            return
        }
        extraSoftAlarms.append(ExtraSoftAlarm())
    }

    func removeExtraSoftAlarm(id: UUID) {
        extraSoftAlarms.removeAll { $0.id == id }
    }

    // MARK: - キャンセル・ミッション完了

    /// このアプリが登録したアラームをすべてキャンセルする。
    private func cancelAllExisting() throws {
        let existing = try AlarmManager.shared.alarms
        for alarm in existing {
            try AlarmManager.shared.cancel(id: alarm.id)
        }
        // 一覧に載っていない保存済みIDも念のため消しておく（無ければ無視）
        for idString in scheduledIDs {
            if let uuid = UUID(uuidString: idString) {
                try? AlarmManager.shared.cancel(id: uuid)
            }
        }
        scheduledIDs = []
        checkIDs = []
        save()
    }

    func cancelAll() {
        do {
            try cancelAllExisting()
            statusMessage = "すべてのアラームをキャンセルしました。"
        } catch {
            statusMessage = "キャンセルに失敗しました: \(error.localizedDescription)"
        }
        refreshStatus()
    }

    /// 起床ミッション完了時: チェックアラームを止めて、起床記録を残す。
    func completeMission() {
        for idString in checkIDs {
            if let uuid = UUID(uuidString: idString) {
                try? AlarmManager.shared.cancel(id: uuid)
            }
        }
        scheduledIDs.removeAll { checkIDs.contains($0) }
        checkIDs = []
        wakeLogs.insert(Date(), at: 0)
        save()
        statusMessage = "起床ミッション完了。チェックアラームを止めました。おはようございます！"
        refreshStatus()
    }

    func clearWakeLogs() {
        wakeLogs = []
    }

    // MARK: - 保存

    private func save() {
        var settings = SavedSettings()
        settings.absoluteHour = absoluteHour
        settings.absoluteMinute = absoluteMinute
        settings.absoluteEnabled = absoluteEnabled
        settings.softEnabled = softEnabled
        settings.extraSoftAlarms = extraSoftAlarms
        settings.weekdays = weekdays.sorted()
        settings.scheduledIDs = scheduledIDs
        settings.checkIDs = checkIDs
        settings.wakeLogs = wakeLogs
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    // MARK: - 表示用ヘルパー

    static func timeText(hour: Int, minute: Int) -> String {
        String(format: "%d:%02d", hour, minute)
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M/d(E) H:mm"
        return formatter.string(from: date)
    }

    private static func text(for state: AlarmManager.AuthorizationState) -> String {
        switch state {
        case .authorized: return "許可済み"
        case .denied: return "拒否されています"
        case .notDetermined: return "未許可（セット時に確認します）"
        @unknown default: return "不明"
        }
    }
}

/// アラーム画面の「アプリを開く」ボタンを押したときに実行されるIntent。
/// openAppWhenRun = true なので、実行と同時にアプリが前面に開く。
struct OpenMezameAppIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "アプリを開く"
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}
