class_name AutomationEditor
extends VBoxContainer
## 選択中のオートメーションの曲線を編集する（下のタブ「オートメーション」）。
##   左クリック（空き）: 点を足す（そのままドラッグで動かす）
##   左ドラッグ（点）  : 動かす（Ctrl で細かく）。前後の点は追い越さない
##   右クリック（点）  : 消す（最後の 1 点は消せない）

const MARGIN_L := 70.0
const MARGIN_R := 16.0
const MARGIN_T := 10.0
const MARGIN_B := 22.0
const POINT_R := 5.0
const SNAPS := [["1 拍", 1.0], ["1/2 拍", 0.5], ["1/4 拍", 0.25], ["1/16 拍", 0.0625], ["なし", 0.0]]

var canvas: Control
var _title: Label
var _target: Label
var _length: SpinBox
var _snap: OptionButton
var _empty: Label
var _body: Control
var _suppress := false

var _drag_index := -1
var _drag_old := PackedVector2Array()
var _hover := -1


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	_title = Label.new()
	_title.add_theme_color_override("font_color", AppTheme.ACCENT)
	head.add_child(_title)
	_target = Label.new()
	_target.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	head.add_child(_target)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	var ll := Label.new()
	ll.text = "長さ"
	head.add_child(ll)
	_length = SpinBox.new()
	_length.min_value = 1
	_length.max_value = 128
	_length.suffix = "小節"
	_length.value_changed.connect(func(v: float) -> void:
		var a := ProjectMgr.selected_automation()
		if a and not _suppress:
			ProjectMgr.set_automation_length(a, int(v) * ProjectMgr.project.ticks_per_bar()))
	head.add_child(_length)
	var sl := Label.new()
	sl.text = "スナップ"
	head.add_child(sl)
	_snap = OptionButton.new()
	_snap.focus_mode = Control.FOCUS_NONE
	for s in SNAPS:
		_snap.add_item(s[0])
	_snap.select(2)
	head.add_child(_snap)
	var hint := Label.new()
	hint.text = "左: 点を追加・ドラッグ  右: 点を消す  Ctrl: 細かく"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	head.add_child(hint)
	_body = head

	canvas = Control.new()
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas.custom_minimum_size = Vector2(0, 160)
	canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	canvas.focus_mode = Control.FOCUS_NONE
	canvas.draw.connect(_draw_canvas)
	canvas.gui_input.connect(_canvas_input)
	add_child(canvas)

	_empty = Label.new()
	_empty.text = "オートメーションはまだありません。\nミキサーのフェーダー・エフェクトやシンセのつまみ・チャンネルを右クリックして\n「オートメーションを作る」を選ぶと、ここで曲線を描けます。"
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	add_child(_empty)

	ProjectMgr.project_replaced.connect(_refresh)
	ProjectMgr.selected_automation_changed.connect(_refresh)
	ProjectMgr.project_changed.connect(func(_k: StringName) -> void: _refresh())
	_refresh()


func _process(_d: float) -> void:
	if AudioEngine.is_playing() and is_visible_in_tree() and ProjectMgr.selected_automation():
		canvas.queue_redraw()


func _refresh() -> void:
	var a := ProjectMgr.selected_automation()
	_body.visible = a != null
	canvas.visible = a != null
	_empty.visible = a == null
	if a == null:
		return
	_title.text = "〜 " + a.name
	_target.text = "対象: " + AutomationTarget.label(ProjectMgr.project, a.target)
	_suppress = true
	_length.value = maxi(1, roundi(float(a.length_ticks) / ProjectMgr.project.ticks_per_bar()))
	_suppress = false
	canvas.queue_redraw()


# ------------------------------------------------------------
# 座標
# ------------------------------------------------------------

func plot_rect() -> Rect2:
	return Rect2(MARGIN_L, MARGIN_T, maxf(10.0, canvas.size.x - MARGIN_L - MARGIN_R), maxf(10.0, canvas.size.y - MARGIN_T - MARGIN_B))


func to_screen(p_point: Vector2) -> Vector2:
	var a := ProjectMgr.selected_automation()
	var r := plot_rect()
	var length := float(maxi(1, a.length_ticks)) if a else 1.0
	return Vector2(r.position.x + p_point.x / length * r.size.x, r.position.y + (1.0 - p_point.y) * r.size.y)


func to_point(p_pos: Vector2, p_snap := true) -> Vector2:
	var a := ProjectMgr.selected_automation()
	var r := plot_rect()
	var length := float(maxi(1, a.length_ticks))
	var t := clampf((p_pos.x - r.position.x) / r.size.x, 0.0, 1.0) * length
	if p_snap:
		var st := snap_ticks()
		if st > 0:
			t = clampf(roundf(t / st) * st, 0.0, length)
	var v := clampf(1.0 - (p_pos.y - r.position.y) / r.size.y, 0.0, 1.0)
	return Vector2(roundf(t), v)


func snap_ticks() -> int:
	var ratio: float = SNAPS[_snap.selected][1]
	return 0 if ratio <= 0.0 else maxi(1, roundi(ProjectMgr.project.ticks_per_beat() * ratio))


