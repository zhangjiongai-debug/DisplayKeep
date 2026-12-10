import AppKit

/// Fetches and caches the per-provider balances shown in the 模型余额 submenu.
final class BalanceService {
    static let shared = BalanceService()

    /// Balances are refreshed when the menu opens, but not more often than this.
    static let cacheTTL: TimeInterval = 60
    static let errorTTL: TimeInterval = 15

    private(set) var states: [BalanceProvider: BalanceState] = [:]
    var onChange: (() -> Void)?

    private var fetchedAt: [BalanceProvider: Date] = [:]
    private var inFlight: Set<BalanceProvider> = []
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private init() {
        for provider in BalanceProvider.allCases { states[provider] = initialState(provider) }
    }

    func state(_ provider: BalanceProvider) -> BalanceState { states[provider] ?? .notConfigured }

    /// Whether a provider has everything it needs to be queried.
    static func isConfigured(_ provider: BalanceProvider) -> Bool {
        let creds = CredentialStore.credentials(provider)
        return provider.fields.allSatisfy { creds[$0.key] != nil }
    }

    private func initialState(_ provider: BalanceProvider) -> BalanceState {
        if provider == .glm && !BalanceOptions.current.glmUnofficialEnabled { return .unsupported }
        return Self.isConfigured(provider) ? .loading : .notConfigured
    }

    /// Re-reads configuration and fetches whatever is stale (or everything when `force`).
    func refresh(force: Bool) {
        let options = BalanceOptions.current
        for provider in BalanceProvider.allCases {
            if provider == .glm && !options.glmUnofficialEnabled {
                set(provider, .unsupported)
                continue
            }
            guard Self.isConfigured(provider) else {
                set(provider, .notConfigured)
                continue
            }
            if inFlight.contains(provider) { continue }
            if !force, let last = fetchedAt[provider] {
                var ttl = Self.cacheTTL
                if case .failed = state(provider) { ttl = Self.errorTTL }
                switch state(provider) {
                case .ok, .failed: break
                default: ttl = 0
                }
                if Date().timeIntervalSince(last) < ttl { continue }
            }
            fetch(provider, options: options)
        }
    }

    private func fetch(_ provider: BalanceProvider, options: BalanceOptions) {
        let request: URLRequest
        do {
            request = try BalanceAPI.request(
                for: provider,
                credentials: CredentialStore.credentials(provider),
                options: options
            )
        } catch let error as BalanceError {
            fetchedAt[provider] = Date()
            set(provider, error.message == "未配置" ? .notConfigured : .failed(error.message))
            return
        } catch {
            set(provider, .failed("请求构造失败"))
            return
        }

        inFlight.insert(provider)
        // Keep the previous value on screen while refreshing; only show 查询中 the first time.
        if case .ok = state(provider) {} else { set(provider, .loading) }

        if provider == .xai {
            fetchXAI(balanceRequest: request, credentials: CredentialStore.credentials(provider))
            return
        }

        session.dataTask(with: request) { [weak self] data, response, error in
            let outcome: BalanceState
            if let error {
                outcome = .failed(Self.describe(networkError: error))
            } else if let http = response as? HTTPURLResponse, let data {
                do {
                    outcome = .ok(try BalanceAPI.parse(provider: provider, data: data, status: http.statusCode))
                } catch let e as BalanceError {
                    outcome = .failed(e.message)
                } catch {
                    outcome = .failed("返回内容无法解析")
                }
            } else {
                outcome = .failed("没有收到响应")
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight.remove(provider)
                self.fetchedAt[provider] = Date()
                self.set(provider, outcome)
            }
        }.resume()
    }

    /// xAI needs two calls: prepaid top-up total, then the current month's prepaid usage.
    private func fetchXAI(balanceRequest: URLRequest, credentials: [String: String]) {
        let previewRequest: URLRequest
        do {
            previewRequest = try BalanceAPI.xaiPreviewRequest(credentials: credentials)
        } catch {
            inFlight.remove(.xai)
            set(.xai, .failed("请求构造失败"))
            return
        }
        session.dataTask(with: balanceRequest) { [weak self] balanceData, balanceResponse, error in
            guard let self else { return }
            if let early = Self.check(response: balanceResponse, error: error) {
                self.finish(.xai, early)
                return
            }
            self.session.dataTask(with: previewRequest) { previewData, previewResponse, error2 in
                let outcome: BalanceState
                if let early = Self.check(response: previewResponse, error: error2) {
                    outcome = early
                } else {
                    do {
                        outcome = .ok(try BalanceAPI.parseXAI(balance: balanceData ?? Data(), preview: previewData ?? Data()))
                    } catch let e as BalanceError {
                        outcome = .failed(e.message)
                    } catch {
                        outcome = .failed("返回内容无法解析")
                    }
                }
                self.finish(.xai, outcome)
            }.resume()
        }.resume()
    }

    /// Returns a failure state for transport / HTTP errors, nil when the response is usable.
    private static func check(response: URLResponse?, error: Error?) -> BalanceState? {
        if let error { return .failed(describe(networkError: error)) }
        guard let http = response as? HTTPURLResponse else { return .failed("没有收到响应") }
        if (200..<300).contains(http.statusCode) { return nil }
        switch http.statusCode {
        case 401: return .failed("密钥无效或已失效（401）")
        case 403: return .failed("无权限（403）")
        case 429: return .failed("请求太频繁（429）")
        default: return .failed("HTTP \(http.statusCode)")
        }
    }

    private func finish(_ provider: BalanceProvider, _ outcome: BalanceState) {
        DispatchQueue.main.async {
            self.inFlight.remove(provider)
            self.fetchedAt[provider] = Date()
            self.set(provider, outcome)
        }
    }

    private func set(_ provider: BalanceProvider, _ state: BalanceState) {
        if states[provider] == state { return }
        states[provider] = state
        onChange?()
    }

    private static func describe(networkError error: Error) -> String {
        let code = (error as? URLError)?.code
        switch code {
        case .some(.notConnectedToInternet): return "网络未连接"
        case .some(.timedOut): return "请求超时"
        case .some(.cannotFindHost), .some(.cannotConnectToHost), .some(.networkConnectionLost):
            return "无法连接服务器"
        default: return "网络错误"
        }
    }
}

enum BrowserOpener {
    /// Opens a URL in Google Chrome; falls back to the default browser when Chrome is missing.
    static func openInChrome(_ url: URL) {
        let workspace = NSWorkspace.shared
        guard let chrome = workspace.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            workspace.open(url)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        workspace.open([url], withApplicationAt: chrome, configuration: config) { _, error in
            if error != nil { DispatchQueue.main.async { workspace.open(url) } }
        }
    }
}
