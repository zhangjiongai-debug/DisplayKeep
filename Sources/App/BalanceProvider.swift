import Foundation
import CryptoKit

/// The model vendors whose account balance DisplayKeep can show.
enum BalanceProvider: String, CaseIterable {
    case xai, deepseek, minimax, qwen, glm

    var displayName: String {
        switch self {
        case .xai: return "xAI"
        case .deepseek: return "DeepSeek"
        case .minimax: return "MiniMax"
        case .qwen: return "Qwen（百炼）"
        case .glm: return "GLM（智谱）"
        }
    }

    /// Console page that shows the balance; opened in Chrome when a row is clicked.
    func pageURL(options: BalanceOptions = .current) -> URL {
        switch self {
        case .xai: return URL(string: "https://console.x.ai/")!
        case .deepseek: return URL(string: "https://platform.deepseek.com/usage")!
        case .minimax: return URL(string: "https://platform.minimaxi.com/user-center/payment/balance")!
        case .qwen:
            return options.qwenInternational
                ? URL(string: "https://billing-cost.console.alibabacloud.com/home")!
                : URL(string: "https://usercenter2.aliyun.com/home")!
        case .glm: return URL(string: "https://bigmodel.cn/finance-center/finance/overview")!
        }
    }

    /// Credential fields the user fills in (settings window).
    var fields: [CredentialField] {
        switch self {
        case .xai:
            return [
                CredentialField(key: "managementKey", label: "Management Key", secret: true),
                CredentialField(key: "teamID", label: "Team ID", secret: false),
            ]
        case .deepseek:
            return [CredentialField(key: "apiKey", label: "API Key", secret: true)]
        case .minimax:
            return [CredentialField(key: "apiKey", label: "API Key", secret: true)]
        case .qwen:
            return [
                CredentialField(key: "accessKeyId", label: "AccessKey ID", secret: true),
                CredentialField(key: "accessKeySecret", label: "AccessKey Secret", secret: true),
            ]
        case .glm:
            return [CredentialField(key: "apiKey", label: "API Key", secret: true)]
        }
    }

    var hint: String {
        switch self {
        case .xai:
            return "官方 Management API：需要 Management Key（console.x.ai › Settings 创建，不是推理用的 API Key）和 Team ID。显示剩余额度（USD）= 充值总额 − 本月从预付费额度扣除的用量，与 console.x.ai 的 Credits remaining 一致。"
        case .deepseek:
            return "官方接口 GET /user/balance，填普通 API Key 即可。"
        case .minimax:
            return "接口 GET api.minimaxi.com/account/query_balance，填普通的模型 API Key 即可。显示可用余额（CNY），不含 M Plan 套餐额度。"
        case .qwen:
            return "官方 BSS OpenAPI QueryAccountBalance：填阿里云 AccessKey（建议用只挂 AliyunBSSReadOnlyAccess 的 RAM 用户）。显示的是阿里云账号余额，百炼与之共用。"
        case .glm:
            return "智谱官方没有公开的余额接口。勾选下方选项后会用控制台使用的非官方接口（API Key 鉴权）读取现金余额，接口可能随时变动。"
        }
    }
}

struct CredentialField {
    let key: String
    let label: String
    let secret: Bool
}

/// Non-secret switches that change how a provider is queried.
struct BalanceOptions: Equatable {
    var qwenInternational: Bool
    var glmUnofficialEnabled: Bool

    static var current: BalanceOptions {
        let d = UserDefaults.standard
        return BalanceOptions(
            qwenInternational: d.bool(forKey: "balance.qwen.international"),
            glmUnofficialEnabled: d.bool(forKey: "balance.glm.unofficial")
        )
    }

    static func save(_ options: BalanceOptions) {
        let d = UserDefaults.standard
        d.set(options.qwenInternational, forKey: "balance.qwen.international")
        d.set(options.glmUnofficialEnabled, forKey: "balance.glm.unofficial")
    }
}

struct BalanceAmount: Equatable {
    let currency: String
    let value: String

    var display: String {
        let symbol: String
        switch currency.uppercased() {
        case "CNY": symbol = "¥"
        case "USD": symbol = "$"
        case "JPY": symbol = "JP¥"
        default: symbol = currency.isEmpty ? "" : currency + " "
        }
        if value.hasPrefix("-") { return "-" + symbol + value.dropFirst() }
        return symbol + value
    }
}