func point_at(p_pos: Vector2) -> int:
	var a := ProjectMgr.selected_automation()
	if a == null:
		return -1
	for i in a.points.size():
		if to_screen(a.points[i]).distance_to(p_pos) <= POINT_R + 3.0:
			return i
	return -1


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _draw_canvas() -> void:
	var a := ProjectMgr.selected_automation()
	if a == null:
		return
	var p := ProjectMgr.project
	var r := plot_rect()
	var font := get_theme_default_font()
	canvas.draw_rect(r, AppTheme.PANEL_DARK)
	# 拍と小節の線
	var beat := p.ticks_per_beat()
	var t := 0
	while t <= a.length_ticks:
		var x := to_screen(Vector2(t, 0)).x
		var bar := t % p.ticks_per_bar() == 0
		canvas.draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), Color(1, 1, 1, 0.16 if bar else 0.06), 1.0)
		if bar:
			canvas.draw_string(font, Vector2(x + 3, r.end.y + 15), str(t / p.ticks_per_bar() + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, AppTheme.TEXT_DIM)
		t += beat
	# 値の目盛り（上・真ん中・下）
	var pi := AutomationTarget.info(p, a.target)
	for v in [1.0, 0.5, 0.0]:
		var y := to_screen(Vector2(0, v)).y
		canvas.draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), Color(1, 1, 1, 0.08), 1.0)
		canvas.draw_string(font, Vector2(4, y + 4), AutomationTarget.format(pi, v), HORIZONTAL_ALIGNMENT_LEFT, MARGIN_L - 8, 11, AppTheme.TEXT_DIM)

	# 曲線（塗り＋線）
	var line := PackedVector2Array()
	line.append(to_screen(Vector2(0, a.value_at(0))))
	for pt in a.points:
		line.append(to_screen(pt))
	line.append(to_screen(Vector2(a.length_ticks, a.value_at(a.length_ticks))))
	var fill := line.duplicate()
	fill.append(Vector2(r.end.x, r.end.y))
	fill.append(Vector2(r.position.x, r.end.y))
	canvas.draw_colored_polygon(fill, Color(a.color, 0.15))
	canvas.draw_polyline(line, a.color, 2.0, true)
	for i in a.points.size():
		var c := to_screen(a.points[i])
		var hot := i == _drag_index or i == _hover
		canvas.draw_circle(c, POINT_R + (1.5 if hot else 0.0), AppTheme.ACCENT if hot else a.color.lightened(0.3))
		canvas.draw_circle(c, POINT_R - 2.0, AppTheme.PANEL_DARK)
	if _drag_index >= 0 and _drag_index < a.points.size():
		var c := to_screen(a.points[_drag_index])
		canvas.draw_string(font, c + Vector2(8, -8), AutomationTarget.format(pi, a.points[_drag_index].y), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, AppTheme.TEXT)

	# 再生位置（このオートメーションのクリップの中にいるとき）
	if AudioEngine.is_playing() and AudioEngine.play_mode == AudioEngine.PlayMode.SONG:
		var now := AudioEngine.get_display_tick()
		for clip in p.clips:
			if clip.automation_id == a.id and now >= clip.start_tick and now < clip.start_tick + clip.effective_length(p):
				var x := to_screen(Vector2(now - clip.start_tick, 0)).x
				canvas.draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), AppTheme.PLAYHEAD.lightened(0.5), 2.0)
				break

	if not AutomationTarget.exists(p, a.target):
		canvas.draw_string(font, r.position + Vector2(10, 20), "対象（チャンネルやエフェクト）が削除されたため、このオートメーションは効きません。", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, AppTheme.SOLO)


# ------------------------------------------------------------
# 操作
# ------------------------------------------------------------

func _canvas_input(event: InputEvent) -> void:
	var a := ProjectMgr.selected_automation()
	if a == null:
		return
	var mb := event as InputEventMouseButton
	if mb:
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_drag_old = a.points.duplicate() # Packed 配列は参照渡しなので複製して取っておく
			var i := point_at(mb.position)
			if i < 0:
				var pts := a.points.duplicate()
				pts.append(to_point(mb.position))
				pts = AutomationData.sorted_points(pts)
				var np := to_point(mb.position)
				ProjectMgr.preview_automation_points(a, pts)
				i = _index_of(pts, np)
			_drag_index = i
			canvas.queue_redraw()
			canvas.accept_event()
		elif not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and _drag_index >= 0:
			_drag_index = -1
			ProjectMgr.set_automation_points(a, a.points, _drag_old)
			canvas.queue_redraw()
			canvas.accept_event()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			var i := point_at(mb.position)
			if i >= 0 and a.points.size() > 1:
				var pts := a.points.duplicate()
				pts.remove_at(i)
				ProjectMgr.set_automation_points(a, pts)
				_hover = -1
			canvas.accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm:
		if _drag_index >= 0:
			var pts := a.points.duplicate()
			var np := to_point(mm.position, not mm.is_command_or_control_pressed())
			# 前後の点は追い越さない（順番を保つ）
			var lo := pts[_drag_index - 1].x if _drag_index > 0 else 0.0
			var hi := pts[_drag_index + 1].x if _drag_index < pts.size() - 1 else float(a.length_ticks)
			np.x = clampf(np.x, lo, hi)
			pts[_drag_index] = np
			ProjectMgr.preview_automation_points(a, pts)
			canvas.queue_redraw()
		else:
			var h := point_at(mm.position)
			if h != _hover:
				_hover = h
				canvas.queue_redraw()


static func _index_of(p_points: PackedVector2Array, p_point: Vector2) -> int:
	for i in p_points.size():
		if p_points[i] == p_point:
			return i
	return -1
