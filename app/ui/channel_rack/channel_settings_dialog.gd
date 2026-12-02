class_name ChannelSettingsDialog
extends ConfirmationDialog
## チャンネル設定（名前・サンプル・原音の鍵盤・ワンショット）。OK で 1 回の Undo として反映する。

var _channel: ChannelData
var _name: LineEdit
var _sample: LineEdit
var _root_key: SpinBox
var _root_name: Label
var _one_shot: CheckBox
var _release: SpinBox
var _file_dialog: FileDialog


func _init() -> void:
	title = "チャンネル設定"
	min_size = Vector2i(520, 0)
	confirmed.connect(_apply)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	add_child(grid)

	grid.add_child(_label("名前"))
	_name = LineEdit.new()
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(_name)

	grid.add_child(_label("サンプル"))
	var sample_row := HBoxContainer.new()
	_sample = LineEdit.new()
	_sample.editable = false
	_sample.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sample_row.add_child(_sample)
	var browse := Button.new()
	browse.text = "参照..."
	browse.pressed.connect(func() -> void: _file_dialog.popup_centered_ratio(0.6))
	sample_row.add_child(browse)
	grid.add_child(sample_row)

	grid.add_child(_label("原音の鍵盤"))
	var key_row := HBoxContainer.new()
	_root_key = SpinBox.new()
	_root_key.min_value = 0
	_root_key.max_value = 127
	_root_key.value_changed.connect(func(v: float) -> void: _root_name.text = NoteUtil.key_name(int(v)))
	key_row.add_child(_root_key)
	_root_name = Label.new()
	key_row.add_child(_root_name)
	var key_hint := _label("  この鍵盤で弾いたときに元の高さで鳴ります")
	key_row.add_child(key_hint)
	grid.add_child(key_row)

	grid.add_child(_label("ワンショット"))
	_one_shot = CheckBox.new()
	_one_shot.text = "ノートの長さに関係なく最後まで鳴らす（ドラム向け）"
	grid.add_child(_one_shot)

	grid.add_child(_label("リリース"))
	var rel_row := HBoxContainer.new()
	_release = SpinBox.new()
	_release.min_value = 5
	_release.max_value = 5000
	_release.step = 5
	_release.suffix = "ms"
	rel_row.add_child(_release)
	rel_row.add_child(_label("  ノートが終わってから音が消えるまで（ワンショットでないとき）"))
	grid.add_child(rel_row)
	_one_shot.toggled.connect(func(on: bool) -> void: _release.editable = not on)

	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.filters = PackedStringArray(["*.wav, *.flac ; WAV / FLAC"])
	_file_dialog.file_selected.connect(_on_sample_selected)
	add_child(_file_dialog)


func open(p_channel: ChannelData) -> void:
	_channel = p_channel
	_name.text = p_channel.name
	_sample.text = p_channel.sample_path
	_root_key.value = p_channel.root_key
	_root_name.text = NoteUtil.key_name(p_channel.root_key)
	_one_shot.button_pressed = p_channel.one_shot
	_release.value = p_channel.release * 1000.0
	_release.editable = not p_channel.one_shot
	popup_centered()


func _apply() -> void:
	if _channel == null:
		return
	var name := _name.text.strip_edges()
	ProjectMgr.update_channel(_channel, {
		"name": name if not name.is_empty() else _channel.name,
		"sample_path": _sample.text,
		"root_key": int(_root_key.value),
		"one_shot": _one_shot.button_pressed,
		"release": _release.value / 1000.0,
	}, "チャンネル設定")


## サンプルを選び直したら、samples.cfg の設定を初期値として入れる
func _on_sample_selected(p_path: String) -> void:
	_sample.text = p_path
	var info := SampleInfo.lookup(p_path)
	_root_key.value = info.root_key
	_one_shot.button_pressed = info.one_shot
	_release.value = info.release * 1000.0


func _label(p_text: String) -> Label:
	var l := Label.new()
	l.text = p_text
	l.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	return l
