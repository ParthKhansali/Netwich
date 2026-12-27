import Darwin
import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Loopback HTTP bridge used by the Netwich browser extensions.
///
/// Runs on 127.0.0.1:19288 (falling back to 19289/19290) and speaks a small JSON
/// protocol: `GET /ping`, `/status`, `POST /add`, `/confirm`, `/mode`, `/open`, and
/// download controls. Strictly rejects web origins with 403 and never uses wildcard CORS.
public final class BrowserBridgeServer: @unchecked Sendable {
    public static let standardPorts: [UInt16] = [19288, 19289, 19290]

    enum Limits {
        static let maxHeaderBytes = 32 * 1024
        static let maxBodyBytes = 512 * 1024
        static let maxPendingOffers = 32
        static let offerTTL: TimeInterval = 30
    }

    public struct BridgePing: Codable, Sendable {
        public let app: String
        public let version: String
        public let api: Int
    }

    public struct BridgeAddRequest: Codable, Sendable {
        public let url: String
        public let pageUrl: String?
        public let fileName: String?
        public let minBytes: Int64?
        public let browser: BridgeBrowserContext?
    }

    public struct BridgeBrowserContext: Codable, Sendable {
        public let cookies: [BridgeCookie]?
        public let referer: String?
        public let userAgent: String?
    }

    public struct BridgeCookie: Codable, Sendable {
        public let name: String
        public let value: String
        public let domain: String?
        public let path: String?
    }

    public struct BridgeAddResponse: Codable, Sendable {
        public let token: String
    }

    public struct BridgeConfirmRequest: Codable, Sendable {
        public let token: String
    }

    private let downloadManager: DownloadManager
    private var serverSocket: Int32 = -1
    private var listeningPort: UInt16?
    private var isRunning = false
    private let lock = NSLock()
    private var pendingOffers: [String: BridgeAddRequest] = [:]
    private var lastExtensionSeen: Date?
    private let installToken = UUID().uuidString

    public var statusProvider: (@Sendable () -> [String: Any])?
    public var modeHandler: (@Sendable (AggregationMode) -> Void)?
    public var openAppHandler: (@Sendable () -> Void)?
    public var extensionFolderProvider: (@Sendable (String) -> String?)?
    public var openExtensionsHandler: (@Sendable (String) -> String)?
    public var onExtensionHeartbeat: (@Sendable (Date) -> Void)?
    public var onExtensionClientSeen: (@Sendable (String) -> Void)?
    private var seenClients: Set<String> = []

    public init(downloadManager: DownloadManager = .shared) {
        self.downloadManager = downloadManager
    }

    public var activePort: UInt16? {
        lock.lock()
        defer { lock.unlock() }
        return listeningPort
    }

