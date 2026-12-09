import AppKit
import Foundation
import Network
import Security

/// Snapshot of a SideTerm tab/pane returned to MCP & REST API clients.
struct PaneSnapshot: Codable, Sendable {
    let tabId: String
    let paneId: String
    let tabIndex: Int
    let title: String
    let workingDirectory: String
    let isActiveTab: Bool
    let isFocusedPane: Bool
}

/// Bridge protocol implemented by `AppDelegate` so `MCPServer` can control SideTerm on the main actor.
@MainActor
protocol SideTermControlDelegate: AnyObject {
    func mcpListPanes() -> [PaneSnapshot]
    func mcpReadOutput(paneID: UUID?, maxLines: Int) -> String?
    func mcpRunCommand(_ command: String, paneID: UUID?, newTab: Bool, showPanel: Bool) -> PaneSnapshot?
    func mcpSendKeys(text: String?, controlKey: String?, paneID: UUID?) -> Bool
    func mcpNewTab(directory: String?) -> PaneSnapshot?
    func mcpSplitPane(isVertical: Bool) -> PaneSnapshot?
    func mcpClosePane(paneID: UUID?) -> Bool
    func mcpSetPanelVisibility(show: Bool)
    func mcpSetPinned(_ pinned: Bool)
    func mcpRequestCommandApproval(command: String) -> Bool
}

/// Localhost-only universal MCP (Streamable HTTP JSON-RPC 2.0) + REST API server embedded inside SideTerm.
/// Supports any MCP client (via `http://127.0.0.1:<port>/mcp` or `SideTerm --mcp` stdio bridge) as well as plain HTTP/curl.
@MainActor
final class MCPServer: ObservableObject {
    static let shared = MCPServer()

    enum Status: Equatable {
        case stopped
        case listening(port: UInt16)
        case failed(String)
    }

    @Published private(set) var status: Status = .stopped

    weak var controlDelegate: SideTermControlDelegate?

    private var listener: NWListener?
    private let networkQueue = DispatchQueue(label: "com.arbonomous.sideterm.mcp", qos: .userInitiated)
    private var activePort: UInt16 = 0

    private init() {}

    func syncConfiguration(enabled: Bool, port: Int) {
        let clampedPort = UInt16(min(max(port, 1024), 65535))
        if !enabled {
            stop()
            return
        }
        if listener != nil, activePort == clampedPort {
            return
        }
        start(port: clampedPort)
    }

