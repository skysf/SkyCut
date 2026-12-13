import Foundation
import SrtFlowMCPKit

// MARK: - AI 工具的进与出
//
// 管什么：把 AI 传来的参数读成类型（读错了给一句 AI 看得懂的话）、把结果写成 MCP 的
// CallToolResult、「需要用户点头」的那种结果长什么样。
// 不管什么：哪个工具做什么（AI*Tools.swift）、分派和会话（AIToolRouter / AISession）。
//
// 参数读得**宽一点**：模型偶尔把数字写成 "3.5"、把布尔写成 "true"，照收；
// 但类型真不对（给了个数组）就报错，别悄悄当成没传。

/// 工具没做成，原因写给 AI 看（英文，AI 会用用户的语言转述）。
struct AIToolError: Error {
    let message: String
    let details: [String: JSONValue]
    init(_ message: String, details: [String: JSONValue] = [:]) {
        self.message = message
        self.details = details
    }

    /// 保留旧错误的纯文字合同；新校验 / 素材状态错误用结构化 payload，MCP 客户端可直接据此改参数或重试。
    var result: JSONValue { result(guide: nil) }

    /// 回给 AI 的报错指到那个工具的说明书（方案 3.3：只在路由 catch AIToolError 那一处传 `guide`，约 430 处抛出的地方一个都不改）。
    /// 纯文字的接在句末，结构化的多一个 `guide` 字段。
    func result(guide tool: MCPToolName?) -> JSONValue {
        let pointer = tool.map { "skycut_guide topic=\($0.rawValue)" }
        guard !details.isEmpty else {
            return MCPBridge.textResult(pointer.map { message + " Guide: " + $0 + "." } ?? message, isError: true)
        }
        var payload = details
        payload["error"] = .string(message)
        payload["changed"] = false
        if let pointer { payload["guide"] = .string(pointer) }
        return MCPBridge.textResult(JSONValue.object(payload).encodedString(), isError: true)
    }
}

struct AIToolArguments {
    let raw: JSONValue

    init(_ raw: JSONValue) { self.raw = raw }

    /// What was passed besides these: for a call that goes alone.
    func others(than known: Set<String>) -> [String] {
        (raw.objectValue ?? [:]).keys.filter { !known.contains($0) && has($0) }.sorted()
    }

    func has(_ key: String) -> Bool {
        guard let value = raw[key] else { return false }
        return !value.isNull
    }

    func string(_ key: String) throws -> String? {
        guard let value = raw[key], !value.isNull else { return nil }
        switch value {
        case .string(let text): return text
        // Int(exactly:): a whole number beyond Int (1e20) stays "1e+20" instead of trapping; every other value reads as before.
        case .number(let number): return Int(exactly: number).map(String.init) ?? String(number)
        default: throw AIToolError("\(key) must be a string.")
        }
    }

    func requiredString(_ key: String) throws -> String {
        guard let text = try string(key), !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw AIToolError("\(key) is required.")
        }
        return text
    }

    func double(_ key: String) throws -> Double? {
        guard let value = raw[key], !value.isNull else { return nil }
        switch value {
        case .number(let number) where number.isFinite: return number
        case .string(let text):
            if let number = Double(text.trimmingCharacters(in: .whitespaces)), number.isFinite { return number }
        default: break
        }
        throw AIToolError("\(key) must be a number.")
    }

    func requiredDouble(_ key: String) throws -> Double {
        guard let number = try double(key) else { throw AIToolError("\(key) is required.") }
        return number
    }

    func int(_ key: String) throws -> Int? {
        guard let number = try double(key) else { return nil }
        guard number.rounded() == number, abs(number) < 1e9 else { throw AIToolError("\(key) must be a whole number.") }
        return Int(number)
    }

    func bool(_ key: String) throws -> Bool? {
        guard let value = raw[key], !value.isNull else { return nil }
        // Read like the router reads it (JSONValue.flagValue): a time bound must agree with the tool on `relative`.
        guard let flag = value.flagValue else { throw AIToolError("\(key) must be true or false.") }
        return flag
    }

    func array(_ key: String) throws -> [JSONValue]? {
        guard let value = raw[key], !value.isNull else { return nil }
        guard case .array(let items) = value else { throw AIToolError("\(key) must be a list.") }
        return items
    }

    func stringArray(_ key: String) throws -> [String]? {
        try array(key).map { items in
            try items.map { item in
                guard let text = item.stringValue else { throw AIToolError("Every entry of \(key) must be a string.") }
                return text
            }
        }
    }

    /// 取值并确认它在给定的几个选项里（大小写不敏感，回的是表里的写法）。
    func choice(_ key: String, from options: [String]) throws -> String? {
        guard let text = try string(key) else { return nil }
        if let match = options.first(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) { return match }
        throw AIToolError("\(key) must be one of: \(options.joined(separator: ", ")).")
    }
}

