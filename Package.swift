// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SrtFlow",
    defaultLocalization: "en",
    platforms: [
        // 录屏用 ScreenCaptureKit，最低系统提升到 macOS 15。
        // 写字符串 "15.0" 而不是 .v15：PackageDescription 5.9 还没有 .v15 枚举，
        // 用它会把包描述连带升到 tools 6.0，白白扩大编译迁移面。
        .macOS("15.0")
    ],
    products: [
        .library(name: "SrtFlowCore", targets: ["SrtFlowCore"]),
        // 产品名是 SkyCut，代码名沿用 SrtFlow：打包脚本把这个可执行文件改名成 SkyCut.app/Contents/MacOS/SkyCut
        //（docs/architecture/product-name.md）。
        .executable(name: "SrtFlow", targets: ["SrtFlow"]),
        // 给 AI 客户端（Claude、Codex……）启动的 MCP 小程序，打包时放进
        // SkyCut.app/Contents/Helpers/。它只传话，活都在 App 里做
        //（docs/architecture/ai-control-mcp.md）。
        .executable(name: "skycut-mcp", targets: ["SrtFlowMCP"]),
        // Renders a motion web page (AI-written or a template) into a transparent movie, outside SkyCut's own process,
        // with the network / file / time locks. Packaged into SkyCut.app/Contents/Helpers/ like skycut-mcp
        // (docs/architecture/web-motion-renderer.md).
        .executable(name: "skycut-web-motion", targets: ["SrtFlowWebMotion"])
    ],
    targets: [
        .target(name: "SrtFlowCore"),
        // MCP 的消息格式、工具清单、和 App 之间的本机通道。小程序和 App 两边都用它，
        // 所以工具清单只有这一份。只依赖 Foundation。
        .target(name: "SrtFlowMCPKit"),
        // 本机配音用的 Kokoro-82M（CoreML）：注音、推理外壳，从 speech-swift（Apache 2.0）搬来改过，
        // 署名见 Sources/SrtFlow/Resources/THIRD-PARTY-NOTICES.md（随 App 分发）。只依赖系统框架；模型本身不在包里，App 从我们的 R2 下载
        //（docs/plans/2026-09-27-mcp.md 第 44、48、51 条）。
        .target(name: "SrtFlowKokoro"),
        // What SkyCut and the web-motion helper say to each other (request, result, events) and the pure rules both
        // sides use (validation, pixel math, alpha calibration, memory policy). Foundation + CryptoKit only.
        .target(name: "SrtFlowWebMotionKit"),
        // What a round of edits changed, checked from the timeline (docs/plans/2026-12-17-edit-receipt.md): snapshots, runs and
        // in-order matching, pairs, heard words, cuts and the receipt; a code shot's moments, recipes and methods
        // (docs/plans/2026-12-18-code-shots.md). Foundation only and no dependencies, fed plain values by the App's and the
        // helper's adapters, so a Windows build can use it (checks/shared-module-imports.sh pins both).
        .target(name: "SrtFlowShared"),
        .executableTarget(
            name: "SrtFlow",
            dependencies: ["SrtFlowCore", "SrtFlowMCPKit", "SrtFlowKokoro", "SrtFlowWebMotionKit", "SrtFlowShared"],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "SrtFlowMCP",
            dependencies: ["SrtFlowMCPKit"]
        ),
        // The helper validates moments, recipes and methods with the App's own rules (SrtFlowShared, Foundation only;
        // docs/plans/2026-12-18-code-shots.md section 10).
        .executableTarget(
            name: "SrtFlowWebMotion",
            dependencies: ["SrtFlowWebMotionKit", "SrtFlowShared"]
        ),
        .executableTarget(
            name: "SrtFlowCoreChecks",
            dependencies: ["SrtFlowCore"]
        ),
        .executableTarget(
            name: "SrtFlowSharedChecks",
            dependencies: ["SrtFlowShared"]
        )
    ]
)
