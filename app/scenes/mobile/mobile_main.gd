extends Control
## スマホ用のメイン画面（試作）。ステップ入力と再生だけの小さな画面から始める。
## モデル・音（ProjectMgr / AudioEngine）は PC 版と同じものを使い、画面だけをタッチ向けに作る。
##
## ┌ ▶ │ − ♩=120 + │ ◀ Pattern 1     ▶ + 1-16 │ ↶ ↷ ┐（幅 680 ほどに収まるようにする）
## │ Kick   ■□□□ ■□□□ ■□□□ ■□□□                          │
## │ Snare  □□□□ ■□□□ □□□□ ■□□□                          │
##
## 大きさは「横向きで高さがおよそ 400」の論理座標にそろえる（スマホは画面の dpi、PC で開いたときはウィンドウの高さから倍率を決める）。

const BAR_H := 52.0
const ROW_H := 46.0
const NAME_W := 116.0
const LOGICAL_H := 420.0 ## PC で開いたときに、この高さになるよう拡大する（スマホの横向きに近い見た目で確かめるため）

var play_button: Button
var bpm_label: Label
var pattern_label: Label
var page_button: Button
var rows: VBoxContainer
var _page := 0


func _ready() -> void:
	get_tree().root.theme = AppTheme.build()
	_apply_scale()
	_build()
	ProjectMgr.project_replaced.connect(_rebuild_rows)
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(_refresh_pattern)
	AudioEngine.transport_changed.connect(func(_p: bool) -> void: _refresh_transport())
	_rebuild_rows()


## 指で押しやすい大きさにする（1 論理単位 ≒ 1dp）
func _apply_scale() -> void:
	var w := get_window()
	var factor := 1.0
	if OS.has_feature("mobile"):
		factor = DisplayServer.screen_get_dpi() / 160.0
	else:
		factor = w.size.y / LOGICAL_H
	w.content_scale_factor = clampf(factor, 1.0, 4.0)


func _build() -> void:
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.BG))
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)

	var bar := HBoxContainer.new()
	bar.custom_minimum_size.y = BAR_H
	bar.add_theme_constant_override("separation", 4)
	root.add_child(bar)
	play_button = _button("▶", 60, func() -> void: AudioEngine.toggle_play())
	bar.add_child(play_button)
	bar.add_child(VSeparator.new())
	bar.add_child(_button("−", 40, func() -> void: _nudge_bpm(-1)))
	bpm_label = _value_label(64)
	bar.add_child(bpm_label)
	bar.add_child(_button("+", 40, func() -> void: _nudge_bpm(1)))
	bar.add_child(VSeparator.new())
	bar.add_child(_button("◀", 40, func() -> void: _step_pattern(-1)))
	pattern_label = _value_label(64)
	pattern_label.clip_text = true
	pattern_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(pattern_label)
	bar.add_child(_button("▶", 40, func() -> void: _step_pattern(1)))
	bar.add_child(_button("+", 40, _add_pattern))
	page_button = _button("1-16", 60, _next_page)
	bar.add_child(page_button)
	bar.add_child(VSeparator.new())
	bar.add_child(_button("↶", 44, func() -> void: UndoMgr.undo()))
	bar.add_child(_button("↷", 44, func() -> void: UndoMgr.redo()))

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	rows = VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 6)
	scroll.add_child(rows)

	_refresh_transport()
	_refresh_tempo()
	_refresh_pattern()


func _button(p_text: String, p_w: float, p_action: Callable) -> Button:
	var b := Button.new()
	b.text = p_text
	b.custom_minimum_size = Vector2(p_w, BAR_H)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(p_action)
	return b


func _value_label(p_w: float) -> Label:
	var l := Label.new()
	l.custom_minimum_size.x = p_w
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_color_override("font_color", AppTheme.ACCENT)
	return l


# ------------------------------------------------------------
# チャンネルの行
# ------------------------------------------------------------