    func start(port: UInt16) {
        stop()

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: .ipv4(.loopback),
                port: NWEndpoint.Port(rawValue: port)!
            )

            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] newState in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch newState {
                    case .ready:
                        self.status = .listening(port: port)
                    case .failed(let error):
                        self.status = .failed(error.localizedDescription)
                        self.listener?.cancel()
                        self.listener = nil
                    case .cancelled:
                        if case .listening = self.status {
                            self.status = .stopped
                        }
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            listener = newListener
            activePort = port
            newListener.start(queue: networkQueue)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        activePort = 0
        status = .stopped
    }

    // MARK: - HTTP Connection Handling

    nonisolated private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue.global(qos: .userInitiated))
        receiveHTTPRequest(on: connection, accumulated: Data())
    }

    nonisolated private func receiveHTTPRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var buffer = accumulated
            if let data {
                buffer.append(data)
            }

            if let parsed = Self.parseHTTPRequest(from: buffer) {
                Task { @MainActor [weak self] in
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    let response = await self.routeHTTPRequest(parsed)
                    Self.sendHTTPResponse(response, on: connection)
                }
                return
            }

            if isComplete || buffer.count > 4 * 1024 * 1024 {
                connection.cancel()
                return
            }

            self.receiveHTTPRequest(on: connection, accumulated: buffer)
        }
    }

    private struct HTTPRequest: Sendable {
        let method: String
        let path: String
        let queryItems: [String: String]
        let headers: [String: String]
        let body: Data
    }

    private struct HTTPResponse: Sendable {
        let statusCode: Int
        let statusText: String
        let contentType: String
        let body: Data

        static func json(_ object: Any, statusCode: Int = 200, statusText: String = "OK") -> HTTPResponse {
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
            return HTTPResponse(statusCode: statusCode, statusText: statusText, contentType: "application/json", body: data)
        }

        static func empty(statusCode: Int = 202, statusText: String = "Accepted") -> HTTPResponse {
            HTTPResponse(statusCode: statusCode, statusText: statusText, contentType: "application/json", body: Data())
        }
    }

    nonisolated private static func parseHTTPRequest(from data: Data) -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else { return nil }

        let headerData = data[..<headerRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerRange.upperBound
        let availableBodyCount = data.count - bodyStart
        guard availableBodyCount >= contentLength else { return nil }

        let body = data[bodyStart..<(bodyStart + contentLength)]
        let components = URLComponents(string: "http://localhost" + rawTarget)
        let path = components?.path ?? rawTarget
        var queryItems: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            queryItems[item.name] = item.value ?? ""
        }

        return HTTPRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            headers: headers,
            body: Data(body)
        )
    }

    nonisolated private static func sendHTTPResponse(_ response: HTTPResponse, on connection: NWConnection) {
        var header = "HTTP/1.1 \(response.statusCode) \(response.statusText)\r\n"
        header += "Content-Type: \(response.contentType); charset=utf-8\r\n"
        header += "Content-Length: \(response.body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "X-Content-Type-Options: nosniff\r\n"
        header += "Connection: close\r\n\r\n"

        var payload = Data(header.utf8)
        payload.append(response.body)

        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Routing & Auth

    private func routeHTTPRequest(_ request: HTTPRequest) async -> HTTPResponse {
        // Block any cross-origin browser requests and DNS-rebinding probes.
        if request.headers["origin"] != nil {
            return .json(
                ["error": "Cross-origin browser requests are forbidden."],
                statusCode: 403,
                statusText: "Forbidden"
            )
        }

        guard Self.isLocalhostHost(request.headers["host"]) else {
            return .json(
                ["error": "Invalid Host header. Localhost only."],
                statusCode: 403,
                statusText: "Forbidden"
            )
        }

        if request.method == "OPTIONS" {
            return .json(
                ["error": "Method Not Allowed"],
                statusCode: 405,
                statusText: "Method Not Allowed"
            )
        }

        if request.method == "GET", request.path == "/health" {
            return .json([
                "status": "ok",
                "app": "SideTerm"
            ])
        }

        guard isAuthorized(request.headers) else {
            return .json(
                ["error": "Unauthorized. Pass Authorization: Bearer <token> from SideTerm Settings."],
                statusCode: 401,
                statusText: "Unauthorized"
            )
        }

        // Standard MCP Streamable HTTP endpoint (JSON-RPC 2.0)
        if request.method == "POST", request.path == "/mcp" {
            return await handleMCPJSONRPC(request.body)
        }

        // Plain REST API endpoints for scripts / curl / non-MCP agents
        switch (request.method, request.path) {
        case ("GET", "/api/tabs"):
            let panes = controlDelegate?.mcpListPanes() ?? []
            return .json(["panes": encodeSnapshots(panes)])

        case ("GET", "/api/output"):
            let paneID = request.queryItems["paneId"].flatMap(UUID.init(uuidString:))
            let lines = Int(request.queryItems["lines"] ?? "100") ?? 100
            let output = controlDelegate?.mcpReadOutput(paneID: paneID, maxLines: lines) ?? ""
            return .json(["output": output])

        case ("POST", "/api/command"):
            let args = parseJSONObject(request.body)
            let result = await executeTool(name: "sideterm_run_command", arguments: args)
            return .json(result.payload, statusCode: result.isError ? 400 : 200, statusText: result.isError ? "Bad Request" : "OK")

        case ("POST", "/api/keys"):
            let args = parseJSONObject(request.body)
            let result = await executeTool(name: "sideterm_send_keys", arguments: args)
            return .json(result.payload, statusCode: result.isError ? 400 : 200, statusText: result.isError ? "Bad Request" : "OK")

        case ("POST", "/api/panel"):
            let args = parseJSONObject(request.body)
            let action = (args["action"] as? String)?.lowercased() ?? "show"
            switch action {
            case "show":
                controlDelegate?.mcpSetPanelVisibility(show: true)
            case "hide":
                controlDelegate?.mcpSetPanelVisibility(show: false)
            case "pin":
                controlDelegate?.mcpSetPinned(true)
            case "unpin":
                controlDelegate?.mcpSetPinned(false)
            default:
                return .json(["error": "Unknown panel action: \(action)"], statusCode: 400, statusText: "Bad Request")
            }
            return .json(["ok": true, "action": action])

        default:
            return .json(["error": "Not found: \(request.method) \(request.path)"], statusCode: 404, statusText: "Not Found")
        }
    }

    nonisolated private static func isLocalhostHost(_ host: String?) -> Bool {
        guard let host else { return true }
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }

        let allowedHosts = ["127.0.0.1", "localhost", "[::1]"]
        if allowedHosts.contains(trimmed) {
            return true
        }
        for allowed in allowedHosts {
            let prefix = allowed + ":"
            if trimmed.hasPrefix(prefix) {
                let portPart = trimmed.dropFirst(prefix.count)
                return !portPart.isEmpty && portPart.allSatisfy { $0.isASCII && $0.isNumber }
            }
        }
        return false
    }

    nonisolated private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let lhsBytes = Array(lhs.utf8)
        let rhsBytes = Array(rhs.utf8)
        guard !lhsBytes.isEmpty, lhsBytes.count == rhsBytes.count else {
            return false
        }
        var diff: UInt8 = 0
        for i in 0..<lhsBytes.count {
            diff |= lhsBytes[i] ^ rhsBytes[i]
        }
        return diff == 0
    }

    private func isAuthorized(_ headers: [String: String]) -> Bool {
        let expected = SideTermDefaults.mcpToken
        guard let auth = headers["authorization"] else { return false }
        let prefix = "Bearer "
        guard auth.hasPrefix(prefix) else { return false }
        let provided = String(auth.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        return Self.constantTimeEquals(provided, expected)
    }

    private func parseJSONObject(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    // MARK: - MCP JSON-RPC 2.0

    private func handleMCPJSONRPC(_ body: Data) async -> HTTPResponse {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let method = json["method"] as? String else {
            return .json([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32700, "message": "Invalid JSON-RPC request"]
            ], statusCode: 400, statusText: "Bad Request")
        }

        let requestID = json["id"]
        let params = json["params"] as? [String: Any] ?? [:]

        // JSON-RPC notifications have no "id"
        if requestID == nil {
            return .empty(statusCode: 202, statusText: "Accepted")
        }

        let idValue = requestID ?? NSNull()

        switch method {
        case "initialize":
            return .json([
                "jsonrpc": "2.0",
                "id": idValue,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [
                        "tools": ["listChanged": false]
                    ],
                    "serverInfo": [
                        "name": "SideTerm",
                        "version": AppUpdater.shared.installedVersion
                    ]
                ]
            ])

        case "ping":
            return .json([
                "jsonrpc": "2.0",
                "id": idValue,
                "result": [:]
            ])

        case "tools/list":
            return .json([
                "jsonrpc": "2.0",
                "id": idValue,
                "result": [
                    "tools": Self.mcpToolDefinitions
                ]
            ])

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return .json([
                    "jsonrpc": "2.0",
                    "id": idValue,
                    "error": ["code": -32602, "message": "Missing tool name"]
                ])
            }
            let toolArgs = params["arguments"] as? [String: Any] ?? [:]
            let result = await executeTool(name: toolName, arguments: toolArgs)
            return .json([
                "jsonrpc": "2.0",
                "id": idValue,
                "result": [
                    "content": [
                        ["type": "text", "text": result.text]
                    ],
                    "isError": result.isError
                ]
            ])

        default:
            return .json([
                "jsonrpc": "2.0",
                "id": idValue,
                "error": ["code": -32601, "message": "Method not found: \(method)"]
            ])
        }
    }

    // MARK: - Tool Execution

    private struct ToolResult {
        let text: String
        let payload: [String: Any]
        let isError: Bool
    }

    private func executeTool(name: String, arguments: [String: Any]) async -> ToolResult {
        guard let delegate = controlDelegate else {
            return ToolResult(text: "SideTerm control delegate unavailable.", payload: ["error": "Unavailable"], isError: true)
        }

        switch name {
        case "sideterm_list_tabs":
            let panes = delegate.mcpListPanes()
            let encoded = encodeSnapshots(panes)
            return ToolResult(
                text: prettyJSON(["panes": encoded]),
                payload: ["panes": encoded],
                isError: false
            )

        case "sideterm_read_output":
            let paneID = (arguments["paneId"] as? String).flatMap(UUID.init(uuidString:))
            let maxLines = min(max((arguments["lines"] as? Int) ?? 100, 1), 2000)
            guard let output = delegate.mcpReadOutput(paneID: paneID, maxLines: maxLines) else {
                return ToolResult(text: "No matching terminal pane found.", payload: ["error": "Pane not found"], isError: true)
            }
            return ToolResult(text: output, payload: ["output": output], isError: false)

        case "sideterm_run_command":
            guard let command = (arguments["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !command.isEmpty else {
                return ToolResult(text: "Missing required parameter: command", payload: ["error": "Missing command"], isError: true)
            }

            if SideTermDefaults.mcpRequireApproval {
                let approved = delegate.mcpRequestCommandApproval(command: command)
                if !approved {
                    return ToolResult(
                        text: "Command denied by user: \(command)",
                        payload: ["error": "Denied by user"],
                        isError: true
                    )
                }
            }

            let paneID = (arguments["paneId"] as? String).flatMap(UUID.init(uuidString:))
            let newTab = (arguments["newTab"] as? Bool) ?? false
            let showPanel = (arguments["showPanel"] as? Bool) ?? true
            let waitSeconds = min(max((arguments["waitSeconds"] as? Double) ?? 1.2, 0), 10.0)

            guard let snapshot = delegate.mcpRunCommand(command, paneID: paneID, newTab: newTab, showPanel: showPanel) else {
                return ToolResult(text: "Failed to run command in SideTerm.", payload: ["error": "Execution failed"], isError: true)
            }

            if waitSeconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
            }

            let output = delegate.mcpReadOutput(paneID: UUID(uuidString: snapshot.paneId), maxLines: 80) ?? ""
            let responseObj: [String: Any] = [
                "paneId": snapshot.paneId,
                "tabId": snapshot.tabId,
                "command": command,
                "output": output
            ]
            return ToolResult(text: prettyJSON(responseObj), payload: responseObj, isError: false)

        case "sideterm_send_keys":
            let text = arguments["text"] as? String
            let controlKey = arguments["controlKey"] as? String
            let paneID = (arguments["paneId"] as? String).flatMap(UUID.init(uuidString:))
            guard text != nil || controlKey != nil else {
                return ToolResult(text: "Provide either 'text' or 'controlKey'.", payload: ["error": "Missing input"], isError: true)
            }
            if SideTermDefaults.mcpRequireApproval {
                let summary = controlKey ?? text ?? ""
                if !delegate.mcpRequestCommandApproval(command: "Send keys: \(summary)") {
                    return ToolResult(text: "Input denied by user.", payload: ["error": "Denied by user"], isError: true)
                }
            }
            let ok = delegate.mcpSendKeys(text: text, controlKey: controlKey, paneID: paneID)
            return ToolResult(
                text: ok ? "Keys sent." : "No active terminal pane.",
                payload: ["ok": ok],
                isError: !ok
            )

        case "sideterm_new_tab":
            let directory = arguments["directory"] as? String
            guard let snapshot = delegate.mcpNewTab(directory: directory) else {
                return ToolResult(text: "Failed to create tab.", payload: ["error": "Failed"], isError: true)
            }
            let obj = encodeSnapshot(snapshot)
            return ToolResult(text: prettyJSON(obj), payload: obj, isError: false)

        case "sideterm_split_pane":
            let orientation = (arguments["orientation"] as? String)?.lowercased() ?? "horizontal"
            let isVertical = (orientation != "vertical")
            guard let snapshot = delegate.mcpSplitPane(isVertical: isVertical) else {
                return ToolResult(text: "Failed to split pane.", payload: ["error": "Failed"], isError: true)
            }
            let obj = encodeSnapshot(snapshot)
            return ToolResult(text: prettyJSON(obj), payload: obj, isError: false)

        case "sideterm_close_pane":
            let paneID = (arguments["paneId"] as? String).flatMap(UUID.init(uuidString:))
            let ok = delegate.mcpClosePane(paneID: paneID)
            return ToolResult(text: ok ? "Closed pane." : "Pane not found.", payload: ["ok": ok], isError: !ok)

        case "sideterm_show_panel":
            delegate.mcpSetPanelVisibility(show: true)
            return ToolResult(text: "SideTerm panel shown.", payload: ["visible": true], isError: false)

        case "sideterm_hide_panel":
            delegate.mcpSetPanelVisibility(show: false)
            return ToolResult(text: "SideTerm panel hidden.", payload: ["visible": false], isError: false)

        case "sideterm_set_pin":
            let pinned = (arguments["pinned"] as? Bool) ?? true
            delegate.mcpSetPinned(pinned)
            return ToolResult(text: pinned ? "SideTerm pinned." : "SideTerm unpinned.", payload: ["pinned": pinned], isError: false)

        default:
            return ToolResult(text: "Unknown tool: \(name)", payload: ["error": "Unknown tool"], isError: true)
        }
    }

    private func encodeSnapshot(_ s: PaneSnapshot) -> [String: Any] {
        [
            "tabId": s.tabId,
            "paneId": s.paneId,
            "tabIndex": s.tabIndex,
            "title": s.title,
            "workingDirectory": s.workingDirectory,
            "isActiveTab": s.isActiveTab,
            "isFocusedPane": s.isFocusedPane
        ]
    }

    private func encodeSnapshots(_ list: [PaneSnapshot]) -> [[String: Any]] {
        list.map(encodeSnapshot)
    }

    private func prettyJSON(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    // MARK: - MCP Tool Schema Definitions

    private static let mcpToolDefinitions: [[String: Any]] = [
        [
            "name": "sideterm_list_tabs",
            "description": "List all open SideTerm tabs and split panes with their IDs, titles, working directories, and focus state.",
            "inputSchema": [
                "type": "object",
                "properties": [:] as [String: Any]
            ]
        ],
        [
            "name": "sideterm_read_output",
            "description": "Read the latest lines of live terminal output/scrollback from a SideTerm pane (defaults to the active pane).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "paneId": ["type": "string", "description": "Optional pane UUID from sideterm_list_tabs."],
                    "lines": ["type": "integer", "description": "Number of recent lines to return (default 100, max 2000)."]
                ]
            ]
        ],
        [
            "name": "sideterm_run_command",
            "description": "Run a shell command visibly inside SideTerm and return recent terminal output.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "command": ["type": "string", "description": "Shell command to execute."],
                    "paneId": ["type": "string", "description": "Optional target pane UUID."],
                    "newTab": ["type": "boolean", "description": "If true, opens a new tab before running the command."],
                    "showPanel": ["type": "boolean", "description": "If true (default), slides SideTerm open so the user can watch."],
                    "waitSeconds": ["type": "number", "description": "Seconds to wait before capturing output (default 1.2, max 10)."]
                ],
                "required": ["command"]
            ]
        ],
        [
            "name": "sideterm_send_keys",
            "description": "Send interactive text or control keys (ctrl+c, ctrl+d, ctrl+z, ctrl+l, enter, escape) to a SideTerm pane.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": ["type": "string", "description": "Raw text to type into the terminal."],
                    "controlKey": ["type": "string", "description": "Control key: ctrl+c, ctrl+d, ctrl+z, ctrl+l, enter, or escape."],
                    "paneId": ["type": "string", "description": "Optional target pane UUID."]
                ]
            ]
        ],
        [
            "name": "sideterm_new_tab",
            "description": "Open a new terminal tab in SideTerm.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "directory": ["type": "string", "description": "Optional starting directory path (defaults to ~)."]
                ]
            ]
        ],
        [
            "name": "sideterm_split_pane",
            "description": "Split the currently focused SideTerm pane horizontally (side-by-side) or vertically (top/bottom).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "orientation": [
                        "type": "string",
                        "enum": ["horizontal", "vertical"],
                        "description": "horizontal (side-by-side) or vertical (top/bottom)."
                    ]
                ]
            ]
        ],
        [
            "name": "sideterm_close_pane",
            "description": "Close a SideTerm pane (or its tab if it is the last pane).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "paneId": ["type": "string", "description": "Optional pane UUID (defaults to active pane)."]
                ]
            ]
        ],
        [
            "name": "sideterm_show_panel",
            "description": "Slide the SideTerm terminal drawer open on screen.",
            "inputSchema": [
                "type": "object",
                "properties": [:] as [String: Any]
            ]
        ],
        [
            "name": "sideterm_hide_panel",
            "description": "Slide the SideTerm terminal drawer closed.",
            "inputSchema": [
                "type": "object",
                "properties": [:] as [String: Any]
            ]
        ],
        [
            "name": "sideterm_set_pin",
            "description": "Pin or unpin the SideTerm drawer so it stays open or auto-hides.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "pinned": ["type": "boolean", "description": "True to pin, false to unpin."]
                ],
                "required": ["pinned"]
            ]
        ]
    ]

    /// Generates a cryptographically random 64-character (256-bit) hex token.
    nonisolated static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Persists the MCP Bearer token in macOS Keychain (with a 0600 Application Support fallback if Keychain is unavailable)