    public func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return true }

        for port in Self.standardPorts {
            let sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard sock >= 0 else { continue }

            var opt: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &opt, socklen_t(MemoryLayout<Int32>.size))
            #if canImport(Darwin)
            setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &opt, socklen_t(MemoryLayout<Int32>.size))
            #endif

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")

            let bindRes = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            guard bindRes == 0, listen(sock, 64) == 0 else {
                close(sock)
                continue
            }

            serverSocket = sock
            listeningPort = port
            isRunning = true

            let thread = Thread { [weak self] in
                self?.acceptLoop()
            }
            thread.name = "dev.parth.netwich.browserbridge"
            thread.start()
            return true
        }

        return false
    }

    public func stop() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        isRunning = false
        listeningPort = nil
        let sock = serverSocket
        serverSocket = -1
        lock.unlock()

        if sock >= 0 {
            shutdown(sock, SHUT_RDWR)
            close(sock)
        }
    }

    // MARK: - Accept Loop

    private func acceptLoop() {
        while true {
            lock.lock()
            let sock = serverSocket
            let running = isRunning
            lock.unlock()

            guard running, sock >= 0 else { break }

            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)

            let clientSock = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(sock, $0, &clientLen)
                }
            }

            guard clientSock >= 0 else {
                lock.lock()
                let stillRunning = isRunning
                lock.unlock()
                if !stillRunning { break }
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }

            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.handleConnection(clientSock: clientSock)
            }
        }
    }

    // MARK: - HTTP

    private struct HTTPRequest {
        var method: String
        var path: String
        var query: String
        var headers: [String: String]
        var body: Data

        var origin: String? { headers["origin"] }
    }

    private enum OriginVerdict {
        case allowed(String?)
        case rejected
    }

    private static func verifyOrigin(_ origin: String?) -> OriginVerdict {
        guard let origin, !origin.isEmpty else { return .allowed(nil) }
        let lower = origin.lowercased()
        let extensionSchemes = ["chrome-extension://", "moz-extension://", "safari-web-extension://"]
        if extensionSchemes.contains(where: { lower.hasPrefix($0) }) {
            return .allowed(origin)
        }
        return .rejected
    }

    private func handleConnection(clientSock: Int32) {
        defer { close(clientSock) }

        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(clientSock, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(clientSock, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let request = readRequest(from: clientSock) else {
            send(socket: clientSock, status: "400 Bad Request", headers: "", body: Data())
            return
        }

        let isInstallAction = request.method == "POST"
            && request.path == "/open-extensions"
            && isAllowedInstallOrigin(request)

        let echoOrigin: String?
        if isInstallAction {
            echoOrigin = nil
        } else {
            let verdict = Self.verifyOrigin(request.origin)
            guard case .allowed(let matchedOrigin) = verdict else {
                send(socket: clientSock, status: "403 Forbidden", headers: "", body: Data("{\"error\":\"origin_not_allowed\"}".utf8))
                return
            }
            echoOrigin = matchedOrigin
        }

        let isExtensionHeader = request.headers["x-netwich-extension"] == "1"
        let isLikelyLegacyExtensionStatus = request.method == "GET"
            && request.path == "/status"
            && echoOrigin == nil
            && (request.headers["user-agent"]?.contains("Mozilla/") ?? false)

        if echoOrigin != nil || isExtensionHeader || isLikelyLegacyExtensionStatus {
            let now = Date()
            let knownClients: Set<String> = ["brave", "chrome", "edge", "arc", "vivaldi", "chromium", "opera", "firefox", "zen"]
            let rawClient = request.headers["x-netwich-client"]?.lowercased()
            let resolvedClient: String?
            if let rawClient, knownClients.contains(rawClient) {
                resolvedClient = rawClient
            } else if let echoOrigin {
                resolvedClient = echoOrigin.lowercased().hasPrefix("moz-extension://") ? "firefox" : "chromium"
            } else {
                resolvedClient = nil
            }

            lock.lock()
            let shouldNotifyHeartbeat = lastExtensionSeen.map { now.timeIntervalSince($0) > 10 } ?? true
            lastExtensionSeen = now
            var isNewClient = false
            if let resolvedClient {
                isNewClient = seenClients.insert(resolvedClient).inserted
            }
            lock.unlock()

            if shouldNotifyHeartbeat {
                onExtensionHeartbeat?(now)
            }
            if isNewClient, let resolvedClient {
                onExtensionClientSeen?(resolvedClient)
            }
        }

        var cors = "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
            + "Access-Control-Allow-Headers: Content-Type, X-Netwich-Extension, X-Netwich-Client\r\n"
            + "Access-Control-Max-Age: 600\r\n"
            + "Access-Control-Allow-Private-Network: true\r\n"
            + "Cache-Control: no-store\r\n"
        if let echoOrigin {
            cors += "Access-Control-Allow-Origin: \(echoOrigin)\r\nVary: Origin\r\n"
        }

        if request.method == "OPTIONS" {
            send(socket: clientSock, status: "204 No Content", headers: cors, body: Data())
            return
        }

        switch (request.method, request.path) {
        case ("GET", "/install") where echoOrigin == nil:
            handleInstallGuide(socket: clientSock, query: request.query)

        case ("POST", "/open-extensions") where isInstallAction:
            handleOpenExtensions(socket: clientSock, body: request.body)

        case ("GET", "/ping"):
            let ping = BridgePing(app: "netwich", version: Self.appVersion, api: 1)
            sendJSON(socket: clientSock, cors: cors, value: ping)

        case ("GET", "/status"), ("GET", "/downloads"):
            sendJSONString(socket: clientSock, cors: cors, json: statusJSON())

        case ("GET", "/open"), ("POST", "/open"):
            DispatchQueue.main.async { [weak self] in self?.openAppHandler?() }
            sendJSONString(socket: clientSock, cors: cors, json: "{\"ok\":true}")

        case ("POST", "/mode"):
            handleMode(socket: clientSock, cors: cors, body: request.body)

        case ("POST", "/add"):
            handleAdd(socket: clientSock, cors: cors, body: request.body)

        case ("POST", "/confirm"):
            handleConfirm(socket: clientSock, cors: cors, body: request.body)

        case ("POST", "/downloads/open"), ("POST", "/downloads/reveal"),
             ("POST", "/downloads/pause"), ("POST", "/downloads/resume"),
             ("POST", "/downloads/cancel"):
            handleDownloadAction(socket: clientSock, cors: cors, path: request.path, body: request.body)

        case ("POST", "/downloads/clear"):
            downloadManager.clearCompleted()
            sendJSONString(socket: clientSock, cors: cors, json: "{\"ok\":true}")

        default:
            send(socket: clientSock, status: "404 Not Found", headers: cors, body: Data())
        }
    }

    // MARK: - Handlers

    private func handleMode(socket clientSock: Int32, cors: String, body: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let raw = json["mode"] as? String,
              let mode = AggregationMode(rawValue: raw) else {
            sendJSONString(socket: clientSock, cors: cors, json: "{\"error\":\"invalid_mode\"}")
            return
        }
        DispatchQueue.main.async { [weak self] in self?.modeHandler?(mode) }
        sendJSONString(socket: clientSock, cors: cors, json: "{\"ok\":true,\"mode\":\"\(mode.rawValue)\"}")
    }

    private func handleAdd(socket clientSock: Int32, cors: String, body: Data) {
        guard let req = try? JSONDecoder().decode(BridgeAddRequest.self, from: body),
              let url = URL(string: req.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            sendJSONString(socket: clientSock, cors: cors, json: "{\"error\":\"invalid_url\"}")
            return
        }

        let token = UUID().uuidString
        lock.lock()
        if pendingOffers.count >= Limits.maxPendingOffers {
            if let oldest = pendingOffers.keys.first {
                pendingOffers.removeValue(forKey: oldest)
            }
        }
        pendingOffers[token] = req
        lock.unlock()

        DispatchQueue.global().asyncAfter(deadline: .now() + Limits.offerTTL) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingOffers.removeValue(forKey: token)
            self.lock.unlock()
        }

        sendJSON(socket: clientSock, cors: cors, value: BridgeAddResponse(token: token))
    }

    private func handleConfirm(socket clientSock: Int32, cors: String, body: Data) {
        guard let req = try? JSONDecoder().decode(BridgeConfirmRequest.self, from: body) else {
            sendJSONString(socket: clientSock, cors: cors, json: "{\"error\":\"invalid_request\"}")
            return
        }

        lock.lock()
        let offer = pendingOffers.removeValue(forKey: req.token)
        lock.unlock()

        guard let offer, let url = URL(string: offer.url) else {
            sendJSONString(socket: clientSock, cors: cors, json: "{\"error\":\"offer_expired\"}")
            return
        }

        var cookieHeader: String?
        if let cookies = offer.browser?.cookies, !cookies.isEmpty {
            cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        }

        let item = downloadManager.addDownload(
            url: url,
            customFilename: offer.fileName,
            userAgent: offer.browser?.userAgent,
            referer: offer.browser?.referer ?? offer.pageUrl,
            cookies: cookieHeader
        )
        sendJSONString(socket: clientSock, cors: cors, json: "{\"ok\":true,\"id\":\"\(item.id.uuidString)\"}")
    }

    private func handleDownloadAction(socket clientSock: Int32, cors: String, path: String, body: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let idString = json["id"] as? String,
              let id = UUID(uuidString: idString) else {
            sendJSONString(socket: clientSock, cors: cors, json: "{\"error\":\"invalid_request\"}")
            return
        }

        switch path {
        case "/downloads/open":
            if let item = downloadManager.allDownloads.first(where: { $0.id == id }) {
                #if canImport(AppKit)
                DispatchQueue.main.async {
                    let destination = item.destinationFileURL
                    if FileManager.default.fileExists(atPath: destination.path) {
                        NSWorkspace.shared.open(destination)
                    }
                }
                #endif
            }
        case "/downloads/reveal":
            if let item = downloadManager.allDownloads.first(where: { $0.id == id }) {
                #if canImport(AppKit)
                DispatchQueue.main.async {
                    let destination = item.destinationFileURL
                    if FileManager.default.fileExists(atPath: destination.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([destination])
                    } else {
                        NSWorkspace.shared.activateFileViewerSelecting([item.destinationFolder])
                    }
                }
                #endif
            }
        case "/downloads/pause":
            downloadManager.pauseDownload(id: id)
        case "/downloads/resume":
            downloadManager.resumeDownload(id: id)
        case "/downloads/cancel":
            downloadManager.cancelDownload(id: id)
        default:
            break
        }

        sendJSONString(socket: clientSock, cors: cors, json: "{\"ok\":true}")
    }

    private func statusJSON() -> String {
        var data = statusProvider?() ?? [
            "app": "netwich",
            "version": Self.appVersion,
            "connected": true,
            "speedBytesPerSec": 0.0,
            "activeConnections": 0
        ]

        let items = downloadManager.allDownloads.map { item -> [String: Any] in
            var dict: [String: Any] = [
                "id": item.id.uuidString,
                "filename": item.filename,
                "url": item.url.absoluteString,
                "status": Self.statusSlug(item.status),
                "statusTitle": item.status.title,
                "isCompleted": item.status == .completed,
                "progress": item.progress,
                "downloadedBytes": item.downloadedBytes,
                "totalBytes": item.totalBytes,
                "speedBytesPerSec": item.speedBytesPerSec,
                "chunkCount": item.chunks.count,
                "destinationPath": item.destinationFileURL.path,
                "addedDate": item.addedDate.timeIntervalSince1970
            ]
            if let eta = item.etaSeconds { dict["etaSeconds"] = eta }
            return dict
        }
        data["downloads"] = items

        guard let json = try? JSONSerialization.data(withJSONObject: data) else {
            return "{\"connected\":true,\"downloads\":[]}"
        }
        return String(decoding: json, as: UTF8.self)
    }

    static func statusSlug(_ status: DownloadStatus) -> String {
        switch status {
        case .queued: return "queued"
        case .probing: return "probing"
        case .downloading: return "downloading"
        case .paused: return "paused"
        case .completed: return "completed"
        case .failed: return "failed"
        }
    }

    public static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.2.1"
    }

    // MARK: - Wire format

    private func readRequest(from socket: Int32) -> HTTPRequest? {
        var buffer = Data()
        var headerEnd: Range<Data.Index>?

        while buffer.count < Limits.maxHeaderBytes {
            guard let chunk = receive(socket: socket, max: 8 * 1024), !chunk.isEmpty else { break }
            buffer.append(chunk)
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                headerEnd = range
                break
            }
        }

        guard let headerEnd,
              let head = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) else {
            return nil
        }

        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().components(separatedBy: " ")
        guard requestLine.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        var body = Data(buffer[headerEnd.upperBound...])
        let expected = Int(headers["content-length"] ?? "0") ?? 0
        if expected > Limits.maxBodyBytes { return nil }

        while body.count < expected {
            guard let chunk = receive(socket: socket, max: min(16 * 1024, expected - body.count)), !chunk.isEmpty else { break }
            body.append(chunk)
        }

        let rawPath = requestLine[1]
        let components = rawPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(components[0])
        let query = components.count > 1 ? String(components[1]) : ""

        return HTTPRequest(
            method: requestLine[0].uppercased(),
            path: path,
            query: query,
            headers: headers,
            body: body
        )
    }

    private func receive(socket: Int32, max: Int) -> Data? {
        var buffer = [UInt8](repeating: 0, count: max)
        let count = recv(socket, &buffer, max, 0)
        guard count > 0 else { return nil }
        return Data(buffer[0..<count])
    }

    private func handleInstallGuide(socket clientSock: Int32, query: String) {
        var browserKey = "chrome"
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 && kv[0] == "browser" {
                browserKey = String(kv[1]).lowercased()
            }
        }

        let catalog: [String: (name: String, url: String, family: String)] = [
            "chrome": ("Google Chrome", "chrome://extensions", "chromium"),
            "brave": ("Brave", "brave://extensions", "chromium"),
            "edge": ("Microsoft Edge", "edge://extensions", "chromium"),
            "arc": ("Arc", "arc://extensions", "chromium"),
            "vivaldi": ("Vivaldi", "vivaldi://extensions", "chromium"),
            "chromium": ("Chromium", "chrome://extensions", "chromium"),
            "opera": ("Opera", "opera://extensions", "chromium"),
            "firefox": ("Firefox", "about:debugging#/runtime/this-firefox", "firefox"),
            "zen": ("Zen", "about:debugging#/runtime/this-firefox", "firefox")
        ]
        let target = catalog[browserKey] ?? catalog["chrome"]!
        let folderPath = extensionFolderProvider?(target.family) ?? "extension/\(target.family)"
        let safeName = Self.escapeHTML(target.name)
        let safeURL = Self.escapeHTML(target.url)
        let safePath = Self.escapeHTML(folderPath)
        let isFirefox = target.family == "firefox"

        let step2Title = isFirefox
            ? "Click <strong>Load Temporary Add-on...</strong>"
            : "Turn on <strong>Developer mode</strong> (top right), then click <strong>Load unpacked</strong>"
        let step2Detail = isFirefox
            ? "Select <code>manifest.json</code> inside the copied folder."
            : "You'll see the Load unpacked button appear at the top left."
        let step3Detail = isFirefox
            ? "In the file picker, press <code>Cmd+Shift+G</code>, press <code>Cmd+V</code>, hit Return, then choose <code>manifest.json</code>."
            : "In the file picker, press <code>Cmd+Shift+G</code>, press <code>Cmd+V</code>, and hit Return. Or drag the folder straight onto the Extensions page."

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
          <title>Add Netwich to \(safeName)</title>
          <style>
            * { box-sizing: border-box; margin: 0; padding: 0; }
            body {
              background: #000;
              color: #fff;
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif;
              min-height: 100vh;
              display: flex;
              align-items: center;
              justify-content: center;
              padding: 32px 18px;
              -webkit-font-smoothing: antialiased;
            }
            .wrap { width: 100%; max-width: 580px; }
            .eyebrow {
              font-size: 10.5px;
              font-weight: 700;
              letter-spacing: 0.14em;
              text-transform: uppercase;
              color: rgba(255,255,255,0.48);
              margin-bottom: 10px;
            }
            h1 { font-size: 32px; font-weight: 700; letter-spacing: -0.03em; margin-bottom: 8px; }
            .lead { font-size: 14px; color: rgba(255,255,255,0.62); line-height: 1.5; margin-bottom: 24px; }
            .card {
              background: #121216;
              border: 1px solid rgba(255,255,255,0.09);
              border-radius: 16px;
              padding: 18px;
              margin-bottom: 12px;
            }
            .row { display: flex; align-items: flex-start; gap: 14px; }
            .num {
              width: 24px; height: 24px; border-radius: 999px;
              background: #fff; color: #000;
              font-size: 12px; font-weight: 700;
              display: flex; align-items: center; justify-content: center;
              flex-shrink: 0; margin-top: 1px;
            }
            .content { flex: 1; min-width: 0; }
            .title { font-size: 14.5px; font-weight: 600; margin-bottom: 4px; }
            .desc { font-size: 12.5px; color: rgba(255,255,255,0.62); line-height: 1.45; }
            code {
              font-family: "SF Mono", Menlo, monospace;
              font-size: 11.5px;
              background: rgba(255,255,255,0.09);
              padding: 2px 6px;
              border-radius: 6px;
              color: #fff;
            }
            .path-box {
              margin-top: 10px;
              background: #070709;
              border: 1px solid rgba(255,255,255,0.08);
              border-radius: 10px;
              padding: 9px 11px;
              font-family: "SF Mono", Menlo, monospace;
              font-size: 11px;
              color: rgba(255,255,255,0.78);
              word-break: break-all;
              user-select: all;
            }
            .btn-row { display: flex; align-items: center; gap: 10px; margin-top: 12px; flex-wrap: wrap; }
            button {
              appearance: none; border: none; cursor: pointer;
              border-radius: 999px; padding: 8px 16px;
              font-size: 12.5px; font-weight: 600; font-family: inherit;
              background: #f4f4f6; color: #000;
            }
            button:hover { background: #fff; }
            button.secondary { background: rgba(255,255,255,0.10); color: #fff; border: 1px solid rgba(255,255,255,0.14); }
            button.secondary:hover { background: rgba(255,255,255,0.16); }
            button.done { background: #38d69e; color: #000; }
            .hint { font-size: 11.5px; color: rgba(255,255,255,0.48); }
            .note { font-size: 11.5px; color: rgba(255,255,255,0.42); margin-top: 18px; line-height: 1.5; }
          </style>
        </head>
        <body>
          <main class="wrap">
            <div class="eyebrow">Netwich · Local Extension Setup</div>
            <h1>Add Netwich to \(safeName)</h1>
            <p class="lead">\(safeName) blocks apps from installing local extensions automatically, so this takes 3 quick clicks. Everything stays on this Mac.</p>

            <section class="card">
              <div class="row">
                <div class="num">1</div>
                <div class="content">
                  <div class="title">Open <code>\(safeURL)</code> in a new tab</div>
                  <div class="desc">\(isFirefox ? "Press <code>Cmd+T</code>, press <code>Cmd+V</code>, then hit Return." : "Click Open to jump straight there (macOS asks Automation permission once), or press <code>Cmd+T</code>, <code>Cmd+V</code>, Return.")</div>
                  <div class="btn-row">
                    \(isFirefox ? "" : "<button id=\"open-ext\" type=\"button\">Open \(safeURL)</button>")
                    <button id="copy-url" type="button" class="\(isFirefox ? "" : "secondary")">Copy \(safeURL)</button>
                    <span class="hint" id="url-status"></span>
                  </div>
                </div>
              </div>
            </section>

            <section class="card">
              <div class="row">
                <div class="num">2</div>
                <div class="content">
                  <div class="title">\(step2Title)</div>
                  <div class="desc">\(step2Detail)</div>
                </div>
              </div>
            </section>

            <section class="card">
              <div class="row">
                <div class="num">3</div>
                <div class="content">
                  <div class="title">Load the Netwich extension folder</div>
                  <div class="desc">\(step3Detail)</div>
                  <div class="path-box" id="ext-path">\(safePath)</div>
                  <div class="btn-row">
                    <button id="copy-path" type="button">Copy Extension Folder Path</button>
                    <span class="hint" id="path-status"></span>
                  </div>
                </div>
              </div>
            </section>

            <p class="note">Once loaded, Netwich's Downloads &gt; Browser Extension tab shows a green Connected badge. You only need this extension if you want browser downloads captured automatically; system-wide stacking and pasted URLs work without it.</p>
          </main>
          <script>
            async function copyText(text, btn, statusEl, doneLabel) {
              try {
                await navigator.clipboard.writeText(text);
              } catch (e) {
                const ta = document.createElement('textarea');
                ta.value = text;
                document.body.appendChild(ta);
                ta.select();
                document.execCommand('copy');
                document.body.removeChild(ta);
              }
              btn.classList.add('done');
              btn.textContent = doneLabel;
              if (statusEl) statusEl.textContent = 'Copied to clipboard';
            }
            document.getElementById('copy-url').addEventListener('click', function () {
              copyText(\(Self.jsStringLiteral(target.url)), this, document.getElementById('url-status'), 'Copied URL');
            });
            document.getElementById('copy-path').addEventListener('click', function () {
              copyText(\(Self.jsStringLiteral(folderPath)), this, document.getElementById('path-status'), 'Copied Path');
            });
            const openBtn = document.getElementById('open-ext');
            if (openBtn) {
              openBtn.addEventListener('click', async function () {
                const statusEl = document.getElementById('url-status');
                openBtn.disabled = true;
                if (statusEl) statusEl.textContent = 'Opening...';
                try {
                  const res = await fetch('/open-extensions', {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ browser: \(Self.jsStringLiteral(browserKey)), token: \(Self.jsStringLiteral(installToken)) })
                  });
                  const data = await res.json();
                  if (data.status === 'opened') {
                    openBtn.classList.add('done');
                    openBtn.textContent = 'Opened';
                    if (statusEl) statusEl.textContent = 'Opened in a new tab';
                  } else if (data.status === 'denied') {
                    if (statusEl) statusEl.textContent = 'Allow in System Settings > Automation, or press Cmd+T, Cmd+V';
                  } else {
                    if (statusEl) statusEl.textContent = 'Copied fallback: press Cmd+T, Cmd+V';
                  }
                } catch (e) {
                  if (statusEl) statusEl.textContent = 'Could not reach Netwich';
                } finally {
                  openBtn.disabled = false;
                }
              });
            }
          </script>
        </body>
        </html>
        """

        let headers = "Content-Type: text/html; charset=utf-8\r\n"
            + "Content-Security-Policy: default-src 'none'; connect-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'\r\n"
            + "Cache-Control: no-store\r\n"
        send(socket: clientSock, status: "200 OK", headers: headers, body: Data(html.utf8))
    }

    private func isAllowedInstallOrigin(_ request: HTTPRequest) -> Bool {
        if let fetchSite = request.headers["sec-fetch-site"]?.lowercased(),
           fetchSite != "same-origin" && fetchSite != "none" {
            return false
        }
        guard let origin = request.origin, !origin.isEmpty else { return true }
        guard let port = activePort else { return false }
        return origin.lowercased() == "http://127.0.0.1:\(port)"
    }

    private func handleOpenExtensions(socket clientSock: Int32, body: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let browser = json["browser"] as? String,
              let token = json["token"] as? String,
              Self.constantTimeEquals(token, installToken) else {
            send(socket: clientSock, status: "403 Forbidden", headers: "Cache-Control: no-store\r\n", body: Data("{\"error\":\"invalid_token\"}".utf8))
            return
        }
        let status = openExtensionsHandler?(browser.lowercased()) ?? "unavailable"
        sendJSONString(socket: clientSock, cors: "Cache-Control: no-store\r\n", json: "{\"status\":\(Self.jsStringLiteral(status))}")
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    private static func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let encoded = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return encoded
    }

    private func sendJSON<T: Encodable>(socket: Int32, cors: String, value: T) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(value),
              let json = String(data: data, encoding: .utf8) else {
            sendJSONString(socket: socket, cors: cors, json: "{}")
            return
        }
        sendJSONString(socket: socket, cors: cors, json: json)
    }

    private func sendJSONString(socket: Int32, cors: String, json: String) {
        send(
            socket: socket,
            status: "200 OK",
            headers: cors + "Content-Type: application/json; charset=utf-8\r\n",
            body: Data(json.utf8)
        )
    }

    private func send(socket: Int32, status: String, headers: String, body: Data) {
        var response = "HTTP/1.1 \(status)\r\n"
        response += headers
        response += "Content-Length: \(body.count)\r\n"
        response += "Connection: close\r\n\r\n"

        var payload = Data(response.utf8)
        payload.append(body)

        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                let written = Darwin.send(socket, base.advanced(by: sent), payload.count - sent, 0)
                if written <= 0 { return }
                sent += written
            }
        }
    }
}
