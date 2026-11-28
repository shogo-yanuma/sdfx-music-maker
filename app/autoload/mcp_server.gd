extends Node
## MCP サーバー（Streamable HTTP の最小限: POST /mcp に JSON-RPC を受けて JSON で返す）。
## 自分の PC（127.0.0.1）からだけ受け付ける。ブラウザ経由の呼び出し（他サイトの Origin）は断る。
## ツールの中身は McpTools。設定（オンオフ・ポート）は AppSettings の "mcp"。
##
## Claude Code への登録: claude mcp add --transport http --scope user sdfx-music-maker http://127.0.0.1:<port>/mcp

signal status_changed
signal tool_called(name: String, ok: bool) ## ステータスバーに出す用

const DEFAULT_PORT := 47820
const SERVER_NAME := "sdfx-music-maker"
const SERVER_VERSION := "0.11.0"
const SUPPORTED_VERSIONS := ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
const MAX_REQUEST := 8 * 1024 * 1024
const INSTRUCTIONS := "SDFX Music Maker（SoundFreaX 用の DAW）を操作する。最初に get_project で曲の構成と tick の単位（ppq・ticks_per_bar）を確かめ、" \
	+ "部品は get_catalog で調べる。曲の作り方: チャンネル（楽器）を作り、パターンにノートを書き、プレイリストにクリップを並べる（SONG で再生される）。" \
	+ "操作はすべてアプリの画面に反映され、ユーザーは Ctrl+Z（undo ツール）で戻せる。"

var enabled := false
var port := DEFAULT_PORT
var error := "" ## 起動に失敗したときの理由
var tools: McpTools

var _server: TCPServer
var _conns: Array = [] # [{peer: StreamPeerTCP, buf: PackedByteArray, busy: bool}]


func _ready() -> void:
	tools = McpTools.new(get_tree())
	port = int(AppSettings.get_value("mcp", "port", DEFAULT_PORT))
	if bool(AppSettings.get_value("mcp", "enabled", false)):
		start()


func _exit_tree() -> void:
	stop()


func is_running() -> bool:
	return _server != null and _server.is_listening()


func url() -> String:
	return "http://127.0.0.1:%d/mcp" % port


func claude_command() -> String:
	return "claude mcp add --transport http --scope user %s %s" % [SERVER_NAME, url()]


## オンオフを切り替えて設定に残す
func set_enabled(p_on: bool) -> void:
	AppSettings.set_value("mcp", "enabled", p_on)
	if p_on:
		start()
	else:
		stop()


func start(p_port := -1) -> bool:
	stop()
	if p_port > 0:
		port = p_port
	_server = TCPServer.new()
	var err := _server.listen(port, "127.0.0.1")
	if err != OK:
		error = "ポート %d を開けませんでした（%s）。ほかのアプリが使っているかもしれません" % [port, error_string(err)]
		_server = null
		enabled = false
	else:
		error = ""
		enabled = true
	status_changed.emit()
	return enabled


func stop() -> void:
	for c in _conns:
		c.peer.disconnect_from_host()
	_conns.clear()
	if _server:
		_server.stop()
		_server = null
	enabled = false
	status_changed.emit()


# ------------------------------------------------------------
# HTTP
# ------------------------------------------------------------

func _process(_delta: float) -> void:
	if _server == null:
		return
	while _server.is_connection_available():
		var peer := _server.take_connection()
		_conns.append({"peer": peer, "buf": PackedByteArray(), "busy": false})
	for c in _conns.duplicate():
		var peer: StreamPeerTCP = c.peer
		peer.poll()
		var st := peer.get_status()
		if st != StreamPeerTCP.STATUS_CONNECTED:
			_conns.erase(c)
			continue
		if c.busy:
			continue
		var n := peer.get_available_bytes()
		if n > 0:
			var got := peer.get_data(n)
			if got[0] == OK:
				c.buf.append_array(got[1])
		_try_handle(c)


func _try_handle(c: Dictionary) -> void:
	var buf: PackedByteArray = c.buf
	if buf.size() > MAX_REQUEST:
		_respond(c, 413, "")
		return
	var head_end := _find(buf, "\r\n\r\n".to_ascii_buffer())
	if head_end < 0:
		return
	var head := buf.slice(0, head_end).get_string_from_utf8()
	var lines := head.split("\r\n")
	var req_line := lines[0].split(" ")
	if req_line.size() < 2:
		_respond(c, 400, "")
		return
	var headers := {}
	for i in range(1, lines.size()):
		var colon := lines[i].find(":")
		if colon > 0:
			headers[lines[i].substr(0, colon).strip_edges().to_lower()] = lines[i].substr(colon + 1).strip_edges()
	var length := int(headers.get("content-length", "0"))
	if buf.size() < head_end + 4 + length:
		return # 本文の残りを待つ
	var body := buf.slice(head_end + 4, head_end + 4 + length).get_string_from_utf8()
	c.buf = PackedByteArray()
	var method := req_line[0]
	var path := req_line[1].split("?")[0]
	if not _origin_ok(headers.get("origin", "")):
		_respond(c, 403, _rpc_error(null, -32600, "この Origin からは受け付けません"))
		return
	if path != "/mcp" and path != "/":
		_respond(c, 404, "")
		return
	match method:
		"POST":
			c.busy = true
			_handle_post(c, body)
		"GET":
			_respond(c, 405, "", {"Allow": "POST"}) # サーバーからの通知（SSE）は使わない
		"DELETE":
			_respond(c, 200, "")
		"OPTIONS":
			_respond(c, 204, "", {"Allow": "POST, GET, DELETE"})
		_:
			_respond(c, 405, "", {"Allow": "POST"})


