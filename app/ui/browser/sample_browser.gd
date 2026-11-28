class_name SampleBrowser
extends VBoxContainer
## 左側のブラウザ。同梱サンプルを一覧し、クリックで試聴する。
## チャンネルへのドラッグ＆ドロップやユーザーのフォルダの追加はフェーズ2で足す。

const ROOTS := ["res://samples/"]

var _tree: Tree


func _ready() -> void:
	var title := Label.new()
	title.text = "ブラウザ"
	title.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	add_child(title)

	_tree = Tree.new()
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.hide_root = true
	_tree.focus_mode = Control.FOCUS_CLICK
	# item_selected は同じ項目を再クリックしても来ないので、クリックごとに来る方を使う
	_tree.item_mouse_selected.connect(func(_pos: Vector2, _button: int) -> void: _on_item_selected())
	add_child(_tree)
	refresh()


func refresh() -> void:
	_tree.clear()
	var root := _tree.create_item()
	for r in ROOTS:
		var item := _tree.create_item(root)
		item.set_text(0, r.trim_suffix("/").get_file())
		_scan(r, item)


func _scan(p_dir: String, p_parent: TreeItem) -> void:
	var dir := DirAccess.open(p_dir)
	if dir == null:
		return
	var subdirs := dir.get_directories()
	for d in subdirs:
		var item := _tree.create_item(p_parent)
		item.set_text(0, d)
		item.collapsed = false
		_scan(p_dir.path_join(d), item)
	for f in dir.get_files():
		if f.get_extension().to_lower() == "wav":
			var item := _tree.create_item(p_parent)
			item.set_text(0, f.get_basename())
			item.set_metadata(0, p_dir.path_join(f))


func _on_item_selected() -> void:
	var item := _tree.get_selected()
	var path = item.get_metadata(0) if item else null
	if path is String:
		AudioEngine.preview_file(path)
