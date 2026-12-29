import AVFoundation
import SwiftUI

/// 現在時刻の読み上げ担当。
@MainActor
final class SpeechHelper: ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()

    func speakCurrentTime() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: Date())
        speak("\(components.hour ?? 0)時\(components.minute ?? 0)分です。起きる時間です。")
    }

    func speak(_ text: String) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        utterance.rate = 0.5
        synthesizer.speak(utterance)
    }
}

enum MissionKind: CaseIterable {
    case calc      // 計算
    case stroop    // 色と文字
    case sequence  // 数字を順番にタップ
    case spot      // 仲間はずれ探し

    var title: String {
        switch self {
        case .calc: return "計算"
        case .stroop: return "色と文字"
        case .sequence: return "数字タップ"
        case .spot: return "仲間はずれ探し"
        }
    }
}

/// 起床ミッション画面。ランダムなゲーム3ステージをクリアすると完了し、二度寝チェックが止まる。
struct MissionView: View {
    @ObservedObject var store: AlarmStore
    @StateObject private var speech = SpeechHelper()

    @State private var kinds: [MissionKind] = []
    @State private var stageIndex: Int = 0
    @State private var isCompleted: Bool = false
    @State private var feedback: String = ""

    // 計算
    @State private var calcText: String = ""
    @State private var calcAnswer: Int = 0
    @State private var input: String = ""
    @FocusState private var isInputFocused: Bool

    // 色と文字
    private let colorNames: [(name: String, color: Color)] = [
        ("あか", .red), ("あお", .blue), ("みどり", .green), ("きいろ", .yellow), ("むらさき", .purple)
    ]
    @State private var stroopWordIndex: Int = 0
    @State private var stroopInkIndex: Int = 0
    @State private var stroopChoices: [Int] = []

    // 数字タップ
    @State private var tapNumbers: [Int] = []
    @State private var tapNext: Int = 1

    // 仲間はずれ探し
    @State private var spotEmojis: [String] = []
    @State private var spotOddIndex: Int = 0

    init(store: AlarmStore) {
        self.store = store
    }