/// and automatically migrates/clears any legacy UserDefaults entry.
enum MCPTokenStore {
    private static let service = "com.arbonomous.sideterm.mcp"
    private static let account = "bearer-token"

    static func loadOrCreateToken() -> String {
        var result: AnyObject?
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecSuccess,
           let data = result as? Data,
           let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            UserDefaults.standard.removeObject(forKey: SideTermDefaults.mcpTokenKey)
            return token
        }

        if status == errSecItemNotFound {
            let legacy = UserDefaults.standard.string(forKey: SideTermDefaults.mcpTokenKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let token = (legacy?.isEmpty == false) ? legacy! : MCPServer.generateToken()
            saveToken(token)
            return token
        }

        // Keychain returned an unexpected status (e.g., ACL/headless environment); use 0600 fallback file.
        if let fallback = readFallbackTokenFile() {
            UserDefaults.standard.removeObject(forKey: SideTermDefaults.mcpTokenKey)
            return fallback
        }

        let legacy = UserDefaults.standard.string(forKey: SideTermDefaults.mcpTokenKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let token = (legacy?.isEmpty == false) ? legacy! : MCPServer.generateToken()
        UserDefaults.standard.removeObject(forKey: SideTermDefaults.mcpTokenKey)
        writeFallbackTokenFile(token)
        return token
    }

    static func saveToken(_ token: String) {
        UserDefaults.standard.removeObject(forKey: SideTermDefaults.mcpTokenKey)

        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        guard let data = token.data(using: .utf8) else { return }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecSuccess {
            removeFallbackTokenFile()
        } else {
            writeFallbackTokenFile(token)
        }
    }

    @discardableResult
    static func regenerateToken() -> String {
        let token = MCPServer.generateToken()
        saveToken(token)
        return token
    }

    // MARK: - 0600 Fallback Storage

    private static func fallbackTokenURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SideTerm", isDirectory: true)
            .appendingPathComponent(".mcp_token", isDirectory: false)
    }

