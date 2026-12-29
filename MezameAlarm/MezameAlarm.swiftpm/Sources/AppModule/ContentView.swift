import SwiftUI

struct ContentView: View {
    @StateObject private var store = AlarmStore()

    init() {}

    /// 日曜始まりの曜日表示（Calendar形式の番号とラベル）
    private let weekdayLabels: [(weekday: Int, label: String)] = [
        (1, "日"), (2, "月"), (3, "火"), (4, "水"), (5, "木"), (6, "金"), (7, "土")
    ]

    var body: some View {
        NavigationStack {
            Form {
                absoluteSection
                softSection
                repeatSection
                actionSection
                statusSection
                missionSection
                wakeLogSection
                noteSection
            }
            .navigationTitle("目覚めアラーム")
            .onAppear {
                store.refreshStatus()
            }
        }
    }

    // MARK: - 絶対

    private var absoluteSection: some View {
        Section {
            DatePicker(
                "絶対に起きる時刻",
                selection: $store.absoluteDate,
                displayedComponents: .hourAndMinute
            )
            Toggle("「絶対」を有効にする", isOn: $store.absoluteEnabled)
            Text("止めた後に起床ミッションを開いてください。解かないと+5分・+15分に「起きていますか？」チェックが鳴ります。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("絶対に起きる")
        }
    }

    // MARK: - できれば

    private var softSection: some View {
        Section {
            HStack {
                Text("できれば起きる時刻")
                Spacer()
                Text(store.softTimeText)
                    .fontWeight(.semibold)
            }
            Toggle("20分前の「できれば」を有効にする", isOn: $store.softEnabled)
            Text("「絶対」の20分前に自動でセットされます。停止ボタンで止まり、5分スヌーズも使えます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach($store.extraSoftAlarms) { $extra in
                HStack {
                    DatePicker(
                        "追加のできれば",
                        selection: Binding(
                            get: {
                                Calendar.current.date(
                                    bySettingHour: extra.hour,
                                    minute: extra.minute,
                                    second: 0,
                                    of: Date()
                                ) ?? Date()
                            },
                            set: { date in
                                extra.hour = Calendar.current.component(.hour, from: date)
                                extra.minute = Calendar.current.component(.minute, from: date)
                            }
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    Toggle("", isOn: $extra.enabled)
                        .labelsHidden()
                    Button(role: .destructive) {
                        store.removeExtraSoftAlarm(id: extra.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
            Button {
                store.addExtraSoftAlarm()
            } label: {
                Label("「できれば」を追加", systemImage: "plus.circle")
            }
            Text("追加した時刻も「できれば」と同じく、停止ボタンで止まり5分スヌーズが使えます。曜日設定は共通です。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("できれば起きる")
        }
    }

    // MARK: - 繰り返し

    private var repeatSection: some View {
        Section {
            HStack(spacing: 8) {
                ForEach(weekdayLabels, id: \.weekday) { item in
                    let isSelected = store.weekdays.contains(item.weekday)
                    Button(item.label) {
                        if isSelected {
                            store.weekdays.remove(item.weekday)
                        } else {
                            store.weekdays.insert(item.weekday)
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(isSelected ? .orange : .gray)
                    .fontWeight(isSelected ? .bold : .regular)
                }
            }
            Text(store.weekdays.isEmpty
                 ? "曜日を選んでいないので1回限りです。"
                 : "選んだ曜日に毎週繰り返します。「できれば」やチェックが前日・翌日になる場合は、曜日も自動でずらします。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("繰り返し")
        }
    }

    // MARK: - 操作

    private var actionSection: some View {
        Section {
            Button {
                Task { await store.scheduleAll() }
            } label: {
                Label("アラームをセット", systemImage: "alarm.fill")
                    .fontWeight(.bold)
            }
            Button {
                Task { await store.scheduleTestAlarm() }
            } label: {
                Label("1分後にテストアラーム", systemImage: "bell.badge")
            }
            Button(role: .destructive) {
                store.cancelAll()
            } label: {
                Label("すべてキャンセル", systemImage: "xmark.circle")
            }
            Text("設定を変えたら、もう一度「アラームをセット」を押してください（古いアラームは自動で消してからセットし直します）。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 状況

    private var statusSection: some View {
        Section("セット状況") {
            LabeledContent("アラームの許可", value: store.authorizationText)
            LabeledContent("登録済みアラーム", value: "\(store.registeredCount)件")
            LabeledContent("次に鳴る目安", value: store.nextAlarmText)
            if !store.statusMessage.isEmpty {
                Text(store.statusMessage)
                    .font(.footnote)
            }
        }
    }

    // MARK: - ミッション

    private var missionSection: some View {
        Section {
            NavigationLink {
                MissionView(store: store)
            } label: {
                Label("起床ミッションを開く", systemImage: "brain.head.profile")
            }
            Text("アラーム画面の「アプリを開く」からもここに来られます。計算問題3問を解くとチェックアラームが止まります。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 起床記録

    private var wakeLogSection: some View {
        Section("起床の記録") {
            if store.wakeLogs.isEmpty {
                Text("まだ記録がありません。")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.wakeLogs, id: \.self) { date in
                    Text(AlarmStore.dateText(date))
                }
                Button("記録をすべて消す", role: .destructive) {
                    store.clearWakeLogs()
                }
            }
        }
    }

    // MARK: - 注意書き

    private var noteSection: some View {
        Section("このアプリについて") {
            Text("AlarmKitを使っているので、アプリを閉じていても、YouTubeを前面で見ていても、マナーモードでも鳴ります。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("音量はiPhoneの着信音量に従います（だんだん大きくすることはできません）。時刻の読み上げは、起床ミッション画面を開いた時にできます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