    var body: some View {
        Form {
            Section {
                Button {
                    speech.speakCurrentTime()
                } label: {
                    Label("今の時刻を読み上げる", systemImage: "speaker.wave.2.fill")
                }
                Text("ランダムなゲームを3ステージクリアすると、二度寝チェックアラーム（+5分・+15分）が止まります。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if isCompleted {
                Section {
                    Label("起床ミッション完了！", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("チェックアラームは止めました。起床記録にも残しています。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("もう一度ミッションをやる") { restart() }
                }
            } else if stageIndex < kinds.count {
                Section("ステージ \(stageIndex + 1) / \(kinds.count)：\(kinds[stageIndex].title)") {
                    stageContent(kinds[stageIndex])
                    if !feedback.isEmpty {
                        Text(feedback).foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("起床ミッション")
        .onAppear {
            if kinds.isEmpty { restart() }
        }
    }

    @ViewBuilder
    private func stageContent(_ kind: MissionKind) -> some View {
        switch kind {
        case .calc:
            Text(calcText).font(.largeTitle).fontWeight(.bold)
            TextField("答え", text: $input)
                .keyboardType(.numberPad)
                .focused($isInputFocused)
                .font(.title2)
            Button("答える") { submitCalc() }
                .disabled(input.isEmpty)
        case .stroop:
            Text("文字の「色」を選んでください（意味じゃないよ）")
                .font(.footnote).foregroundStyle(.secondary)
            Text(colorNames[stroopWordIndex].name)
                .font(.system(size: 64, weight: .bold))
                .foregroundStyle(colorNames[stroopInkIndex].color)
                .frame(maxWidth: .infinity)
            HStack(spacing: 10) {
                ForEach(stroopChoices, id: \.self) { index in
                    Button(colorNames[index].name) { submitStroop(index) }
                        .buttonStyle(.borderedProminent)
                        .tint(.gray)
                }
            }
        case .sequence:
            Text("1から順番にタップ（次は \(tapNext)）")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(tapNumbers, id: \.self) { number in
                    Button("\(number)") { submitTap(number) }
                        .font(.title).fontWeight(.bold)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(number < tapNext ? Color.green.opacity(0.35) : Color.orange.opacity(0.25))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .disabled(number < tapNext)
                }
            }
        case .spot:
            Text("1つだけ違う絵文字をタップ")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(Array(spotEmojis.enumerated()), id: \.offset) { index, emoji in
                    Button(emoji) { submitSpot(index) }
                        .font(.system(size: 40))
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(Color.gray.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    // MARK: - 進行

    private func restart() {
        kinds = (0..<3).map { _ in MissionKind.allCases.randomElement() ?? .calc }
        stageIndex = 0
        isCompleted = false
        feedback = ""
        setupStage()
    }

    private func setupStage() {
        input = ""
        feedback = ""
        guard stageIndex < kinds.count else { return }
        switch kinds[stageIndex] {
        case .calc:
            switch Int.random(in: 0...2) {
            case 0:
                let a = Int.random(in: 12...89); let b = Int.random(in: 12...89)
                calcText = "\(a) + \(b) = ?"; calcAnswer = a + b
            case 1:
                let a = Int.random(in: 30...99); let b = Int.random(in: 11...29)
                calcText = "\(a) - \(b) = ?"; calcAnswer = a - b
            default:
                let a = Int.random(in: 3...9); let b = Int.random(in: 3...9)
                calcText = "\(a) × \(b) = ?"; calcAnswer = a * b
            }
            isInputFocused = true
        case .stroop:
            stroopWordIndex = Int.random(in: 0..<colorNames.count)
            repeat {
                stroopInkIndex = Int.random(in: 0..<colorNames.count)
            } while stroopInkIndex == stroopWordIndex
            var choices: Set<Int> = [stroopInkIndex, stroopWordIndex]
            while choices.count < 4 {
                choices.insert(Int.random(in: 0..<colorNames.count))
            }
            stroopChoices = Array(choices).shuffled()
            isInputFocused = false
        case .sequence:
            tapNumbers = Array(1...9).shuffled()
            tapNext = 1
            isInputFocused = false
        case .spot:
            let pairs: [(String, String)] = [
                ("😀", "😃"), ("🐶", "🐺"), ("🍎", "🍏"), ("⭐️", "🌟"),
                ("🐱", "🐯"), ("🌸", "🌺"), ("🚗", "🚙"), ("⚽️", "🏐")
            ]
            let pair = pairs.randomElement() ?? ("😀", "😃")
            spotOddIndex = Int.random(in: 0..<9)
            spotEmojis = (0..<9).map { $0 == spotOddIndex ? pair.1 : pair.0 }
            isInputFocused = false
        }
    }

    private func advance() {
        stageIndex += 1
        if stageIndex >= kinds.count {
            isCompleted = true
            isInputFocused = false
            store.completeMission()
            speech.speak("おはようございます。起床ミッション完了です。")
        } else {
            setupStage()
        }
    }

    private func submitCalc() {
        if Int(input) == calcAnswer {
            advance()
        } else {
            feedback = "違います。もう一度。"
            input = ""
        }
    }

    private func submitStroop(_ index: Int) {
        if index == stroopInkIndex {
            advance()
        } else {
            feedback = "それは文字の意味。色の方だよ。"
            setupStage()
        }
    }

    private func submitTap(_ number: Int) {
        if number == tapNext {
            tapNext += 1
            feedback = ""
            if tapNext > 9 { advance() }
        } else {
            feedback = "次は \(tapNext) だよ。"
        }
    }

    private func submitSpot(_ index: Int) {
        if index == spotOddIndex {
            advance()
        } else {
            feedback = "それは同じやつ。よく見て。"
        }
    }
}
