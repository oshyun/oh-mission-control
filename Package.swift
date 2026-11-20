// swift-tools-version:5.10
import Foundation
import PackageDescription

// CommandLineTools(macOS 27.2 SDK)의 SwiftUI는 @State/@Binding을 매크로로 선언하지만
// SwiftUIMacros 플러그인을 포함하지 않는다. Tools/macros-plugin/build.sh가 만든
// 플러그인 dylib를 -external-plugin-path 검색 경로에 올려 매크로 확장을 가능하게 한다.
// 절대 경로 하드코딩은 금지 — 다른 체크아웃 경로에서 빌드가 깨진다(#filePath 기준 계산).
let projectRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let macrosPluginPath = projectRoot + "/.build/macros-plugin"

let package = Package(
    name: "oh-mission-control",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "oh-mission-control",
            path: "Sources/oh-mission-control",
            swiftSettings: [
                .unsafeFlags([
                    "-external-plugin-path",
                    "\(macrosPluginPath)#/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server",
                ])
            ]
        )
    ]
)
