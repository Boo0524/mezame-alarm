// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "MezameAlarm",
    platforms: [
        .iOS("26.0")
    ],
    products: [
        .iOSApplication(
            name: "MezameAlarm",
            targets: ["AppModule"],
            // 仮のBundle Identifierです。Xcodeで自分のTeamを選んだとき、
            // 衝突するようなら自分のものに変更してください（例: com.あなたの名前.mezamealarm）。
            bundleIdentifier: "com.example.mezamealarm",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .clock),
            accentColor: .presetColor(.orange),
            supportedDeviceFamilies: [
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait
            ],
            additionalInfoPlistContentFilePath: "Info.plist"
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "Sources/AppModule"
        )
    ]
)
