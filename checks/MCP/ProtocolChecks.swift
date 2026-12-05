import Foundation
import SrtFlowMCPKit

// 小程序（srtflow-mcp）说的 MCP 对不对：真的把它当子进程起起来，从 stdin 喂消息、读 stdout，
// 旁边起一个假 App 在临时 socket 上听，看工具调用有没有原样转过去、回答有没有原样回来。
// 两代客户端都要验：老的先 initialize，新的（2026-07-28）每个请求自带 _meta 版本。

/// 「看」回的图有几百 KB：通道一行就是一条消息，大图要原样穿过去（socket 一次只读 64KB，小程序的 stdout 一行写完）。
let bigPicture = Data((0..<450_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).base64EncodedString()

/// 假 App：收到什么工具就回「echo:工具名」（look 另外带一张大图），并记下每次调用报的客户端名字。
final class FakeApp: @unchecked Sendable {
    let path: String
    private let lock = NSLock()
    private var seen: [MCPBridge.Request] = []

    init() throws {
        path = NSTemporaryDirectory() + "srtflow-mcp-check-\(UUID().uuidString.prefix(8)).sock"
        let fd = try MCPUnixSocket.listen(path: path)
        Thread { [weak self] in
            while let client = MCPUnixSocket.accept(fd) {
                guard let line = try? MCPUnixSocket.readLine(client),
                      let request = try? JSONDecoder().decode(MCPBridge.Request.self, from: line) else {
                    close(client)
                    continue
                }
                self?.record(request)
                var result = MCPBridge.textResult("echo:\(request.tool)")
                if request.tool == "look" {
                    result = ["content": [["type": "text", "text": "looked"],
                                          ["type": "image", "data": .string(bigPicture), "mimeType": "image/jpeg"]],
                              "isError": false]
                }
                let response = MCPBridge.Response(id: request.id, result: result)
                if let data = try? JSONEncoder().encode(response) { try? MCPUnixSocket.writeLine(client, data) }
                close(client)
            }
        }.start()
    }

    private func record(_ request: MCPBridge.Request) {
        lock.lock()
        seen.append(request)
        lock.unlock()
    }

    var requests: [MCPBridge.Request] {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }
}

/// 起一次小程序，喂这几行，读回所有回答（按行）。原始文本也一并返回（验 id 的写法）。
/// `providers`：这一次「配好了哪些生成提供方」（小程序读的那个小文件，环境变量指到临时文件；默认一个都没配 —— 不受本机真实的设置影响）。
/// `environment`：再加几个环境变量（App 卡住的自检把「多久探一次」调短）。
func talkToHelper(
    _ lines: [String], socket: String, providers: Set<MCPProvider> = [], environment extra: [String: String] = [:]
) -> (messages: [JSONValue], raw: String) {
    guard let helper = ProcessInfo.processInfo.environment["SRTFLOW_MCP_HELPER"] else {
        check(false, "SRTFLOW_MCP_HELPER is not set (scripts/check-mcp.sh sets it)")
        return ([], "")
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: helper)
    var environment = ProcessInfo.processInfo.environment
    environment["SRTFLOW_MCP_SOCKET"] = socket
    environment["SRTFLOW_MCP_NO_LAUNCH"] = "1"
    let marker = FileManager.default.temporaryDirectory.appendingPathComponent("srtflow-mcp-providers-\(getpid())-\(UUID().uuidString).json")
    if !providers.isEmpty { _ = try? MCPProviderMarker.write(providers, to: marker) }
    environment["SRTFLOW_MCP_PROVIDERS"] = marker.path
    environment.merge(extra) { _, new in new }
    defer { try? FileManager.default.removeItem(at: marker) }
    process.environment = environment
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    do {
        try process.run()
    } catch {
        check(false, "could not start the helper: \(error)")
        return ([], "")
    }
    input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
    try? input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let raw = String(data: data, encoding: .utf8) ?? ""
    let messages = raw.split(separator: "\n").compactMap { try? JSONValue.decode(Data($0.utf8)) }
    return (messages, raw)
}

func reply(_ messages: [JSONValue], id: JSONValue) -> JSONValue? {
    messages.first { $0["id"] == id }
}

func runProtocolChecks() {
    runRelaunchNoteChecks()
    let app: FakeApp
    do { app = try FakeApp() } catch {
        check(false, "fake app could not listen: \(error)")
        return
    }
    let legacy = [
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check-client","version":"1"}}}"#,
        #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
        #"{"jsonrpc":"2.0","id":"abc","method":"tools/call","params":{"name":"get_status","arguments":{}}}"#,
        #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"no_such_tool","arguments":{}}}"#,
        #"{"jsonrpc":"2.0","id":5,"method":"no/such/method"}"#,
        #"not json"#,
        #"{"jsonrpc":"2.0","id":7,"method":"ping"}"#
    ]
    let (messages, raw) = talkToHelper(legacy, socket: app.path)

    // 1. 握手：照回客户端要的版本、带服务名和总说明。
    let initialize = reply(messages, id: 1)?["result"]
    checkEqual(initialize?["protocolVersion"]?.stringValue, "2025-06-18", "initialize echoes a known legacy version")
    checkEqual(initialize?["serverInfo"]?["name"]?.stringValue, "skycut", "serverInfo.name")
    check(initialize?["capabilities"]?["tools"] != nil, "initialize advertises tools")
    check((initialize?["instructions"]?.stringValue ?? "").contains("get_timeline"), "instructions mention the workflow")
    // 方案第 31 条：AI 用 SrtFlow 的工具看、听、改画面，不拿用户电脑上的 ffmpeg 改素材、不从网上下载素材。
    let instructions = initialize?["instructions"]?.stringValue ?? ""
    check(instructions.contains("look") && instructions.contains("listen"), "instructions point the AI at look and listen")
    check(instructions.contains("ffmpeg") && instructions.contains("do not download media"),
          "instructions forbid outside tools and downloads for media")
    // 配乐从 SrtFlow 的音乐库找（方案第 14 条）；署名句在导出那一刻用得上，写在 export_video 的说明里（下面第 2 节查）。
    check(instructions.contains("find_audio"), "instructions send the AI to the music library")
    // 2026-11-10 起按任务分组的目录在说明书地图里（总说明只留入口和主动规矩，方案第八节第 1 条）。
    let map = guideMapText()
    check(map.contains("Files without a project: compress_videos, burn_subtitles, convert_subtitles"),
          "the guide map says compressing and converting files needs no project")
    check(instructions.contains("transcribe") && map.contains("cut_speech") && map.contains("cut_to_beat"),
          "the instructions and the map point the AI at the smart cuts (block 3)")
    // 套路由 AI 自己挑（方案第 39 条）：目录里写剪整片之前先读 recipes；「一句话告诉用户按哪套」写在 recipes 的说明里（第 2 节查）。
    check(instructions.contains("Whole video: pick an editing style with recipes first"),
          "instructions send the AI to the recipes before editing a whole video (block 5): it must do this on its own")
    check(map.contains("save_recipe") && map.contains("add_voiceover (narration spoken from text)"),
          "the guide map lists save_recipe and says narration is spoken with add_voiceover")

    // 2. 工具清单：和 MCPToolName 一一对应、顺序一致、每个都有说明和对象型的参数表。
    let tools = reply(messages, id: 2)?["result"]?["tools"]?.arrayValue ?? []
    // 没配任何生成提供方也列出生成工具；Key / 套餐在 App 调用时核对（2026-10-30）。
    checkEqual(tools.compactMap { $0["name"]?.stringValue }, MCPToolName.listed(providers: []).map(\.rawValue), "tools/list order and names")
    check(tools.contains { $0["name"]?.stringValue == "generate_media" }, "no provider configured: generate_media is discoverable")
    for tool in tools {
        let name = tool["name"]?.stringValue ?? "?"
        check(!(tool["description"]?.stringValue ?? "").isEmpty, "\(name) has a description")
        checkEqual(tool["inputSchema"]?["type"]?.stringValue, "object", "\(name) input schema is an object")
        let properties = tool["inputSchema"]?["properties"]?.objectValue ?? [:]
        for required in tool["inputSchema"]?["required"]?.arrayValue ?? [] {
            check(properties[required.stringValue ?? ""] != nil, "\(name): required \(required) is a property")
        }
    }
    // 从总说明挪进工具说明的两条（总说明是目录，docs/architecture/ai-control-mcp.md 第一节第 6 条）。
    func servedDescription(_ name: String) -> String {
        tools.first { $0["name"]?.stringValue == name }?["description"]?.stringValue ?? ""
    }
    check(servedDescription("export_video").contains("music_credits"), "export_video asks the AI to pass on the music credits")
    check(servedDescription("recipes").contains("which one you follow"), "recipes asks the AI to tell the user which style it follows")
    // 字幕默认单行（2026-10-16 用户定）：AI 只在用户要两行时传 max_lines=2。
    check(servedDescription("generate_subtitles").contains("max_lines=2 only when the user wants"),
          "generate_subtitles says subtitles are one line unless the user wants two (max_lines)")
    // 裁切的语义是故意和拖把手不同的（AI 给绝对值：时间线上的开头不动、结尾动），2026-10-16 之前只写在代码注释里，测试员试了才知道
    // （docs/bugfixes/2026-10-16-edit-clip-trim-semantics-undocumented.md）。
    check(servedDescription("edit_clip").contains("timeline start stays"), "edit_clip says a trim keeps the clip's timeline start and moves its end")
    // 不按个数卡（2026-09-28 用户拍板，方案第 33 条），卡说明的总长度：上限和量法只有 CatalogBudget 一份（迁移完收到 100,000，来历写在那里）；
    // 超了先把说明挪进说明书、或者并掉长得像的工具，不再为说明文字抬上限。
    // 量的是**每个提供方都配好**时小程序真发出去的全清单（最长的那种情况），不是某个用户此刻看到的。
    let fullList = talkToHelper([#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#], socket: app.path, providers: Set(MCPProvider.allCases))
    let fullTools = reply(fullList.messages, id: 1)?["result"]?["tools"]?.arrayValue ?? []
    checkEqual(fullTools.compactMap { $0["name"]?.stringValue }, MCPToolName.allCases.map(\.rawValue), "the full tools/list order and names")
    let served = catalogSize(.array(fullTools))
    check(served <= catalogBudget, "the served tools/list stays within \(catalogBudget) UTF-16 units; it is \(served)")
    checkEqual(served, catalogSize(MCPToolName.listJSON), "the helper serves exactly the catalog the checks measure")

    // 3. 工具调用原样转给 App，客户端名字是 initialize 里报的那个；字符串 id 原样回。
    checkEqual(reply(messages, id: "abc")?["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue,
               "echo:get_status", "tools/call is forwarded and the app's answer comes back")
    checkEqual(app.requests.first?.client, "check-client", "the legacy client name reaches the app")
    checkEqual(reply(messages, id: 4)?["error"]?["code"]?.intValue, -32602, "unknown tool is invalid params")
    checkEqual(reply(messages, id: 5)?["error"]?["code"]?.intValue, -32601, "unknown method")
    check(messages.contains { $0["error"]?["code"]?.intValue == -32700 }, "a line that is not JSON gets a parse error")
    check(raw.contains(#""id":7"#), "integer ids are written back as integers, not 7.0")
    check(!messages.contains { $0["method"] != nil }, "the helper never writes requests or notifications of its own")
    checkEqual(messages.count, 7, "one answer per request, none for the notification")

    runModernChecks(app)
    runAppMissingCheck()
}

/// 新一代（2026-07-28）：没有握手，每个请求在 _meta 里自带版本和客户端信息。
private func runModernChecks(_ app: FakeApp) {
    let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientInfo":{"name":"modern-client","version":"2"}}"#
    let lines = [
        #"{"jsonrpc":"2.0","id":10,"method":"server/discover","params":{\#(meta)}}"#,
        #"{"jsonrpc":"2.0","id":11,"method":"tools/list","params":{\#(meta)}}"#,
        #"{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{\#(meta),"name":"get_timeline","arguments":{}}}"#,
        #"{"jsonrpc":"2.0","id":13,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"1900-01-01"}}}"#,
        #"{"jsonrpc":"2.0","id":14,"method":"tools/call","params":{\#(meta),"name":"look","arguments":{"time":1}}}"#
    ]
    let (messages, _) = talkToHelper(lines, socket: app.path)
    let discover = reply(messages, id: 10)?["result"]
    let versions = discover?["supportedVersions"]?.arrayValue?.compactMap(\.stringValue) ?? []
    check(versions.contains("2026-07-28") && versions.contains("2025-11-25"), "discover lists both eras")
    checkEqual(discover?["resultType"]?.stringValue, "complete", "discover carries resultType")
    checkEqual(discover?["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"]?.stringValue, "skycut", "discover serverInfo")
    check(discover?["ttlMs"]?.intValue != nil && discover?["cacheScope"]?.stringValue == "private", "discover is cacheable")
    let list = reply(messages, id: 11)?["result"]
    checkEqual(list?["resultType"]?.stringValue, "complete", "modern tools/list carries resultType")
    check(list?["ttlMs"] != nil, "modern tools/list carries ttlMs")
    let call = reply(messages, id: 12)?["result"]
    checkEqual(call?["resultType"]?.stringValue, "complete", "modern tools/call carries resultType")
    check(app.requests.contains { $0.tool == "get_timeline" && $0.client == "modern-client" },
          "the modern client name (from _meta) reaches the app")
    let picture = reply(messages, id: 14)?["result"]?["content"]?.arrayValue?.last
    checkEqual(picture?["type"]?.stringValue, "image", "a picture from the app comes back as MCP image content")
    check(picture?["data"]?.stringValue == bigPicture, "a picture of several hundred KB crosses the channel unchanged")
    let unsupported = reply(messages, id: 13)?["error"]
    checkEqual(unsupported?["code"]?.intValue, -32022, "an unknown version is UnsupportedProtocolVersionError")
    check((unsupported?["data"]?["supported"]?.arrayValue ?? []).contains("2026-07-28"), "the error lists supported versions")
    runSelfNamedDoubaoChecks(app)
}

/// A client that only names itself after Doubao (a script Doubao's agent starts the helper with, 2026-12-04) reaches
/// the app with that name and no host: only Doubao's own MCP worker as the helper's parent attests a connector, and only
/// a host verifies the Doubao Work tile (docs/bugfixes/2026-12-05-doubao-verified-without-its-connector.md).
private func runSelfNamedDoubaoChecks(_ app: FakeApp) {
    for name in ["doubao", "Doubao Work", "豆包"] {
        let line = #"{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientInfo":{"name":"\#(name)","version":"1"}},"name":"get_status","arguments":{}}}"#
        _ = talkToHelper([line], socket: app.path)
        let forwarded = app.requests.last { $0.tool == "get_status" && $0.client == name }
        check(forwarded != nil, "a get_status from a client named \(name) reaches the app")
        check(forwarded?.host == nil, "a client that only names itself \(name) carries no host, so it cannot verify Doubao Work")
    }
}

/// App 没开、又不许拉起来：工具调用要回一句能转述给用户的话（isError），不是协议错误。
private func runAppMissingCheck() {
    let lines = [#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_status","arguments":{}}}"#]
    let (messages, _) = talkToHelper(lines, socket: NSTemporaryDirectory() + "srtflow-mcp-nobody-\(getpid()).sock")
    let result = reply(messages, id: 1)?["result"]
    checkEqual(result?["isError"]?.boolValue, true, "no app: the call fails as a tool error")
    check((result?["content"]?.arrayValue?.first?["text"]?.stringValue ?? "").contains("not running"),
          "no app: the message says SrtFlow is not running")
}

/// 小程序得先把 App 拉起来时，结果最前面加一句（2026-10-03：用户关了窗口 = App 退出，AI 下一次调用拉起来的是空的 Untitled，
/// 它只看到「文件不存在」）。别的内容原样留着、出错的照样是出错。
private func runRelaunchNoteChecks() {
    let plain = MCPBridge.addingNote("note", to: MCPBridge.textResult("result"))
    guard case .object(let object) = plain, case .array(let content)? = object["content"] else {
        check(false, "addingNote 弄坏了结果的结构")
        return
    }
    checkEqual(content.count, 2, "加了一句：两段文字")
    checkEqual(content.first, ["type": "text", "text": "note"], "那一句在最前面")
    checkEqual(content.last, ["type": "text", "text": "result"], "原来的结果原样跟在后面")
    checkEqual(object["isError"], .bool(false), "不是出错的照样不是")
    let failed = MCPBridge.addingNote("note", to: MCPBridge.textResult("boom", isError: true))
    if case .object(let failedObject) = failed { checkEqual(failedObject["isError"], .bool(true), "出错的照样是出错") }
    let image: JSONValue = ["content": [["type": "image", "data": "abc", "mimeType": "image/jpeg"]], "isError": false]
    if case .object(let withImage) = MCPBridge.addingNote("note", to: image), case .array(let items)? = withImage["content"] {
        checkEqual(items.count, 2, "带图的结果：文字一句 + 原来的图")
        checkEqual(items.last, ["type": "image", "data": "abc", "mimeType": "image/jpeg"], "图原样留着")
    } else {
        check(false, "带图的结果加不上那一句")
    }
    check(MCPBridge.relaunchNote.contains("open_folder") && MCPBridge.relaunchNote.contains("open_project"),
          "那一句告诉 AI 要重新 open_folder / open_project")
}

