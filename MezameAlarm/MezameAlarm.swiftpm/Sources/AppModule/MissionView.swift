import AVFoundation
import SwiftUI

/// 計算問題1問分。
struct MissionQuestion: Identifiable {
    let id = UUID()
    let text: String
    let answer: Int

    static func makeSet(count: Int = 3) -> [MissionQuestion] {
        (0..<count).map { _ in makeOne() }
    }

    private static func makeOne() -> MissionQuestion {
        switch Int.random(in: 0...2) {
        case 0:
            let a = Int.random(in: 12...89)
            let b = Int.random(in: 12...89)
            return MissionQuestion(text: "\(a) + \(b) = ?", answer: a + b)
        case 1:
            let a = Int.random(in: 30...99)
            let b = Int.random(in: 11...29)
            return MissionQuestion(text: "\(a) - \(b) = ?", answer: a - b)
        default:
            let a = Int.random(in: 3...9)
            let b = Int.random(in: 3...9)
            return MissionQuestion(text: "\(a) × \(b) = ?", answer: a * b)
        }
    }
}

/// 現在時刻の読み上げ担当。
/// AlarmKitのアラーム音自体は読み上げにできないため、アプリを開いた時にここで読み上げる。
@MainActor
final class SpeechHelper: ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()

    func speakCurrentTime() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        speak("\(hour)時\(minute)分です。起きる時間です。")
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

/// 起床ミッション画面。計算問題3問を解くと完了し、二度寝チェックが止まる。
struct MissionView: View {
    @ObservedObject var store: AlarmStore
    @StateObject private var speech = SpeechHelper()
    @State private var questions: [MissionQuestion] = MissionQuestion.makeSet()
    @State private var currentIndex: Int = 0
    @State private var input: String = ""
    @State private var feedback: String = ""
    @State private var isCompleted: Bool = false
    @FocusState private var isInputFocused: Bool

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
                Text("アラームを止めたら、この画面で計算問題を3問解いてください。解き終わると二度寝チェックアラーム（+5分・+15分）が止まります。")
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
                    Button("もう一度ミッションをやる") {
                        restart()
                    }
                }
            } else if currentIndex < questions.count {
                Section("問題 \(currentIndex + 1) / \(questions.count)") {
                    Text(questions[currentIndex].text)
                        .font(.largeTitle)
                        .fontWeight(.bold)
                    TextField("答え", text: $input)
                        .keyboardType(.numberPad)
                        .focused($isInputFocused)
                        .font(.title2)
                    Button("答える") {
                        submit()
                    }
                    .disabled(input.isEmpty)
                    if !feedback.isEmpty {
                        Text(feedback)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("起床ミッション")
        .onAppear {
            isInputFocused = true
        }
    }

    private func submit() {
        guard currentIndex < questions.count, let value = Int(input) else { return }
        if value == questions[currentIndex].answer {
            feedback = ""
            input = ""
            currentIndex += 1
            if currentIndex >= questions.count {
                isCompleted = true
                isInputFocused = false
                store.completeMission()
                speech.speak("おはようございます。起床ミッション完了です。")
            }
        } else {
            feedback = "違います。もう一度考えてみてください。"
            input = ""
        }
    }

    private func restart() {
        questions = MissionQuestion.makeSet()
        currentIndex = 0
        input = ""
        feedback = ""
        isCompleted = false
        isInputFocused = true
    }
}
