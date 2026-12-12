import Foundation

// MARK: - `GET /me` 的回答，和它怎么存
//
// 管什么：/me 回来的 JSON 长什么样、怎么读（读得宽：认不出的字段不管、少了可选的不算错、日期带不带毫秒都认、
// 网址读不成就当没有）；存下来的一次回答（SkyStudioStoredAnswer：回答 + 拿到的那一刻的本机时间）。
// 合同以 Sky Studio 仓库的 docs/agents/skycut-api.md「GET /me」为准。
// 不管什么：这份回答此刻还算不算数、能用什么（SkyCutLicense）；去问（SkyStudioAPI）。

struct SkyStudioMe: Codable, Equatable, Sendable {
    struct Account: Codable, Equatable, Sendable {
        var id: String
        var email: String?
    }

    struct Credits: Codable, Equatable, Sendable {
        var balance: Double
    }

    struct Features: Codable, Equatable, Sendable {
        var watermark: Bool
        /// Sky Studio's editing styles (and later craft cards) for SkyCut (2026-11-19, SS5 plan 2 "Entitlement"): free false,
        /// trial and pro true, overridable per account. Missing (an older server) = false.
        var recipes: Bool?
        /// `mcp`, as Sky Studio sent it: nothing in this SkyCut reads it (every plan runs every AI tool, 2026-12-11), so an answer
        /// with it, with it false or without it gives the same licence. It is only kept in the stored answer, written as sent or
        /// `true` when missing: a SkyCut from before 2026-12-11 with the same identity needs it to read that answer offline.
        var mcp: Bool?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(watermark, forKey: .watermark)
            try container.encodeIfPresent(recipes, forKey: .recipes)
            try container.encode(mcp ?? true, forKey: .mcp)
        }
    }

    /// 账号的 Mac 占位信息，仅作说明；缺字段不能影响既有授权的读取。
    struct Machines: Codable, Equatable, Sendable {
        var limit: Int?
        var used: Int?
        var windowDays: Int?
        var currentAllowed: Bool?
    }

    /// `skycut` 那一块：这个账号的 SkyCut 授权。规则全在服务器，这里只照着读。
    struct License: Codable, Equatable, Sendable {
        /// `free` / `trial` / `pro`；认不出的也留着原样（显示用，能用什么只看 `features`）。
        var plan: String
        var trialStartedAt: Date?
        var trialEndsAt: Date?
        /// 没给体验的原因：`machine_used`（这台 Mac 已经给别的账号体验过）。
        var trialUnavailable: String?
        var paidUntil: Date?
        var features: Features
        /// 不问服务器能照这份回答用到什么时候（服务器的钟）。
        var validUntil: Date
        var minVersion: String?
        /// 同时开着的任务最多几个（图片、视频、upscale 这些共用的池，现在 3）。
        var maxRunningJobs: Int?
        /// 声音类任务（读稿、克隆、建 MiniMax 版、设计、变声、音效）单独一个池最多几个（声音上线后 8）；
        /// 没给 = 服务器还没上这个池，声音任务也算进上面那个共用的池（SkyCut 声音方案 8.2）。
        var maxRunningAudioJobs: Int?
        var rechargeUrl: String?
        /// 自助购买合同 v1 的说明字段，全都可选；不能据此开启功能。
        var accountPlan: String?
        /// `subscription` / `one_time` / `manual`；未知值原样保留，只作说明。
        var proSource: String?
        var upgradeUrl: String?
        var manageMachinesUrl: String?
        var planReason: String?
        var planMessage: String?
        var autoRenews: Bool?
        var graceUntil: Date?
        var machines: Machines?
    }

    var account: Account
    var credits: Credits
    var skycut: License
    var serverTime: Date
}

extension SkyStudioMe.License {
    var rechargeURL: URL? { SkyStudioLinks.webURL(rechargeUrl) }
    var upgradeURL: URL? { SkyStudioLinks.webURL(upgradeUrl) }
    var manageMachinesURL: URL? { SkyStudioLinks.webURL(manageMachinesUrl) }
}

/// 存下来的一次 /me：断网时照它用到 `validUntil`（SkyCutLicense 换算成本机时间）。
struct SkyStudioStoredAnswer: Codable, Equatable, Sendable {
    var me: SkyStudioMe
    /// 拿到回答那一刻的本机时间。
    var receivedAt: Date

    /// 把服务器的时间换成本机时间：拿到回答时服务器是 `serverTime`、本机是 `receivedAt`，差多少就挪多少。
    func local(_ serverDate: Date) -> Date {
        receivedAt.addingTimeInterval(serverDate.timeIntervalSince(me.serverTime))
    }
}

/// SkyCut 用到的 Sky Studio 的几个地址。
enum SkyStudioLinks {
    /// /me 没有可用购买地址时，照旧联系这个邮箱；没有 Key 的人也用它。
    /// 邮箱写在 App 里，换邮箱要发新版；不拼接或硬编码尚未上线的购买页。
    static let supportEmail = "support@skystudioai.com"

    /// 网站上建 Key 的那个窗口（Sky Studio 右上角头像 → SkyCut）：设置里「去 Sky Studio 建 Key」直接打开它。
    /// 没有 Key 的人问不到 /me，所以写在 App 里；2026-10-28 和 Sky Studio 那边定的，这个网址不改，换了要发新版。
    static let keysPage = URL(string: "https://skystudioai.com/app?skycut=1")!

    /// 服务器给的网址：只认 https（本机的假服务器自检时给 http://127.0.0.1 也认），读不成就当没有。
    static func webURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), let scheme = url.scheme?.lowercased(), url.host != nil else { return nil }
        if scheme == "https" { return url }
        if scheme == "http", let host = url.host, SkyStudioAPI.isLoopback(host) { return url }
        return nil
    }
}

/// 读 / 写 Sky Studio 的 JSON：键是 snake_case，日期是 ISO 8601（带不带毫秒都认：JS 的 `toISOString()` 带毫秒，
/// Foundation 自带的 `.iso8601` 不认毫秒，直接用它的话这样的回答整份读不出来）。
enum SkyStudioJSON {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date: \(text)")
            }
            return date
        }
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatter(fractional: true).string(from: date))
        }
        return encoder
    }

    static func parseDate(_ text: String) -> Date? {
        formatter(fractional: true).date(from: text) ?? formatter(fractional: false).date(from: text)
    }

    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter
    }
}