struct BalanceResult: Equatable {
    var amounts: [BalanceAmount]
    var note: String?

    var display: String { amounts.map(\.display).joined(separator: " / ") }
}

enum BalanceState: Equatable {
    case notConfigured
    case unsupported
    case loading
    case ok(BalanceResult)
    case failed(String)
}

struct BalanceError: Error, Equatable {
    let message: String
}

/// Request building and response parsing for each vendor. Pure functions, no I/O,
/// so they can be tested with canned JSON (see BalanceSelfTest).
enum BalanceAPI {
    // MARK: Requests

    static func request(
        for provider: BalanceProvider,
        credentials c: [String: String],
        options: BalanceOptions,
        now: Date = Date(),
        nonce: String = UUID().uuidString
    ) throws -> URLRequest {
        func need(_ key: String) throws -> String {
            guard let v = c[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
                throw BalanceError(message: "未配置")
            }
            return v
        }
        func bearer(_ url: String, key: String) throws -> URLRequest {
            var r = URLRequest(url: URL(string: url)!, timeoutInterval: 15)
            r.httpMethod = "GET"
            r.setValue("Bearer \(try need(key))", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Accept")
            return r
        }

        switch provider {
        case .deepseek:
            return try bearer("https://api.deepseek.com/user/balance", key: "apiKey")
        case .xai:
            let team = try need("teamID")
            guard team.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else {
                throw BalanceError(message: "Team ID 格式不对")
            }
            var r = try bearer("https://management-api.x.ai/v1/billing/teams/\(team)/prepaid/balance", key: "managementKey")
            r.timeoutInterval = 15
            return r
        case .minimax:
            var r = try bearer("https://api.minimaxi.com/account/query_balance", key: "apiKey")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return r
        case .glm:
            return try bearer("https://www.bigmodel.cn/api/biz/account/query-customer-account-report", key: "apiKey")
        case .qwen:
            let host = options.qwenInternational ? "business.ap-southeast-1.aliyuncs.com" : "business.aliyuncs.com"
            let query = aliyunSignedQuery(
                accessKeyId: try need("accessKeyId"),
                accessKeySecret: try need("accessKeySecret"),
                timestamp: aliyunTimestamp(now),
                nonce: nonce
            )
            var r = URLRequest(url: URL(string: "https://\(host)/?\(query)")!, timeoutInterval: 15)
            r.httpMethod = "GET"
            return r
        }
    }

    /// xAI invoice preview for the current billing period (usage paid from prepaid credits).
    static func xaiPreviewRequest(credentials c: [String: String]) throws -> URLRequest {
        var r = try request(for: .xai, credentials: c, options: .current)
        let url = r.url!.absoluteString.replacingOccurrences(of: "/prepaid/balance", with: "/postpaid/invoice/preview")
        r.url = URL(string: url)
        return r
    }

    // MARK: Alibaba Cloud RPC signature v1 (HMAC-SHA1)

    static func aliyunTimestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f.string(from: date)
    }

    static func percentEncode(_ s: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
    }

    static func aliyunStringToSign(params: [String: String]) -> (canonical: String, stringToSign: String) {
        let canonical = params.keys.sorted()
            .map { "\(percentEncode($0))=\(percentEncode(params[$0]!))" }
            .joined(separator: "&")
        return (canonical, "GET&\(percentEncode("/"))&\(percentEncode(canonical))")
    }

    static func aliyunSignature(stringToSign: String, accessKeySecret: String) -> String {
        let key = SymmetricKey(data: Data((accessKeySecret + "&").utf8))
        let code = HMAC<Insecure.SHA1>.authenticationCode(for: Data(stringToSign.utf8), using: key)
        return Data(code).base64EncodedString()
    }

    static func aliyunSignedQuery(accessKeyId: String, accessKeySecret: String, timestamp: String, nonce: String) -> String {
        let params: [String: String] = [
            "Action": "QueryAccountBalance",
            "Version": "2017-12-14",
            "Format": "JSON",
            "AccessKeyId": accessKeyId,
            "SignatureMethod": "HMAC-SHA1",
            "SignatureVersion": "1.0",
            "SignatureNonce": nonce,
            "Timestamp": timestamp,
        ]
        let (canonical, toSign) = aliyunStringToSign(params: params)
        let signature = aliyunSignature(stringToSign: toSign, accessKeySecret: accessKeySecret)
        return canonical + "&Signature=" + percentEncode(signature)
    }

