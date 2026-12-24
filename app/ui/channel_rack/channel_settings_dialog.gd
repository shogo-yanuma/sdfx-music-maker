class_name ChannelSettingsDialog
extends ConfirmationDialog
## チャンネル設定（名前・サンプル・原音の鍵盤・ワンショット。GM 音源なら楽器）。OK で 1 回の Undo として反映する。

var _channel: ChannelData
var _name: LineEdit
var _sample: LineEdit
var _root_key: SpinBox
var _root_name: Label
var _one_shot: CheckBox
var _release: SpinBox
var _file_dialog: FileDialog
var _gm_family: OptionButton ## GM 音源: 種類（最後の項目はドラムセット）
var _gm_program: OptionButton ## GM 音源: 楽器（id は program）
var _gm_rows: Array[Control] = [] ## GM 音源のときだけ出す行
var _sample_rows: Array[Control] = [] ## GM 音源のときは隠す行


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

	_gm_rows.append(_label("GM の楽器"))
	grid.add_child(_gm_rows[-1])
	var gm_row := HBoxContainer.new()
	_gm_family = OptionButton.new()
	for f in GmCatalog.FAMILIES:
		_gm_family.add_item(f)
	_gm_family.add_item("ドラムセット")
	_gm_family.item_selected.connect(func(_i: int) -> void: _fill_programs(-1))
	gm_row.add_child(_gm_family)
	_gm_program = OptionButton.new()
	_gm_program.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gm_row.add_child(_gm_program)
	_gm_rows.append(gm_row)
	grid.add_child(gm_row)

	_sample_rows.append(_label("サンプル"))
	grid.add_child(_sample_rows[-1])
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
	_sample_rows.append(sample_row)

	_sample_rows.append(_label("原音の鍵盤"))
	grid.add_child(_sample_rows[-1])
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
	_sample_rows.append(key_row)

	_sample_rows.append(_label("ワンショット"))
	grid.add_child(_sample_rows[-1])
	_one_shot = CheckBox.new()
	_one_shot.text = "ノートの長さに関係なく最後まで鳴らす（ドラム向け）"
	grid.add_child(_one_shot)
	_sample_rows.append(_one_shot)

	_sample_rows.append(_label("リリース"))
	grid.add_child(_sample_rows[-1])
	var rel_row := HBoxContainer.new()
	_release = SpinBox.new()
	_release.min_value = 5
	_release.max_value = 5000
	_release.step = 5
	_release.suffix = "ms"
	rel_row.add_child(_release)
	rel_row.add_child(_label("  ノートが終わってから音が消えるまで（ワンショットでないとき）"))
	grid.add_child(rel_row)
	_sample_rows.append(rel_row)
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
	var gm := p_channel.is_soundfont()
	for c in _gm_rows:
		c.visible = gm
	for c in _sample_rows:
		c.visible = not gm
	if gm:
		_gm_family.select(GmCatalog.FAMILIES.size() if p_channel.is_gm_drums() else GmCatalog.family_of(p_channel.sf_program))
		_fill_programs(p_channel.sf_program)
	reset_size()
	popup_centered()


## 楽器の一覧を、選んでいる種類に合わせて作る。p_select の楽器を選ぶ（-1 なら先頭）
func _fill_programs(p_select: int) -> void:
	_gm_program.clear()
	var f := _gm_family.selected
	if f >= GmCatalog.FAMILIES.size():
		for k in GmCatalog.drum_kits():
			_gm_program.add_item(k[1], k[0])
	else:
		for i in 8:
			_gm_program.add_item("%3d  %s" % [f * 8 + i + 1, GmCatalog.program_name(f * 8 + i)], f * 8 + i)
	var idx := _gm_program.get_item_index(p_select) if p_select >= 0 else 0
	_gm_program.select(maxi(idx, 0))


func _gm_choice() -> Array:
	var bank := GmCatalog.DRUM_BANK if _gm_family.selected >= GmCatalog.FAMILIES.size() else 0
	return [bank, _gm_program.get_selected_id()]


func _apply() -> void:
	if _channel == null:
		return
	var name := _name.text.strip_edges()
	if _channel.is_soundfont():
		var bp := _gm_choice()
		var values := {"name": name if not name.is_empty() else _channel.name, "sf_bank": bp[0], "sf_program": bp[1], "one_shot": bp[0] == GmCatalog.DRUM_BANK}
		# 名前が楽器の名前のままなら、新しい楽器の名前にする
		if values.name == GmCatalog.preset_name(_channel.sf_bank, _channel.sf_program):
			values.name = GmCatalog.preset_name(bp[0], bp[1])
		ProjectMgr.update_channel(_channel, values, "チャンネル設定")
		return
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
