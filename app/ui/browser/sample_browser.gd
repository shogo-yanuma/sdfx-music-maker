class_name SampleBrowser
extends VBoxContainer
## 左側のブラウザ。同梱サンプル・オーケストラ（SFZ のマルチサンプル楽器）・ユーザーが追加したフォルダの WAV / SFZ を一覧する。
## クリックで試聴、チャンネルラックへドラッグでチャンネル追加／サンプル差し替え。

const BUILTIN_ROOT := "res://samples/"
const SAMPLE_EXTENSIONS := ["wav", "flac", "sfz"]
const MENU_REMOVE_FOLDER := 1
const MENU_REFRESH := 2

signal sound_packs_requested ## 「＋ 音源を追加...」が押された（ツール → 音源の追加 を開く）

var _tree: Tree
var _menu: PopupMenu
var _dir_dialog: FileDialog
var _menu_item: TreeItem


## ドラッグデータがサンプルならそのパスを、違えば空文字を返す
static func drag_path(p_data: Variant) -> String:
	if p_data is Dictionary and p_data.get("type") == "sample":
		return p_data.get("path", "")
	return ""


static func is_sample_file(p_path: String) -> bool:
	return p_path.get_extension().to_lower() in SAMPLE_EXTENSIONS


## チャンネル名に使う表示名（同梱オーケストラは日本語の楽器名・奏法）
static func display_name(p_path: String) -> String:
	if SfzInstrument.is_sfz(p_path) and p_path.begins_with(SfzInstrument.VSCO_DIR):
		return SfzInstrument.vsco_display_name(p_path)
	if SfzInstrument.is_sfz(p_path) and p_path.begins_with(SfzInstrument.FREEPATS_DIR):
		return SfzInstrument.freepats_display_name(p_path)
	return p_path.get_file().get_basename()


func _ready() -> void:
	var header := HBoxContainer.new()
	add_child(header)
	var title := Label.new()
	title.text = "ブラウザ"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	header.add_child(title)
	var add := Button.new()
	add.text = "+ フォルダ"
	add.tooltip_text = "WAV の入ったフォルダをブラウザに追加"
	add.focus_mode = Control.FOCUS_NONE
	add.pressed.connect(func() -> void: _dir_dialog.popup_centered_ratio(0.6))
	header.add_child(add)

	_tree = Tree.new()
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.hide_root = true
	_tree.focus_mode = Control.FOCUS_CLICK
	_tree.allow_rmb_select = true
	# item_selected は同じ項目を再クリックしても来ないので、クリックごとに来る方を使う
	_tree.item_mouse_selected.connect(_on_item_clicked)
	_tree.set_drag_forwarding(_get_tree_drag_data, Callable(), Callable())
	add_child(_tree)

	var hint := Label.new()
	hint.text = "クリックで試聴 / ドラッグでチャンネルへ"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	add_child(hint)

	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)

	_dir_dialog = FileDialog.new()
	_dir_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dir_dialog.use_native_dialog = true
	_dir_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_dir_dialog.title = "ブラウザに追加するフォルダ"
	_dir_dialog.dir_selected.connect(add_folder)
	add_child(_dir_dialog)

	refresh()


func add_folder(p_dir: String) -> void:
	var folders := AppSettings.browser_folders()
	if not folders.has(p_dir):
		folders.append(p_dir)
		AppSettings.set_browser_folders(folders)
	refresh()


func remove_folder(p_dir: String) -> void:
	var folders := AppSettings.browser_folders()
	var i := folders.find(p_dir)
	if i >= 0:
		folders.remove_at(i)
		AppSettings.set_browser_folders(folders)
	refresh()


func refresh() -> void:
	_tree.clear()
	var root := _tree.create_item()
	_add_root(root, "同梱サンプル", BUILTIN_ROOT, false)
	_add_orchestra(root)
	_add_guitars(root)
	_add_pack_link(root)
	for dir in AppSettings.browser_folders():
		_add_root(root, dir.get_file() if not dir.get_file().is_empty() else dir, dir, true)


func _add_root(p_parent: TreeItem, p_label: String, p_dir: String, p_user: bool) -> void:
	var item := _tree.create_item(p_parent)
	item.set_text(0, p_label)
	item.set_tooltip_text(0, p_dir)
	item.set_custom_color(0, AppTheme.ACCENT if p_user else AppTheme.TEXT)
	item.set_metadata(0, {"root": p_dir, "user": p_user})
	if not DirAccess.dir_exists_absolute(p_dir):
		item.set_text(0, p_label + "（見つかりません）")
		return
	# 同梱サンプルは analog_kit・kit_basic・vcsl などを閉じておく（追加したフォルダは 1 階層目を開く）
	_scan(p_dir, item, 0, 0 if not p_user else 1)