## ブラウザからの呼び出し（DNS リバインディング）を防ぐ: Origin があれば localhost だけ許す
func _origin_ok(p_origin: String) -> bool:
	if p_origin.is_empty() or p_origin == "null":
		return p_origin.is_empty()
	var host := p_origin.split("://")[-1].split(":")[0].split("/")[0]
	return host in ["127.0.0.1", "localhost", "[::1]"]


func _find(p_buf: PackedByteArray, p_needle: PackedByteArray) -> int:
	var n := p_needle.size()
	for i in range(0, p_buf.size() - n + 1):
		var ok := true
		for j in n:
			if p_buf[i + j] != p_needle[j]:
				ok = false
				break
		if ok:
			return i
	return -1


func _respond(c: Dictionary, p_status: int, p_body: String, p_headers := {}) -> void:
	const REASONS := {200: "OK", 202: "Accepted", 204: "No Content", 400: "Bad Request", 403: "Forbidden", 404: "Not Found",
		405: "Method Not Allowed", 413: "Payload Too Large", 500: "Internal Server Error"}
	var bytes := p_body.to_utf8_buffer()
	var head := "HTTP/1.1 %d %s\r\n" % [p_status, REASONS.get(p_status, "OK")]
	if not bytes.is_empty():
		head += "Content-Type: application/json\r\n"
	head += "Content-Length: %d\r\nConnection: close\r\n" % bytes.size()
	for k in p_headers:
		head += "%s: %s\r\n" % [k, p_headers[k]]
	head += "\r\n"
	var peer: StreamPeerTCP = c.peer
	var out := head.to_utf8_buffer()
	out.append_array(bytes)
	peer.put_data(out)
	peer.disconnect_from_host()
	_conns.erase(c)


# ------------------------------------------------------------
# JSON-RPC / MCP
# ------------------------------------------------------------

func _handle_post(c: Dictionary, p_body: String) -> void:
	var msg = JSON.parse_string(p_body)
	if msg == null:
		_respond(c, 400, _rpc_error(null, -32700, "JSON を読めません"))
		return
	if typeof(msg) == TYPE_ARRAY:
		var out := []
		for m in msg:
			var r = await handle_message(m)
			if r != null:
				out.append(r)
		if out.is_empty():
			_respond(c, 202, "")
		else:
			_respond(c, 200, JSON.stringify(out))
		return
	var res = await handle_message(msg)
	if res == null:
		_respond(c, 202, "") # 通知・レスポンスには本文を返さない
	else:
		_respond(c, 200, JSON.stringify(res))


## JSON-RPC のメッセージ 1 つを処理する。通知（id なし）なら null（テストからも呼ぶ）
func handle_message(p_msg) -> Variant:
	if typeof(p_msg) != TYPE_DICTIONARY:
		return _rpc_error_dict(null, -32600, "リクエストの形が違います")
	var id = p_msg.get("id")
	if typeof(id) == TYPE_FLOAT and is_equal_approx(id, roundf(id)):
		id = int(id) # JSON の数値は float になるので、送られてきた形（整数）に戻す
	var method := str(p_msg.get("method", ""))
	var params: Dictionary = p_msg.get("params", {}) if typeof(p_msg.get("params", {})) == TYPE_DICTIONARY else {}
	if not p_msg.has("id"):
		return null # notifications/initialized など
	match method:
		"initialize":
			var want := str(params.get("protocolVersion", SUPPORTED_VERSIONS[0]))
			return _result(id, {
				"protocolVersion": want if SUPPORTED_VERSIONS.has(want) else SUPPORTED_VERSIONS[0],
				"capabilities": {"tools": {"listChanged": false}},
				"serverInfo": {"name": SERVER_NAME, "title": "SDFX Music Maker", "version": SERVER_VERSION},
				"instructions": INSTRUCTIONS,
			})
		"ping":
			return _result(id, {})
		"tools/list":
			return _result(id, {"tools": tools.definitions()})
		"tools/call":
			var name := str(params.get("name", ""))
			var args: Dictionary = params.get("arguments", {}) if typeof(params.get("arguments", {})) == TYPE_DICTIONARY else {}
			var r: Dictionary = await tools.call_tool(name, args)
			var failed := r.has("error")
			tool_called.emit(name, not failed)
			return _result(id, {
				"content": [{"type": "text", "text": str(r.error) if failed else JSON.stringify(r, "  ")}],
				"isError": failed,
			})
		"resources/list":
			return _result(id, {"resources": []})
		"prompts/list":
			return _result(id, {"prompts": []})
	return _rpc_error_dict(id, -32601, "知らないメソッドです: %s" % method)


func _result(p_id, p_result: Dictionary) -> Dictionary:
	return {"jsonrpc": "2.0", "id": p_id, "result": p_result}


func _rpc_error_dict(p_id, p_code: int, p_message: String) -> Dictionary:
	return {"jsonrpc": "2.0", "id": p_id, "error": {"code": p_code, "message": p_message}}


func _rpc_error(p_id, p_code: int, p_message: String) -> String:
	return JSON.stringify(_rpc_error_dict(p_id, p_code, p_message))
