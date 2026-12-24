class_name TransportBar
extends PanelContainer
## 画面上部のバー。再生/停止、録音、PAT/SONG、再生位置、BPM、パターン選択、鍵盤の入力。

enum InputMenu { PC_KEYBOARD, OCTAVE_UP, OCTAVE_DOWN, QUANTIZE, COUNT_IN, RESCAN, CURVE_BASE = 50, DEVICE_BASE = 100 }

var _play_button: Button
var _rec_button: Button
var _metronome: Button
var input_menu: MenuButton
var _mode_pat: Button
var _mode_song: Button
var _position: Label
var _bpm: SpinBox
var _bpm_now: Label ## SONG の再生中、途中のテンポの切り替えで変わった今のテンポ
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

	_rec_button = _make_button("●", "録音: オンにして PAT で再生すると、鍵盤（MIDI キーボード / PC キーボード）で弾いた音を\n選択中のチャンネルの今のパターンに書き込みます。停止すると 1 回の「元に戻す」にまとまります")
	_rec_button.toggle_mode = true
	_rec_button.custom_minimum_size = Vector2(36, 32)
	_rec_button.toggled.connect(LiveInput.set_recording)
	row.add_child(_rec_button)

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
	_metronome = _make_button("♩", "メトロノーム: 再生中に拍ごとにクリックを鳴らす（書き出しには入りません）\n録音のときは、オフでも始まる前に 1 小節カウントします（「入力 ▼」で切り替え）")
	_metronome.toggle_mode = true
	_metronome.custom_minimum_size = Vector2(36, 32)
	_metronome.add_theme_font_size_override("font_size", 18)
	_metronome.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
	_metronome.add_theme_color_override("font_hover_pressed_color", AppTheme.ACCENT)
	_metronome.toggled.connect(AudioEngine.set_metronome)
	row.add_child(_metronome)
	AudioEngine.metronome_changed.connect(func(on: bool) -> void: _metronome.set_pressed_no_signal(on))
	_metronome.set_pressed_no_signal(AudioEngine.metronome)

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
	_bpm_now = Label.new()
	_bpm_now.add_theme_color_override("font_color", AppTheme.TEMPO)
	_bpm_now.tooltip_text = "いま鳴っているテンポ（プレイリストのテンポの行で切り替え）。ツールバーの BPM は曲の最初のテンポ"
	_bpm_now.mouse_filter = Control.MOUSE_FILTER_PASS
	_bpm_now.visible = false
	row.add_child(_bpm_now)

	row.add_child(VSeparator.new())
	row.add_child(_make_label("Pattern"))
	_pattern_select = OptionButton.new()
	_pattern_select.custom_minimum_size = Vector2(140, 0)
	_pattern_select.item_selected.connect(_on_pattern_selected)
	row.add_child(_pattern_select)
	var add_pattern := _make_button("+", "新しいパターンを追加")
	add_pattern.pressed.connect(ProjectMgr.add_pattern)
	row.add_child(add_pattern)

	row.add_child(VSeparator.new())
	input_menu = MenuButton.new()
	input_menu.flat = false
	input_menu.focus_mode = Control.FOCUS_NONE
	input_menu.tooltip_text = "鍵盤の入力（MIDI キーボード・PC キーボード）の設定"
	input_menu.get_popup().id_pressed.connect(_on_input_menu)
	input_menu.get_popup().hide_on_checkable_item_selection = false
	input_menu.about_to_popup.connect(_rebuild_input_menu)
	row.add_child(input_menu)

	LiveInput.recording_changed.connect(func(_on: bool) -> void: _refresh_transport())
	LiveInput.settings_changed.connect(_refresh_input)
	AudioEngine.transport_changed.connect(func(_p: bool) -> void: _refresh_transport())
	AudioEngine.play_mode_changed.connect(func(_m: int) -> void: _refresh_transport())
	ProjectMgr.project_replaced.connect(_refresh_all)
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(_refresh_patterns)
	_refresh_all()


func _process(_delta: float) -> void:
	var left := AudioEngine.count_in_beats_left()
	if left > 0:
		_position.text = "カウント %d" % left
		_position.add_theme_color_override("font_color", AppTheme.RECORD)
	else:
		_position.text = ProjectMgr.project.format_position(AudioEngine.get_display_tick())
		_position.add_theme_color_override("font_color", AppTheme.ACCENT)
	var p := ProjectMgr.project
	var show := AudioEngine.is_playing() and AudioEngine.play_mode == AudioEngine.PlayMode.SONG and not p.tempo_changes.is_empty()
	if show:
		var now := p.tempo_map().bpm_at(AudioEngine.get_display_tick())
		show = not is_equal_approx(now, p.bpm)
		_bpm_now.text = "→ %s" % str(snappedf(now, 0.01)).trim_suffix(".0")
	_bpm_now.visible = show


