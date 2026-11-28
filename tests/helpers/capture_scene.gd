extends SceneTree
## 指定シーンを開いて数フレーム後にスクリーンショットを撮る（見た目確認用）
## 実行: Godot --path . -s res://tests/capture_scene.gd -- <scene> <out.png>

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var scene: PackedScene = load(args[0])
	root.add_child(scene.instantiate())
	await create_timer(0.8).timeout
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path(args[1]))
	quit()