/// 一个工具的结果。
struct AIToolResult {
    var payload: JSONValue
    var isError = false
    /// 工程被改了（算进这一轮的改动数）。
    var changedProject = false
    /// 跟在文字后面回给客户端的图（JPEG，「看」用）。能看图的模型直接看它；看不了的读文字那一半。
    var images: [Data] = []
    /// open_project / new_project / close_project 开 / 建 / 关的那个工程的身份章：路由回给小程序，它据此记这个会话的一组工程。
    var stamp: MCPBridge.ProjectStamp?

    static func ok(_ payload: JSONValue, changed: Bool = false) -> AIToolResult {
        AIToolResult(payload: payload, changedProject: changed)
    }

    /// 要用户点头才能继续的事（删文件进废纸篓、读点名文件夹以外的文件）。AI 必须把问题转述给用户，用户同意之后带着令牌
    /// 再调一次。令牌有效多久写在 valid_for_minutes；这次带来的令牌为什么没收写在 confirm_token_refused（规矩在 AIConfirmations）。
    static func needsConfirmation(question: String, token: String, validMinutes: Int, refused: String? = nil) -> AIToolResult {
        var payload: [String: JSONValue] = [
            "status": "needs_confirmation",
            "question": .string(question),
            "confirm_token": .string(token),
            "valid_for_minutes": .number(Double(validMinutes)),
            "next_step": .string("Ask the user this question in their conversation language, translating permission labels using get_settings when relevant. Only if they agree, call the same tool again with the same arguments plus this "
                + "confirm_token. It is good for one call within valid_for_minutes; asking again before the user answers returns the "
                + "same code. Never guess or reuse a token.")
        ]
        if let refused { payload["confirm_token_refused"] = .string(refused) }
        return .ok(.object(payload))
    }

    /// MCP 的 CallToolResult：结果写成一段 JSON 文字（所有客户端都认文字），有图的话图跟在后面。
    var json: JSONValue {
        guard !images.isEmpty else { return MCPBridge.textResult(payload.encodedString(), isError: isError) }
        var content: [JSONValue] = [["type": "text", "text": .string(payload.encodedString())]]
        for image in images {
            content.append(["type": "image", "data": .string(image.base64EncodedString()), "mimeType": "image/jpeg"])
        }
        return ["content": .array(content), "isError": .bool(isError)]
    }
}

// MARK: - 时间、路径的写法

enum AIFormat {
    /// 秒数保留三位小数：够精确到帧，又不让 0.30000000000000004 这种噪声出现在结果里。
    static func seconds(_ value: Double) -> JSONValue {
        .number((value * 1000).rounded() / 1000)
    }

    /// 把 AI 给的路径变成 URL：`~` 展开；相对路径按「打开的文件夹」解析。
    static func url(fromPath path: String, relativeTo base: URL?) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded).standardizedFileURL }
        let root = base ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return root.appendingPathComponent(expanded).standardizedFileURL
    }

    /// 给 AI 看的路径：在文件夹里就写相对路径（短，也是 add_clips 收的写法），否则写全路径。
    static func path(_ url: URL, relativeTo base: URL?) -> String {
        let full = url.standardizedFileURL.path
        guard let base else { return full }
        let root = base.standardizedFileURL.path
        guard full.hasPrefix(root + "/") else { return full }
        return String(full.dropFirst(root.count + 1))
    }
}