func _refresh_all() -> void:
	_refresh_transport()
	_refresh_tempo()
	_refresh_patterns()
	_refresh_input()


func _refresh_transport() -> void:
	var playing := AudioEngine.is_playing()
	_play_button.text = "■" if playing else "▶"
	_play_button.add_theme_color_override("font_color", AppTheme.PLAY if not playing else AppTheme.ACCENT)
	_mode_pat.set_pressed_no_signal(AudioEngine.play_mode == AudioEngine.PlayMode.PATTERN)
	_mode_song.set_pressed_no_signal(AudioEngine.play_mode == AudioEngine.PlayMode.SONG)
	_rec_button.set_pressed_no_signal(LiveInput.recording)
	_rec_button.add_theme_color_override("font_color", AppTheme.RECORD if LiveInput.recording else AppTheme.TEXT_DIM)
	_rec_button.add_theme_color_override("font_pressed_color", AppTheme.RECORD)
	_rec_button.add_theme_color_override("font_hover_pressed_color", AppTheme.RECORD)


## 「入力 ▼」の表示（つながっている MIDI キーボードと PC キーボードの状態）
func _refresh_input() -> void:
	var parts := []
	if not LiveInput.midi_devices.is_empty():
		parts.append("MIDI")
	if LiveInput.pc_keyboard:
		parts.append("⌨ " + LiveInput.pc_keyboard_range())
	input_menu.text = "入力: %s ▼" % (" + ".join(parts) if not parts.is_empty() else "なし")


func _rebuild_input_menu() -> void:
	var pm := input_menu.get_popup()
	pm.clear()
	pm.add_check_item("PC のキーボードで演奏する", InputMenu.PC_KEYBOARD)
	pm.set_item_checked(-1, LiveInput.pc_keyboard)
	pm.set_item_tooltip(-1, "下の段 Z S X D C V … と上の段 Q 2 W 3 E R … がピアノの鍵盤になります（オンの間は文字キーのショートカットより優先）")
	pm.add_item("オクターブを上げる（今: %s）" % LiveInput.pc_keyboard_range(), InputMenu.OCTAVE_UP)
	pm.set_item_disabled(-1, LiveInput.octave >= LiveInput.MAX_OCTAVE)
	pm.add_item("オクターブを下げる", InputMenu.OCTAVE_DOWN)
	pm.set_item_disabled(-1, LiveInput.octave <= LiveInput.MIN_OCTAVE)
	pm.add_separator()
	pm.add_check_item("録音したノートを 16 分音符に合わせる", InputMenu.QUANTIZE)
	pm.set_item_checked(-1, LiveInput.quantize)
	pm.add_check_item("録音の前に 1 小節カウントする", InputMenu.COUNT_IN)
	pm.set_item_checked(-1, LiveInput.count_in)
	pm.add_separator("MIDI キーボードの強さ" + ("（最後に弾いた強さ: %d / 127）" % LiveInput.last_midi_velocity if LiveInput.last_midi_velocity >= 0 else ""))
	for i in LiveInput.VELOCITY_CURVES.size():
		pm.add_radio_check_item(LiveInput.VELOCITY_CURVES[i], InputMenu.CURVE_BASE + i)
		pm.set_item_checked(-1, LiveInput.velocity_curve == i)
	pm.add_separator("MIDI キーボード")
	if LiveInput.midi_devices.is_empty():
		pm.add_item("（見つかりません。つないでから「再検出」）", InputMenu.DEVICE_BASE)
		pm.set_item_disabled(-1, true)
	for i in LiveInput.midi_devices.size():
		pm.add_item("✓ " + LiveInput.midi_devices[i], InputMenu.DEVICE_BASE + 1 + i)
		pm.set_item_disabled(-1, true)
	pm.add_item("MIDI キーボードを再検出", InputMenu.RESCAN)


func _on_input_menu(p_id: int) -> void:
	match p_id:
		InputMenu.PC_KEYBOARD:
			LiveInput.set_pc_keyboard(not LiveInput.pc_keyboard)
		InputMenu.OCTAVE_UP:
			LiveInput.set_octave(LiveInput.octave + 1)
		InputMenu.OCTAVE_DOWN:
			LiveInput.set_octave(LiveInput.octave - 1)
		InputMenu.QUANTIZE:
			LiveInput.set_quantize(not LiveInput.quantize)
		InputMenu.COUNT_IN:
			LiveInput.set_count_in(not LiveInput.count_in)
		InputMenu.RESCAN:
			LiveInput.rescan_midi()
		_ when p_id >= InputMenu.CURVE_BASE and p_id < InputMenu.DEVICE_BASE:
			LiveInput.set_velocity_curve(p_id - InputMenu.CURVE_BASE)
	_rebuild_input_menu()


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