## 同梱オーケストラ（VSCO 2 CE）: 楽器の系統ごとに、SFZ の楽器だけを日本語名で並べる（元の WAV は見せない）
func _add_orchestra(p_parent: TreeItem) -> void:
	var cat := SfzInstrument.vsco_catalog()
	if cat.is_empty():
		return
	var root := _tree.create_item(p_parent)
	root.set_text(0, "オーケストラ（VSCO 2）")
	root.set_tooltip_text(0, "生楽器のマルチサンプル音源（CC0）。音域・強さごとに録音を切り替えて鳴らします")
	root.collapsed = false # 入れてあれば楽器の系統（弦・金管…）まで見せる
	for fam in cat:
		var f := _tree.create_item(root)
		f.set_text(0, fam[0])
		f.collapsed = true
		for inst in fam[1]:
			var arts: Array = inst[1]
			var parent := f
			if arts.size() > 1 or arts[0][0] != "":
				parent = _tree.create_item(f)
				parent.set_text(0, inst[0])
				parent.collapsed = true
			for art in arts:
				var item := _tree.create_item(parent)
				# 奏法の名前が無いもの（ティンパニの普通の打音など）は「通常」
				item.set_text(0, inst[0] if parent == f else (art[0] if art[0] != "" else "通常"))
				item.set_tooltip_text(0, "%s\n%s\nクリック: 試聴 / チャンネルラックへドラッグ: チャンネルに追加" % [display_name(art[1]), art[1].get_file()])
				item.set_metadata(0, art[1])


## まだ入れていない音源があれば「＋ 音源を追加...」を出す（クリックで「音源の追加」を開く）
func _add_pack_link(p_parent: TreeItem) -> void:
	var missing := SoundPacks.PACKS.filter(func(p: Dictionary) -> bool: return not SoundPacks.is_available(p.id))
	if missing.is_empty():
		return
	var item := _tree.create_item(p_parent)
	item.set_text(0, "＋ 音源を追加（%s）..." % "・".join(missing.map(func(p: Dictionary) -> String: return p.name.get_slice("（", 0))))
	item.set_tooltip_text(0, "生楽器の音源をダウンロードして使えるようにします（ツール → 音源の追加）")
	item.set_custom_color(0, AppTheme.ACCENT)
	item.set_metadata(0, {"action": "sound_packs"})


## ギター・ベース（FreePats）: 楽器ごとに 1 項目（元の WAV は見せない）
func _add_guitars(p_parent: TreeItem) -> void:
	var cat := SfzInstrument.freepats_catalog()
	if cat.is_empty():
		return
	var root := _tree.create_item(p_parent)
	root.set_text(0, "ギター・ベース（FreePats）")
	root.set_tooltip_text(0, "ギター・ベースのマルチサンプル音源（CC0）。音域・強さごとに録音を切り替えて鳴らします")
	root.collapsed = false # 入れてあれば楽器まで見せる
	for e in cat:
		var item := _tree.create_item(root)
		item.set_text(0, e[0])
		item.set_tooltip_text(0, "%s\n%s\nクリック: 試聴 / チャンネルラックへドラッグ: チャンネルに追加" % [e[0], (e[1] as String).get_file()])
		item.set_metadata(0, e[1])


## p_collapse_from: この深さ以上のフォルダを閉じておく
func _scan(p_dir: String, p_parent: TreeItem, p_depth: int, p_collapse_from := 1) -> void:
	var dir := DirAccess.open(p_dir)
	if dir == null or p_depth > 6:
		return
	for d in dir.get_directories():
		if d.begins_with("."):
			continue
		if SfzInstrument.is_bundled_instrument_dir(p_dir.path_join(d)):
			continue # オーケストラ・ギター・ベースは別の見出しで楽器ごとに出す
		var item := _tree.create_item(p_parent)
		item.set_text(0, d)
		item.collapsed = p_depth >= p_collapse_from
		_scan(p_dir.path_join(d), item, p_depth + 1, p_collapse_from)
	for f in dir.get_files():
		if is_sample_file(f):
			var item := _tree.create_item(p_parent)
			item.set_text(0, display_name(p_dir.path_join(f)))
			item.set_tooltip_text(0, p_dir.path_join(f))
			item.set_metadata(0, p_dir.path_join(f))


func _on_item_clicked(_pos: Vector2, p_button: int) -> void:
	var item := _tree.get_selected()
	if item == null:
		return
	var meta = item.get_metadata(0)
	if p_button == MOUSE_BUTTON_RIGHT:
		_menu_item = item
		_menu.clear()
		_menu.add_item("一覧を更新", MENU_REFRESH)
		if meta is Dictionary and meta.get("user", false):
			_menu.add_item("ブラウザから外す", MENU_REMOVE_FOLDER)
		UiUtil.popup_at_mouse(_menu, self)
	elif meta is String:
		AudioEngine.preview_file(meta)
	elif meta is Dictionary and meta.get("action") == "sound_packs":
		sound_packs_requested.emit()


func _on_menu(p_id: int) -> void:
	match p_id:
		MENU_REFRESH:
			refresh()
		MENU_REMOVE_FOLDER:
			var meta = _menu_item.get_metadata(0) if _menu_item else null
			if meta is Dictionary:
				remove_folder(meta.root)


func _get_tree_drag_data(p_at: Vector2) -> Variant:
	var item := _tree.get_item_at_position(p_at)
	var path = item.get_metadata(0) if item else null
	if not path is String:
		return null
	var preview := Label.new()
	preview.text = "♪ " + item.get_text(0)
	preview.add_theme_color_override("font_color", AppTheme.ACCENT)
	_tree.set_drag_preview(preview)
	return {"type": "sample", "path": path}
