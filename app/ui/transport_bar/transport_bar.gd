class_name TransportBar
extends PanelContainer
## 画面上部のバー。再生/停止、PAT/SONG、再生位置、BPM、パターン選択。

var _play_button: Button
var _mode_pat: Button
var _mode_song: Button
var _position: Label
var _bpm: SpinBox
var _pattern_select: OptionButton
var _suppress := false # プログラムから値を入れるときに Undo を積まないためのフラグ


func _ready() -> void:
	add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL_HEADER, 0, Vector4(10, 6, 10, 6)))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	add_child(row)

	_play_button = _make_button("▶", "再生 / 停止 (Space)")
	_play_button.custom_minimum_size = Vector2(44, 32)
	_play_button.pressed.connect(AudioEngine.toggle_play)
	row.add_child(_play_button)

	# PAT / SONG 切り替え
	var group := ButtonGroup.new()
	_mode_pat = _make_button("PAT", "パターンだけをループ再生")
	_mode_song = _make_button("SONG", "プレイリスト全体を再生")
	for b in [_mode_pat, _mode_song]:
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(56, 32)
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		b.add_theme_color_override("font_hover_pressed_color", AppTheme.ACCENT)
		row.add_child(b)
	_mode_pat.pressed.connect(AudioEngine.set_play_mode.bind(AudioEngine.PlayMode.PATTERN))
	_mode_song.pressed.connect(AudioEngine.set_play_mode.bind(AudioEngine.PlayMode.SONG))

	_position = Label.new()
	_position.custom_minimum_size = Vector2(110, 0)
	_position.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_position.add_theme_font_size_override("font_size", 22)
	_position.add_theme_color_override("font_color", AppTheme.ACCENT)
	_position.tooltip_text = "小節:拍:tick"
	_position.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_position)

	row.add_child(_make_label("BPM"))
	_bpm = SpinBox.new()
	_bpm.min_value = 20
	_bpm.max_value = 400
	_bpm.step = 0.01
	_bpm.custom_arrow_step = 1
	_bpm.custom_minimum_size = Vector2(100, 0)
	_bpm.value_changed.connect(_on_bpm_changed)
	# 入力を確定したらフォーカスを外し、Space を再生に戻す
	_bpm.get_line_edit().text_submitted.connect(func(_t: String) -> void: _bpm.get_line_edit().release_focus())
	row.add_child(_bpm)

	row.add_child(VSeparator.new())
	row.add_child(_make_label("Pattern"))
	_pattern_select = OptionButton.new()
	_pattern_select.custom_minimum_size = Vector2(140, 0)
	_pattern_select.item_selected.connect(_on_pattern_selected)
	row.add_child(_pattern_select)
	var add_pattern := _make_button("+", "新しいパターンを追加")
	add_pattern.pressed.connect(ProjectMgr.add_pattern)
	row.add_child(add_pattern)

	AudioEngine.transport_changed.connect(func(_p: bool) -> void: _refresh_transport())
	AudioEngine.play_mode_changed.connect(func(_m: int) -> void: _refresh_transport())
	ProjectMgr.project_replaced.connect(_refresh_all)
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(_refresh_patterns)
	_refresh_all()


func _process(_delta: float) -> void:
	_position.text = ProjectMgr.project.format_position(AudioEngine.get_display_tick())


func _refresh_all() -> void:
	_refresh_transport()
	_refresh_tempo()
	_refresh_patterns()


func _refresh_transport() -> void:
	var playing := AudioEngine.is_playing()
	_play_button.text = "■" if playing else "▶"
	_play_button.add_theme_color_override("font_color", AppTheme.PLAY if not playing else AppTheme.ACCENT)
	_mode_pat.set_pressed_no_signal(AudioEngine.play_mode == AudioEngine.PlayMode.PATTERN)
	_mode_song.set_pressed_no_signal(AudioEngine.play_mode == AudioEngine.PlayMode.SONG)


func _refresh_tempo() -> void:
	_suppress = true
	_bpm.value = ProjectMgr.project.bpm
	_suppress = false


func _refresh_patterns() -> void:
	_pattern_select.clear()
	for p in ProjectMgr.project.patterns:
		_pattern_select.add_item(p.name, p.id)
		if p.id == ProjectMgr.current_pattern_id:
			_pattern_select.select(_pattern_select.item_count - 1)


func _on_project_changed(p_kind: StringName) -> void:
	match p_kind:
		ProjectMgr.KIND_TEMPO:
			_refresh_tempo()
		ProjectMgr.KIND_PATTERNS:
			_refresh_patterns()


func _on_bpm_changed(p_value: float) -> void:
	if not _suppress:
		ProjectMgr.set_bpm(p_value)


func _on_pattern_selected(p_index: int) -> void:
	ProjectMgr.select_pattern(_pattern_select.get_item_id(p_index))


func _make_button(p_text: String, p_tooltip: String) -> Button:
	var b := Button.new()
	b.text = p_text
	b.tooltip_text = p_tooltip
	b.focus_mode = Control.FOCUS_NONE # Space が再生ではなくボタン押下に取られないように
	return b


func _make_label(p_text: String) -> Label:
	var l := Label.new()
	l.text = p_text
	l.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	return l
