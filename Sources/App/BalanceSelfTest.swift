import Foundation
import Security

/// Offline checks for the balance parsers and request builders, using canned JSON
/// taken from each vendor's documentation. Run with:
///
///     DisplayKeep --balance-test        (or ./scripts/test.sh)
///
/// All keys below are fake placeholders.
enum BalanceSelfTest {
    private static var failures = 0
    private static var count = 0

    private static func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        count += 1
        if ok {
            print("  ok   \(name)")
        } else {
            failures += 1
            print("  FAIL \(name) \(detail())")
        }
    }

    private static func parse(_ p: BalanceProvider, _ json: String, status: Int = 200) -> Result<BalanceResult, BalanceError> {
        do { return .success(try BalanceAPI.parse(provider: p, data: Data(json.utf8), status: status)) }
        catch let e as BalanceError { return .failure(e) }
        catch { return .failure(BalanceError(message: "unexpected")) }
    }

    private static func display(_ r: Result<BalanceResult, BalanceError>) -> String {
        switch r {
        case .success(let v): return v.display
        case .failure(let e): return "ERR:\(e.message)"
        }
    }

    static func run() -> Never {
        print("[balance-test]")

        // DeepSeek (api-docs.deepseek.com/api/get-user-balance)
        let ds = parse(.deepseek, #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"110.00","granted_balance":"10.00","topped_up_balance":"100.00"}]}"#)
        check(display(ds) == "¥110.00", "deepseek CNY", display(ds))
        let ds2 = parse(.deepseek, #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"1.50","granted_balance":"0","topped_up_balance":"1.50"},{"currency":"USD","total_balance":"2.00","granted_balance":"0","topped_up_balance":"2.00"}]}"#)
        check(display(ds2) == "¥1.50 / $2.00", "deepseek two currencies", display(ds2))
        check(display(parse(.deepseek, #"{"error":{"message":"Authentication Fails"}}"#, status: 401)) == "ERR:密钥无效或已失效（401）", "deepseek 401")
        check(display(parse(.deepseek, "not json")) == "ERR:返回内容无法解析", "deepseek bad body")

        // xAI Management API: total.val in USD cents, inverted ledger
        // xAI: real response shapes captured 2026-12-10 (team id replaced by a placeholder).
        // prepaid/balance only lists top-ups (2 × $5); usage is in postpaid/invoice/preview.
        let xaiBalance = #"{"changes":[{"teamId":"team-placeholder","changeOrigin":"PURCHASE","topupStatus":"SUCCEEDED","amount":{"val":"-500"},"createTime":"2026-12-03T08:59:22.345656Z","paymentProcessor":{"kind":"STRIPE"},"chargedExternalAmount":{"val":"-500"}},{"teamId":"team-placeholder","changeOrigin":"AUTO_PURCHASE","topupStatus":"SUCCEEDED","amount":{"val":"-500"},"createTime":"2026-12-03T09:05:51.424923Z","paymentProcessor":{"kind":"STRIPE"},"chargedExternalAmount":{"val":"-500"}}],"total":{"val":"-1000"}}"#
        let xaiPreview = #"{"coreInvoice":{"lines":[{"clusterName":"us-east-1","description":"API grok-4.7","unitType":"Prompt text tokens","unitPrice":"20000","numUnits":"630914","amount":"126","product":"api"}],"amountBeforeVatLimited":{"val":"0"},"amountBeforeVatUnlimited":{"val":"0"},"amountBeforeVatLimitedAndUnlimited":{"val":"0"},"amountBeforeVat":"0","vatCost":"0","amountAfterVat":"0","autoCreditsIssued":"0","defaultCreditsIssued":"0","totalWithCorr":{"val":"582"},"prepaidCredits":{"val":"-1000"},"prepaidCreditsUsed":{"val":"-582"}},"effectiveSpendingLimit":"0","defaultCredits":"0","billingCycle":{"year":2026,"month":12}}"#
        func xai(_ balance: String, _ preview: String) -> Result<BalanceResult, BalanceError> {
            do { return .success(try BalanceAPI.parseXAI(balance: Data(balance.utf8), preview: Data(preview.utf8))) }
            catch let e as BalanceError { return .failure(e) }
            catch { return .failure(BalanceError(message: "unexpected")) }
        }
        let xr = xai(xaiBalance, xaiPreview)
        check(display(xr) == "$4.18", "xai remaining = top-ups - month usage ($10.00 - $5.82)", display(xr))
        if case .success(let v) = xr {
            check(v.note == "剩余额度 · 充值总额 $10.00 · 本月已用 $5.82（2026年12月）", "xai tooltip breakdown", v.note ?? "nil")
        } else { check(false, "xai tooltip breakdown") }
        // Docs example: prepaidCredits -4500, prepaidCreditsUsed 0
        check(display(xai(#"{"total":{"val":"-4500"}}"#, #"{"coreInvoice":{"prepaidCredits":{"val":"-4500"},"prepaidCreditsUsed":{"val":"0"}}}"#)) == "$45.00", "xai docs example, no usage")
        // Falls back to prepaid/balance total when preview lacks prepaidCredits
        check(display(xai(#"{"total":{"val":"-1000"}}"#, #"{"coreInvoice":{"prepaidCreditsUsed":{"val":"-250"}}}"#)) == "$7.50", "xai fallback to balance total")
        check(display(xai(#"{}"#, #"{"coreInvoice":{}}"#)) == "ERR:返回内容缺少 prepaidCredits", "xai missing credits")
        check(display(xai("not json", xaiPreview)) == "ERR:返回内容无法解析", "xai bad body")
        // Used more than prepaid (shouldn't normally happen with prepaid-first billing)
        check(display(xai(#"{"total":{"val":"-500"}}"#, #"{"coreInvoice":{"prepaidCredits":{"val":"-500"},"prepaidCreditsUsed":{"val":"-700"}}}"#)) == "-$2.00", "xai overspent shows negative")

        // MiniMax account/query_balance (user-verified example, model API key)
        let mm = parse(.minimax, #"{"available_amount":"1.21","cash_balance":"1.21","voucher_balance":"0.00","credit_balance":"0.00","owed_amount":"0.00","balance_alert_switch":false,"balance_alert_threshold":"","base_resp":{"status_code":0,"status_msg":"success"}}"#)
        check(display(mm) == "¥1.21", "minimax available_amount CNY", display(mm))
        if case .success(let v) = mm { check(v.note == "现金 1.21 · 代金券 0.00 · 授信 0.00 · 欠费 0.00", "minimax tooltip breakdown", v.note ?? "nil") }
        let mmFull = parse(.minimax, #"{"available_amount":"5.00","cash_balance":"3.00","voucher_balance":"1.00","credit_balance":"2.00","owed_amount":"1.00","base_resp":{"status_code":0,"status_msg":"success"}}"#)
        if case .success(let v) = mmFull { check(v.note == "现金 3.00 · 代金券 1.00 · 授信 2.00 · 欠费 1.00", "minimax tooltip all parts", v.note ?? "nil") }
        let mmErr = parse(.minimax, #"{"base_resp":{"status_code":1004,"status_msg":"login fail: Please carry the API secret key in the 'Authorization' field of the request header"}}"#)
        check(display(mmErr).hasPrefix("ERR:login fail") && display(mmErr).hasSuffix("（1004）"), "minimax base_resp error", display(mmErr))
        check(display(parse(.minimax, #"{"base_resp":{"status_code":1004,"status_msg":"invalid api key"}}"#)) == "ERR:invalid api key（1004）", "minimax invalid key")

        // Alibaba Cloud BSS QueryAccountBalance
        let qw = parse(.qwen, #"{"Code":"200","Data":{"AvailableAmount":"10000.00","AvailableCashAmount":"10000.00","CreditAmount":"0.00","Currency":"CNY","MybankCreditAmount":"0.00","QuotaLimit":"10000.00"},"Message":"success","RequestId":"X","Success":true}"#)
        check(display(qw) == "¥10000.00", "qwen available", display(qw))
        let qwc = parse(.qwen, #"{"Code":"200","Data":{"AvailableAmount":"1,234.50","Currency":"CNY"},"Success":true}"#)
        check(display(qwc) == "¥1234.50", "qwen strips thousands separator", display(qwc))
        let qwe = parse(.qwen, #"{"Code":"NotAuthorized","Message":"This API is not authorized for caller.","Success":false}"#, status: 400)
        check(display(qwe).hasPrefix("ERR:HTTP 400"), "qwen 400", display(qwe))
        let qwf = parse(.qwen, #"{"Code":"NotApplicable","Message":"This API is not applicable for caller.","Success":false}"#)
        check(display(qwf) == "ERR:NotApplicable：This API is not applicable for caller.", "qwen Success=false", display(qwf))

        // GLM (unofficial console endpoint)
        let glm = parse(.glm, #"{"code":200,"msg":"操作成功","success":true,"data":{"balance":42.5,"availableBalance":40.0,"rechargeAmount":100.0,"giveAmount":20.0,"totalSpendAmount":77.5,"frozenBalance":2.5,"creditStatus":"NOT_OPEN","isKA":false}}"#)
        check(display(glm) == "¥40.00", "glm availableBalance", display(glm))
        check(display(parse(.glm, #"{"code":1000,"msg":"身份验证失败","success":false}"#)) == "ERR:身份验证失败", "glm bad key")

        // Money formatting
        check(BalanceAmount(currency: "EUR", value: "3.00").display == "EUR 3.00", "unknown currency prefix")

        // Request building
        let opts = BalanceOptions(qwenInternational: false, glmUnofficialEnabled: true)
        func req(_ p: BalanceProvider, _ c: [String: String], _ o: BalanceOptions = opts) -> URLRequest? { try? BalanceAPI.request(for: p, credentials: c, options: o) }
        let rDS = req(.deepseek, ["apiKey": " fake-key "])
        check(rDS?.url?.absoluteString == "https://api.deepseek.com/user/balance", "deepseek url")
        check(rDS?.value(forHTTPHeaderField: "Authorization") == "Bearer fake-key", "deepseek bearer header trimmed")
        let rX = req(.xai, ["managementKey": "fake", "teamID": "65c1e471-205f-4566-9c5a-07198bcdf4ce"])
        check(rX?.url?.absoluteString == "https://management-api.x.ai/v1/billing/teams/65c1e471-205f-4566-9c5a-07198bcdf4ce/prepaid/balance", "xai url")
        let rXp = try? BalanceAPI.xaiPreviewRequest(credentials: ["managementKey": "fake", "teamID": "65c1e471-205f-4566-9c5a-07198bcdf4ce"])
        check(rXp?.url?.absoluteString == "https://management-api.x.ai/v1/billing/teams/65c1e471-205f-4566-9c5a-07198bcdf4ce/postpaid/invoice/preview", "xai preview url")
        check(rXp?.value(forHTTPHeaderField: "Authorization") == "Bearer fake", "xai preview bearer")
        check(req(.xai, ["managementKey": "fake", "teamID": "../x?y"]) == nil, "xai rejects odd team id")
        check(req(.xai, ["managementKey": "fake"]) == nil, "xai needs team id")
        let rMM = req(.minimax, ["apiKey": "fake"])
        check(rMM?.url?.absoluteString == "https://api.minimaxi.com/account/query_balance", "minimax url")
        check(rMM?.httpMethod == "GET", "minimax GET")
        check(rMM?.value(forHTTPHeaderField: "Authorization") == "Bearer fake", "minimax bearer")
        check(rMM?.value(forHTTPHeaderField: "Content-Type") == "application/json", "minimax content-type")
        check(BalanceProvider.minimax.fields.map(\.label) == ["API Key"], "minimax field labelled API Key")
        check(req(.glm, ["apiKey": "fake"])?.url?.absoluteString == "https://www.bigmodel.cn/api/biz/account/query-customer-account-report", "glm url")
        check(req(.deepseek, [:]) == nil, "missing key throws")

        // Alibaba RPC signature vs. an independent HMAC-SHA1 computation (python hmac/hashlib)
        let params: [String: String] = [
            "Action": "QueryAccountBalance", "Version": "2017-12-14", "Format": "JSON", "AccessKeyId": "testid",
            "SignatureMethod": "HMAC-SHA1", "SignatureVersion": "1.0", "SignatureNonce": "nonce-1234",
            "Timestamp": "2026-12-10T10:00:00Z",
        ]
        let (canonical, toSign) = BalanceAPI.aliyunStringToSign(params: params)
        check(canonical == "AccessKeyId=testid&Action=QueryAccountBalance&Format=JSON&SignatureMethod=HMAC-SHA1&SignatureNonce=nonce-1234&SignatureVersion=1.0&Timestamp=2026-12-10T10%3A00%3A00Z&Version=2017-12-14", "aliyun canonical query", canonical)
        check(toSign.hasPrefix("GET&%2F&AccessKeyId%3Dtestid%26Action%3D") && toSign.contains("Timestamp%3D2026-12-10T10%253A00%253A00Z"), "aliyun string to sign", toSign)
        let sig = BalanceAPI.aliyunSignature(stringToSign: toSign, accessKeySecret: "testsecret")
        check(sig == "3o326bQBVT0MR7w24DilmJKHJ1E=", "aliyun signature", sig)
        let q = BalanceAPI.aliyunSignedQuery(accessKeyId: "testid", accessKeySecret: "testsecret", timestamp: "2026-12-10T10:00:00Z", nonce: "nonce-1234")
        check(q.hasSuffix("&Signature=3o326bQBVT0MR7w24DilmJKHJ1E%3D"), "aliyun query ends with encoded signature", q)
        let rQ = req(.qwen, ["accessKeyId": "testid", "accessKeySecret": "testsecret"])
        check(rQ?.url?.host == "business.aliyuncs.com", "qwen cn host")
        let rQi = req(.qwen, ["accessKeyId": "testid", "accessKeySecret": "testsecret"], BalanceOptions(qwenInternational: true, glmUnofficialEnabled: false))
        check(rQi?.url?.host == "business.ap-southeast-1.aliyuncs.com", "qwen intl host")
        check(rQ?.url?.absoluteString.contains("testsecret") == false, "aliyun secret never in URL")
        check(BalanceAPI.aliyunTimestamp(Date(timeIntervalSince1970: 0)) == "1970-01-01T00:00:00Z", "aliyun timestamp format")

        // Keychain round trip under a throwaway service name (cleaned up afterwards)
        let realService = CredentialStore.service
        CredentialStore.service = "com.displaykeep.app.balance.selftest.\(UUID().uuidString)"
        let keyField = BalanceProvider.deepseek.fields[0]
        check(CredentialStore.value(.deepseek, keyField) == nil, "keychain starts empty")
        check(CredentialStore.set("  fake-secret-1 ", .deepseek, keyField), "keychain add")
        check(CredentialStore.value(.deepseek, keyField) == "fake-secret-1", "keychain read back trimmed")
        check(CredentialStore.set("fake-secret-2", .deepseek, keyField), "keychain update")
        check(CredentialStore.credentials(.deepseek)["apiKey"] == "fake-secret-2", "keychain updated value")
        CredentialStore.clear(.deepseek)
        check(CredentialStore.value(.deepseek, keyField) == nil, "keychain cleared")

        // MiniMax: a key saved by 1.0.1/1.0.2 under "minimax.adminKey" is migrated to "minimax.apiKey"
        func rawAdd(_ account: String, _ value: String) {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: CredentialStore.service,
                                    kSecAttrAccount as String: account,
                                    kSecValueData as String: Data(value.utf8)]
            SecItemDelete(q as CFDictionary)
            SecItemAdd(q as CFDictionary, nil)
        }
        func rawExists(_ account: String) -> Bool {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: CredentialStore.service,
                                    kSecAttrAccount as String: account]
            return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
        }
        let mmField = BalanceProvider.minimax.fields[0]
        rawAdd("minimax.adminKey", "fake-minimax-legacy")
        check(CredentialStore.value(.minimax, mmField) == "fake-minimax-legacy", "minimax legacy key migrated")
        check(rawExists("minimax.apiKey") && !rawExists("minimax.adminKey"), "minimax legacy item moved")
        CredentialStore.clear(.minimax)
        check(CredentialStore.value(.minimax, mmField) == nil, "minimax cleared")
        CredentialStore.service = realService

        // Page URLs
        for p in BalanceProvider.allCases {
            check(p.pageURL(options: opts).scheme == "https", "\(p.rawValue) page url is https")
        }

        print("[balance-test] \(count - failures)/\(count) passed")
        exit(failures == 0 ? 0 : 1)
    }
}
