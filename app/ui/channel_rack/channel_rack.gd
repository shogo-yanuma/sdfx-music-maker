class_name ChannelRack
extends VBoxContainer
## チャンネルラック。行ごとに [ミュート LED][チャンネル名][音量][ステップ] を並べる。
## チャンネルの追加・削除やサンプルの差し替えはフェーズ2で足す。

var _rows: VBoxContainer
var _header: Label


func _ready() -> void:
	add_theme_constant_override("separation", 6)

	_header = Label.new()
	_header.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	add_child(_header)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 4)
	scroll.add_child(_rows)

	ProjectMgr.project_replaced.connect(_rebuild)
	ProjectMgr.current_pattern_changed.connect(_refresh_header)
	ProjectMgr.project_changed.connect(_on_project_changed)
	_rebuild()


func _rebuild() -> void:
	for c in _rows.get_children():
		c.queue_free()
	for ch in ProjectMgr.project.channels:
		_rows.add_child(_make_row(ch))
	_refresh_header()


func _refresh_header() -> void:
	var pat := ProjectMgr.current_pattern()
	_header.text = "%s   ・ 左クリック/ドラッグで入力、右クリックで削除、チャンネル名クリックで試聴" % (pat.name if pat else "-")


func _on_project_changed(p_kind: StringName) -> void:
	match p_kind:
		ProjectMgr.KIND_CHANNELS:
			_refresh_channel_widgets()
		ProjectMgr.KIND_PATTERNS:
			_refresh_header()


func _make_row(p_ch: ChannelData) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.set_meta("channel", p_ch)

	var led := Button.new()
	led.name = "Led"
	led.toggle_mode = true
	led.focus_mode = Control.FOCUS_NONE
	led.custom_minimum_size = Vector2(18, 34)
	led.tooltip_text = "ミュート"
	led.toggled.connect(func(on: bool) -> void: ProjectMgr.set_channel_muted(p_ch, not on))
	row.add_child(led)

	var name_button := Button.new()
	name_button.name = "Name"
	name_button.text = p_ch.name
	name_button.focus_mode = Control.FOCUS_NONE
	name_button.custom_minimum_size = Vector2(120, 34)
	name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_button.tooltip_text = p_ch.sample_path
	name_button.pressed.connect(AudioEngine.preview_channel.bind(p_ch))
	row.add_child(name_button)

	var vol := HSlider.new()
	vol.name = "Volume"
	vol.min_value = 0.0
	vol.max_value = 1.25
	vol.step = 0.01
	vol.custom_minimum_size = Vector2(70, 34)
	vol.focus_mode = Control.FOCUS_NONE
	vol.tooltip_text = "音量"
	vol.value_changed.connect(func(v: float) -> void:
		if not is_equal_approx(v, p_ch.volume):
			ProjectMgr.set_channel_volume(p_ch, v))
	row.add_child(vol)

	row.add_child(StepRow.new(p_ch))
	_apply_channel_widgets(row, p_ch)
	return row


func _refresh_channel_widgets() -> void:
	for row in _rows.get_children():
		_apply_channel_widgets(row, row.get_meta("channel"))


func _apply_channel_widgets(p_row: Control, p_ch: ChannelData) -> void:
	var led: Button = p_row.get_node("Led")
	led.set_pressed_no_signal(not p_ch.muted)
	var on_box := AppTheme.flat(AppTheme.LED_ON, 3)
	var off_box := AppTheme.flat(AppTheme.LED_OFF, 3)
	for s in ["normal", "hover", "focus"]:
		led.add_theme_stylebox_override(s, off_box)
	for s in ["pressed", "hover_pressed"]:
		led.add_theme_stylebox_override(s, on_box)

	var name_button: Button = p_row.get_node("Name")
	var nb := AppTheme.flat(AppTheme.PANEL_HEADER, 3, Vector4(10, 4, 8, 4))
	nb.border_width_left = 4
	nb.border_color = p_ch.color
	name_button.add_theme_stylebox_override("normal", nb)
	name_button.modulate = Color(1, 1, 1, 0.45) if p_ch.muted else Color.WHITE

	var vol: HSlider = p_row.get_node("Volume")
	vol.set_value_no_signal(p_ch.volume)