    // MARK: Responses

    static func parse(provider: BalanceProvider, data: Data, status: Int) throws -> BalanceResult {
        let json = try? JSONSerialization.jsonObject(with: data)
        let root = json as? [String: Any]

        if !(200..<300).contains(status) {
            throw BalanceError(message: failureMessage(provider: provider, status: status, root: root))
        }
        guard let root else { throw BalanceError(message: "返回内容无法解析") }

        switch provider {
        case .deepseek: return try parseDeepSeek(root)
        case .xai: throw BalanceError(message: "xAI 需要同时读取余额和用量")
        case .minimax: return try parseMiniMax(root)
        case .qwen: return try parseQwen(root)
        case .glm: return try parseGLM(root)
        }
    }

    private static func failureMessage(provider: BalanceProvider, status: Int, root: [String: Any]?) -> String {
        switch status {
        case 401: return "密钥无效或已失效（401）"
        case 403:
            return "无权限（403）"
        case 429: return "请求太频繁（429）"
        default: break
        }
        var detail: String?
        if let err = root?["error"] as? [String: Any] { detail = err["message"] as? String }
        else if let err = root?["error"] as? String { detail = err }
        else if let m = root?["Message"] as? String { detail = m }
        else if let m = root?["message"] as? String { detail = m }
        if let detail, !detail.isEmpty { return "HTTP \(status)：\(String(detail.prefix(80)))" }
        return "HTTP \(status)"
    }

    /// Reads a JSON string or number as a plain decimal string.
    private static func text(_ any: Any?) -> String? {
        if let s = any as? String { return s.replacingOccurrences(of: ",", with: "") }
        if let n = any as? NSNumber { return String(format: "%.2f", n.doubleValue) }
        return nil
    }

    private static func parseDeepSeek(_ root: [String: Any]) throws -> BalanceResult {
        guard let infos = root["balance_infos"] as? [[String: Any]] else {
            throw BalanceError(message: "返回内容缺少 balance_infos")
        }
        let amounts = infos.compactMap { info -> BalanceAmount? in
            guard let total = text(info["total_balance"]) else { return nil }
            return BalanceAmount(currency: (info["currency"] as? String) ?? "", value: total)
        }
        guard !amounts.isEmpty else { throw BalanceError(message: "没有余额数据") }
        var note: String?
        if let infosFirst = infos.first {
            let granted = text(infosFirst["granted_balance"]) ?? "-"
            let topped = text(infosFirst["topped_up_balance"]) ?? "-"
            note = "充值 \(topped) · 赠送 \(granted)"
        }
        if (root["is_available"] as? Bool) == false {
            note = "余额不足，无法调用 API" + (note.map { "（\($0)）" } ?? "")
        }
        return BalanceResult(amounts: amounts, note: note)
    }

    /// xAI prepaid ledger: amounts are USD cents and inverted (a purchase is negative).
    /// `GET prepaid/balance` → `total` is the sum of top-ups only; API usage is not recorded
    /// there. The current month's usage paid from prepaid credits comes from
    /// `GET postpaid/invoice/preview` → `coreInvoice.prepaidCreditsUsed` (also negative).
    /// Remaining = -prepaidCredits + prepaidCreditsUsed (= $10.00 - $5.82), which is what console.x.ai shows
    /// as "Credits remaining".
    static func parseXAI(balance: Data, preview: Data) throws -> BalanceResult {
        guard let b = (try? JSONSerialization.jsonObject(with: balance)) as? [String: Any],
              let p = (try? JSONSerialization.jsonObject(with: preview)) as? [String: Any] else {
            throw BalanceError(message: "返回内容无法解析")
        }
        func cents(_ any: Any?) -> Decimal? {
            guard let raw = text(any) else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }
        let balanceTotal = cents((b["total"] as? [String: Any])?["val"])
        guard let core = p["coreInvoice"] as? [String: Any],
              let prepaid = cents((core["prepaidCredits"] as? [String: Any])?["val"]) ?? balanceTotal else {
            throw BalanceError(message: "返回内容缺少 prepaidCredits")
        }
        guard let used = cents((core["prepaidCreditsUsed"] as? [String: Any])?["val"]) else {
            throw BalanceError(message: "返回内容缺少 prepaidCreditsUsed")
        }

        let purchasedUSD = -prepaid / 100
        let usedUSD = -used / 100
        let remainingUSD = (-prepaid + used) / 100

        var note = "剩余额度 · 充值总额 $\(usd(purchasedUSD)) · 本月已用 $\(usd(usedUSD))"
        if let cycle = p["billingCycle"] as? [String: Any], let y = cycle["year"], let m = cycle["month"] {
            note += "（\(y)年\(m)月）"
        }
        return BalanceResult(amounts: [BalanceAmount(currency: "USD", value: usd(remainingUSD))], note: note)
    }