    private static func readFallbackTokenFile() -> String? {
        guard let url = fallbackTokenURL(),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func writeFallbackTokenFile(_ token: String) {
        guard let fileURL = fallbackTokenURL() else { return }
        let dirURL = fileURL.deletingLastPathComponent()
        let fm = FileManager.default
        try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dirURL.path)
        try? token.write(to: fileURL, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func removeFallbackTokenFile() {
        guard let url = fallbackTokenURL() else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Universal stdio-to-HTTP MCP bridge invoked when launching `SideTerm --mcp`.
/// Allows any stdio-based MCP client (Claude Desktop, Cursor, Claude Code, Windsurf, Zed, Codex, etc.)
/// to connect to the live running SideTerm app with zero Node.js or Python dependencies.
enum MCPStdioBridge {
    static func run() {
        SideTermDefaults.registerDefaults()
        let port = SideTermDefaults.mcpPort
        let token = SideTermDefaults.mcpToken
        let endpoint = URL(string: "http://127.0.0.1:\(port)/mcp")!

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: sessionConfig)

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let requestData = trimmed.data(using: .utf8) else {
                continue
            }

            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.httpBody = requestData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let semaphore = DispatchSemaphore(value: 0)
            var responseData: Data?
            var responseStatus = 0
            var responseError: Error?

            let task = session.dataTask(with: request) { data, response, error in
                responseData = data
                responseStatus = (response as? HTTPURLResponse)?.statusCode ?? 0
                responseError = error
                semaphore.signal()
            }
            task.resume()
            semaphore.wait()

            // Notifications (202 Accepted with empty body) produce no stdout message.
            if responseStatus == 202, (responseData?.isEmpty ?? true) {
                continue
            }

            if let data = responseData, !data.isEmpty, let text = String(data: data, encoding: .utf8) {
                FileHandle.standardOutput.write(Data((text + "\n").utf8))
            } else {
                // Return a valid JSON-RPC error if SideTerm.app isn't running yet.
                let reqObj = (try? JSONSerialization.jsonObject(with: requestData)) as? [String: Any]
                if let id = reqObj?["id"] {
                    let message = responseError?.localizedDescription
                        ?? "SideTerm is not running or its MCP server is disabled. Open SideTerm and enable MCP in Settings."
                    let errPayload: [String: Any] = [
                        "jsonrpc": "2.0",
                        "id": id,
                        "error": ["code": -32000, "message": message]
                    ]
                    if let errData = try? JSONSerialization.data(withJSONObject: errPayload),
                       let errText = String(data: errData, encoding: .utf8) {
                        FileHandle.standardOutput.write(Data((errText + "\n").utf8))
                    }
                }
            }
        }
    }
}