func _rebuild_rows() -> void:
	for c in rows.get_children():
		rows.remove_child(c)
		c.queue_free()
	for ch in ProjectMgr.project.channels:
		var row := HBoxContainer.new()
		row.custom_minimum_size.y = ROW_H
		row.add_theme_constant_override("separation", 8)
		var name_button := Button.new()
		name_button.text = ch.name
		name_button.custom_minimum_size = Vector2(NAME_W, ROW_H)
		name_button.clip_text = true
		name_button.focus_mode = Control.FOCUS_NONE
		name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_button.add_theme_stylebox_override("normal", _name_box(ch.color, false))
		name_button.add_theme_stylebox_override("hover", _name_box(ch.color, false))
		name_button.add_theme_stylebox_override("pressed", _name_box(ch.color, true))
		name_button.pressed.connect(func() -> void: AudioEngine.preview_channel(ch)) # 触ると音を聞ける
		row.add_child(name_button)
		var steps := MobileStepRow.new(ch)
		steps.page = _page
		row.add_child(steps)
		rows.add_child(row)
	_refresh_page()


func _name_box(p_color: Color, p_pressed: bool) -> StyleBoxFlat:
	var b := AppTheme.flat(AppTheme.PANEL_HEADER if p_pressed else AppTheme.PANEL, 4, Vector4(12, 4, 8, 4))
	b.border_width_left = 5
	b.border_color = p_color
	return b


func step_rows() -> Array:
	var r := []
	for row in rows.get_children():
		r.append(row.get_child(1))
	return r


func _on_project_changed(p_kind: StringName) -> void:
	match p_kind:
		ProjectMgr.KIND_CHANNELS:
			_rebuild_rows()
		ProjectMgr.KIND_TEMPO:
			_refresh_tempo()
		ProjectMgr.KIND_PATTERNS:
			_refresh_pattern()


# ------------------------------------------------------------
# 上のバー
# ------------------------------------------------------------

func _refresh_transport() -> void:
	var playing := AudioEngine.is_playing()
	play_button.text = "■" if playing else "▶"
	play_button.add_theme_color_override("font_color", AppTheme.TEXT if playing else AppTheme.PLAY)


func _refresh_tempo() -> void:
	var bpm := ProjectMgr.project.bpm
	bpm_label.text = "♩=" + (str(roundi(bpm)) if is_equal_approx(bpm, roundf(bpm)) else "%.1f" % bpm)


func _nudge_bpm(p_delta: int) -> void:
	ProjectMgr.set_bpm(clampf(roundf(ProjectMgr.project.bpm) + p_delta, 20.0, 999.0))


func _refresh_pattern() -> void:
	var pat := ProjectMgr.current_pattern()
	pattern_label.text = pat.name if pat else "-"
	_refresh_page()


func _step_pattern(p_dir: int) -> void:
	var list := ProjectMgr.project.patterns
	if list.is_empty():
		return
	var i := list.find(ProjectMgr.current_pattern())
	ProjectMgr.select_pattern(list[clampi(i + p_dir, 0, list.size() - 1)].id)


func _add_pattern() -> void:
	var pat := ProjectMgr.add_pattern()
	if pat:
		ProjectMgr.select_pattern(pat.id)


func _pages() -> int:
	var pat := ProjectMgr.current_pattern()
	if pat == null:
		return 1
	var steps := pat.length_ticks(ProjectMgr.project) / ProjectMgr.project.ticks_per_step()
	return maxi(1, ceili(steps / float(MobileStepRow.STEPS_PER_PAGE)))


func _next_page() -> void:
	_page = (_page + 1) % _pages()
	_refresh_page()


func _refresh_page() -> void:
	_page = mini(_page, _pages() - 1)
	var n := MobileStepRow.STEPS_PER_PAGE
	page_button.text = "%d-%d" % [_page * n + 1, (_page + 1) * n]
	page_button.disabled = _pages() <= 1
	for s in step_rows():
		s.page = _page