    private static func usd(_ d: Decimal) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.usesGroupingSeparator = false
        f.roundingMode = .halfUp
        return f.string(from: d as NSDecimalNumber) ?? "\(d)"
    }

    /// MiniMax (mainland): GET https://api.minimaxi.com/account/query_balance with the normal
    /// model API key. Amounts are decimal strings in CNY; `base_resp.status_code` 0 = success
    /// (e.g. 1004 = invalid key), and errors can come back with HTTP 200.
    private static func parseMiniMax(_ root: [String: Any]) throws -> BalanceResult {
        if let base = root["base_resp"] as? [String: Any], let code = base["status_code"] as? Int, code != 0 {
            let msg = (base["status_msg"] as? String) ?? "查询失败"
            throw BalanceError(message: "\(String(msg.prefix(80)))（\(code)）")
        }
        guard let available = text(root["available_amount"]) else {
            throw BalanceError(message: "返回内容缺少 available_amount")
        }
        var parts: [String] = []
        if let v = text(root["cash_balance"]) { parts.append("现金 \(v)") }
        if let v = text(root["voucher_balance"]) { parts.append("代金券 \(v)") }
        if let v = text(root["credit_balance"]) { parts.append("授信 \(v)") }
        if let v = text(root["owed_amount"]) { parts.append("欠费 \(v)") }
        return BalanceResult(
            amounts: [BalanceAmount(currency: (root["currency"] as? String) ?? "CNY", value: available)],
            note: parts.isEmpty ? nil : parts.joined(separator: " · ")
        )
    }


    private static func parseQwen(_ root: [String: Any]) throws -> BalanceResult {
        if (root["Success"] as? Bool) == false || (root["Code"] as? String).map({ $0 != "200" }) == true {
            let code = (root["Code"] as? String) ?? ""
            let msg = (root["Message"] as? String) ?? "查询失败"
            throw BalanceError(message: code.isEmpty ? msg : "\(code)：\(String(msg.prefix(80)))")
        }
        guard let data = root["Data"] as? [String: Any], let available = text(data["AvailableAmount"]) else {
            throw BalanceError(message: "返回内容缺少 AvailableAmount")
        }
        var parts: [String] = []
        if let v = text(data["AvailableCashAmount"]) { parts.append("现金 \(v)") }
        if let v = text(data["CreditAmount"]), v != "0.00" { parts.append("信控 \(v)") }
        return BalanceResult(
            amounts: [BalanceAmount(currency: (data["Currency"] as? String) ?? "CNY", value: available)],
            note: parts.isEmpty ? "可用额度" : "可用额度 · " + parts.joined(separator: " · ")
        )
    }

    private static func parseGLM(_ root: [String: Any]) throws -> BalanceResult {
        let ok = (root["success"] as? Bool) == true && (root["code"] as? Int) == 200
        guard ok else {
            let msg = (root["msg"] as? String) ?? "查询失败"
            throw BalanceError(message: String(msg.prefix(80)))
        }
        guard let data = root["data"] as? [String: Any],
              let available = text(data["availableBalance"]) ?? text(data["balance"]) else {
            throw BalanceError(message: "返回内容缺少 availableBalance")
        }
        var parts: [String] = []
        if let v = text(data["rechargeAmount"]) { parts.append("充值 \(v)") }
        if let v = text(data["giveAmount"]) { parts.append("赠送 \(v)") }
        return BalanceResult(
            amounts: [BalanceAmount(currency: "CNY", value: available)],
            note: "现金余额（非官方接口）" + (parts.isEmpty ? "" : " · " + parts.joined(separator: " · "))
        )
    }
}
