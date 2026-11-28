extends SceneTree
## 指定シーンを開いて数フレーム後にスクリーンショットを撮る（見た目確認用）
## 実行: Godot --path . -s res://tests/helpers/capture_scene.gd -- <scene> <out.png> [操作...]
## 操作: "method:int" はシーンのルートの method(int) を呼ぶ（例: _show_tab:2）。"play" は再生を始める。

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var scene: PackedScene = load(args[0])
	var node := scene.instantiate()
	root.add_child(node)
	await create_timer(0.3).timeout
	for i in range(2, args.size()):
		var a: String = args[i]
		if a == "play":
			root.get_node("/root/AudioEngine").play()
		elif a.contains(":"):
			node.call(a.get_slice(":", 0), int(a.get_slice(":", 1)))
	await create_timer(0.8).timeout
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path(args[1]))
	quit()
