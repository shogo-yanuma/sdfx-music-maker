extends SceneTree
## 手動確認用: メイン画面を開いて MCP サーバーを起動し、指定秒数だけ動かす（設定は書き換えない）。
## 実行: Godot --headless --path . -s res://tests/helpers/mcp_serve.gd -- <port> <seconds>
func _initialize() -> void:
	TestUtil.isolate_settings()
	var args := OS.get_cmdline_user_args()
	var port := int(args[0]) if args.size() > 0 else 47898
	var secs := float(args[1]) if args.size() > 1 else 20.0
	root.add_child(load("res://app/scenes/main/main.tscn").instantiate())
	await process_frame
	root.get_node("McpServer").start(port)
	print("MCP ready ", root.get_node("McpServer").url())
	await create_timer(secs).timeout
	quit()
