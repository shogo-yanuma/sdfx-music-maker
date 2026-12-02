class_name SoundPackDialog
extends AcceptDialog
## 「ツール → 音源の追加」。オーケストラ・ギター・ベースの音源を、アプリの中でダウンロードして入れる／消す。
## ダウンロード中に閉じても続く（もう一度開くと進み具合が見える）。入れ終わったらブラウザに出る。

signal packs_changed ## 入れた・消したとき（ブラウザを更新する）

var installer: SoundPackInstaller
var _rows := {} # pack_id -> {status, progress, download, cancel, remove}
var _confirm: ConfirmationDialog
var _confirm_id := ""


func _init() -> void:
	title = "音源の追加"
	ok_button_text = "閉じる"
	min_size = Vector2i(620, 0)
	wrap_controls = true


func _ready() -> void:
	installer = SoundPackInstaller.new()
	add_child(installer)
	installer.progress.connect(_on_progress)
	installer.finished.connect(_on_finished)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	add_child(v)
	var intro := Label.new()
	intro.text = "生楽器のマルチサンプル音源をダウンロードして、ブラウザから使えるようにします。インターネットの接続が必要です。"
	intro.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size = Vector2(580, 0)
	v.add_child(intro)

	for p in SoundPacks.PACKS:
		v.add_child(HSeparator.new())
		v.add_child(_build_row(p))

	var where := Label.new()
	where.text = "置き場所: %s" % ProjectSettings.globalize_path(SoundPacks.user_root)
	where.add_theme_font_size_override("font_size", 11)
	where.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.8))
	where.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	where.custom_minimum_size = Vector2(580, 0)
	v.add_child(where)

	_confirm = ConfirmationDialog.new()
	_confirm.ok_button_text = "消す"
	_confirm.cancel_button_text = "やめる"
	_confirm.confirmed.connect(func() -> void: remove_pack(_confirm_id))
	add_child(_confirm)

	about_to_popup.connect(refresh)
	refresh()


func _build_row(p: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var head := HBoxContainer.new()
	box.add_child(head)
	var name_label := Label.new()
	name_label.text = p.name
	name_label.add_theme_font_size_override("font_size", 16)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	var status := Label.new()
	head.add_child(status)

	var desc := Label.new()
	desc.text = "%s\n%s ・ ライセンス: %s" % [p.description, p.size, p.license]
	desc.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	box.add_child(desc)

	var bar := HBoxContainer.new()
	box.add_child(bar)
	var download := Button.new()
	download.text = "ダウンロードして入れる"
	download.pressed.connect(func() -> void: start(p.id))
	bar.add_child(download)
	var cancel := Button.new()
	cancel.text = "取り消し"
	cancel.pressed.connect(installer.cancel)
	bar.add_child(cancel)
	var remove := Button.new()
	remove.text = "消す"
	remove.tooltip_text = "ダウンロードした音源を消して、空き容量を戻します"
	remove.pressed.connect(func() -> void:
		_confirm_id = p.id
		_confirm.dialog_text = "%s を消しますか？\nこの音源を使っている曲では、その楽器が鳴らなくなります（もう一度ダウンロードすれば戻ります）。" % p.name
		_confirm.popup_centered())
	bar.add_child(remove)
	var link := LinkButton.new()
	link.text = "配布元のページ"
	link.uri = p.home
	link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(link)

	var progress := ProgressBar.new()
	progress.custom_minimum_size = Vector2(0, 18)
	progress.max_value = 1.0
	progress.step = 0.0
	box.add_child(progress)
	var progress_label := Label.new()
	progress_label.add_theme_font_size_override("font_size", 12)
	box.add_child(progress_label)

	_rows[p.id] = {"status": status, "download": download, "cancel": cancel, "remove": remove,
		"progress": progress, "progress_label": progress_label}
	return box


## 音源をダウンロードして入れる（ほかの音源を入れている最中なら何もしない）
func start(p_id: String) -> bool:
	if not installer.install(p_id):
		return false
	var r: Dictionary = _rows[p_id]
	r.progress.value = 0.0
	r.progress_label.text = "ダウンロードを始めています..."
	refresh()
	return true


func remove_pack(p_id: String) -> void:
	SoundPacks.uninstall(p_id)
	SfzInstrument.clear_cache()
	refresh()
	packs_changed.emit()


func refresh() -> void:
	for id in _rows:
		var r: Dictionary = _rows[id]
		var st := SoundPacks.status(id)
		var mine: bool = installer.pack_id == id
		match st:
			"dev":
				r.status.text = "入っています（開発用の samples）"
				r.status.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
			"installed":
				r.status.text = "✓ 入っています"
				r.status.add_theme_color_override("font_color", AppTheme.ACCENT)
			_:
				r.status.text = "まだ入っていません"
				r.status.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
		r.download.visible = st == "none" or mine
		r.download.disabled = installer.is_busy()
		r.download.text = "ダウンロードして入れる"
		r.cancel.visible = mine
		r.remove.visible = st == "installed" and not mine
		r.progress.visible = mine
		r.progress_label.visible = mine or r.progress_label.text.begins_with("✗")
		if not mine and not r.progress_label.text.begins_with("✗"):
			r.progress_label.text = ""


func _on_progress(p_id: String, p_ratio: float, p_text: String) -> void:
	var r: Dictionary = _rows.get(p_id, {})
	if r.is_empty():
		return
	r.progress.indeterminate = p_ratio < 0.0
	if p_ratio >= 0.0:
		r.progress.value = p_ratio
	r.progress_label.text = p_text


func _on_finished(p_id: String, p_ok: bool, p_message: String) -> void:
	var r: Dictionary = _rows.get(p_id, {})
	if not r.is_empty():
		r.progress_label.text = "" if p_ok else "✗ " + p_message
	refresh()
	if p_ok:
		packs_changed.emit()
