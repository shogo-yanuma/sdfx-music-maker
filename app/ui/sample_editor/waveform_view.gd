class_name WaveformView
extends Control
## サンプルの波形。切り取りの始まり・終わり（左右のつまみ）、チョップの切れ目、逆再生の断片を表示・編集する。
##   つまみ（▼）のドラッグ        : 始まり / 終わり
##   切れ目のドラッグ             : 位置を動かす
##   ダブルクリック               : そこに切れ目を足す（チョップしていなければ、始まりと終わりの間を 2 つに）
##   クリック                     : その断片（チョップしていなければ全体）を試聴
##   右クリック                   : 断片の逆再生・切れ目の削除などのメニュー
## 値は ProjectMgr を通して変える（ドラッグ中は preview_channel_values、離したら update_channel で 1 回の Undo）。

enum Drag { NONE, START, END, CUT }
enum Menu { REVERSE_SLICE, CUT_HERE, REMOVE_CUT, CLEAR_SLICES }

const HANDLE_W := 8.0
const PICK := 6.0
const TOP := 16.0 # 上の目盛り（秒）と、つまみの欄

var _peaks := PackedFloat32Array()
var _peaks_key := ""
var _drag := Drag.NONE
var _drag_cut := -1 # 動かしている切れ目（slices の i 番目の終わり＝ i+1 番目の始まり）
var _old := {}
var _press_x := 0.0
var _menu: PopupMenu
var _menu_pos := 0.0 # 右クリックした位置（0..1）
var _font: Font


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(0, 140)
	_font = get_theme_default_font()
	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	resized.connect(func() -> void: _peaks_key = "")
	ProjectMgr.project_changed.connect(func(_k: StringName) -> void: queue_redraw())
	ProjectMgr.selected_channel_changed.connect(queue_redraw)


func channel() -> ChannelData:
	var ch := ProjectMgr.selected_channel()
	return ch if ch and not ch.is_synth() and not ch.sample_path.is_empty() and not SfzInstrument.is_sfz(ch.sample_path) else null


func wave_rect() -> Rect2:
	return Rect2(0, TOP, size.x, maxf(1.0, size.y - TOP))


func pos_to_x(p: float) -> float:
	return p * size.x


func x_to_pos(x: float) -> float:
	return clampf(x / maxf(1.0, size.x), 0.0, 1.0)


## チョップの切れ目（断片の境目。最初の始まりと最後の終わりは含めない）
static func cuts_of(p_slices: Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for i in range(0, p_slices.size() - 1):
		out.append(float(p_slices[i].end))
	return out


## 範囲 [p_from, p_to] を切れ目で分けた断片（逆再生の印は、同じ番号の断片から引き継ぐ）
static func slices_from_cuts(p_from: float, p_to: float, p_cuts: Array, p_old: Array = []) -> Array:
	var pts := [p_from]
	var cs := p_cuts.duplicate()
	cs.sort()
	for c in cs:
		if c > p_from + 0.0005 and c < p_to - 0.0005 and absf(c - pts[pts.size() - 1]) > 0.0005:
			pts.append(c)
	pts.append(p_to)
	var out := []
	for i in pts.size() - 1:
		var rev := bool(p_old[i].get("reverse", false)) if i < p_old.size() else false
		out.append({"start": pts[i], "end": pts[i + 1], "reverse": rev})
	return out


func _slice_at(p_pos: float) -> int:
	var ch := channel()
	if ch == null:
		return -1
	for i in ch.slices.size():
		if p_pos >= float(ch.slices[i].start) and p_pos < float(ch.slices[i].end):
			return i
	return -1


func _cut_near(p_x: float) -> int:
	var ch := channel()
	if ch == null:
		return -1
	var cuts := cuts_of(ch.slices)
	for i in cuts.size():
		if absf(pos_to_x(cuts[i]) - p_x) <= PICK:
			return i
	return -1


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_DARK)
	var ch := channel()
	if ch == null:
		return
	var r := wave_rect()
	var w := maxi(1, int(size.x))
	var key := "%s:%d" % [ch.sample_path, w]
	if key != _peaks_key:
		_peaks = AudioEngine.stream.get_waveform(ch.sample_path, 0.0, 1.0, w)
		_peaks_key = key
	var mid := r.position.y + r.size.y * 0.5
	var amp := r.size.y * 0.48
	var col := ch.color.lightened(0.2)
	var moved := VoiceNotes.is_edited(ch.voice_notes)
	for i in range(0, mini(w, _peaks.size() / 2)):
		# 歌の音を動かしていれば、動かした後の位置に描く（切り取り・チョップの位置は、動かした後の音に対するもの）
		var b := clampi(int(VoiceNotes.to_source(ch.voice_notes, (i + 0.5) / w) * w), 0, w - 1) if moved else i
		var lo := _peaks[b * 2]
		var hi := _peaks[b * 2 + 1]
		draw_line(Vector2(i + 0.5, mid - hi * amp), Vector2(i + 0.5, mid - lo * amp + 0.5), col)
	draw_line(Vector2(0, mid), Vector2(size.x, mid), Color(1, 1, 1, 0.08))

	# 断片（逆再生は色と ↺）
	for i in ch.slices.size():
		var s: Dictionary = ch.slices[i]
		var x0 := pos_to_x(float(s.start))
		var x1 := pos_to_x(float(s.end))
		if bool(s.get("reverse", false)):
			draw_rect(Rect2(x0, r.position.y, x1 - x0, r.size.y), Color(0.7, 0.45, 1.0, 0.18))
		draw_string(_font, Vector2(x0 + 4, r.position.y + 14), "%d%s %s" % [i + 1, " ↺" if bool(s.get("reverse", false)) else "", NoteUtil.key_name(ChannelData.SLICE_KEY + i)],
			HORIZONTAL_ALIGNMENT_LEFT, maxf(10.0, x1 - x0 - 6), 11, AppTheme.TEXT)
	for c in cuts_of(ch.slices):
		var x := pos_to_x(c)
		draw_line(Vector2(x, TOP), Vector2(x, size.y), Color(1, 1, 1, 0.85), 1.5)
	if ch.reverse and ch.slices.is_empty():
		draw_string(_font, Vector2(pos_to_x(ch.sample_start) + 6, r.position.y + 14), "↺ 逆再生", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.8, 0.6, 1.0))

	# 切り取った外側は暗く
	var sx := pos_to_x(ch.sample_start)
	var ex := pos_to_x(ch.sample_end)
	draw_rect(Rect2(0, 0, sx, size.y), Color(0, 0, 0, 0.55))
	draw_rect(Rect2(ex, 0, size.x - ex, size.y), Color(0, 0, 0, 0.55))
	# つまみ
	for spec in [[sx, AppTheme.PLAY], [ex, AppTheme.RECORD]]:
		var x: float = spec[0]
		draw_line(Vector2(x, 0), Vector2(x, size.y), spec[1], 2.0)
		draw_colored_polygon(PackedVector2Array([Vector2(x - HANDLE_W, 0), Vector2(x + HANDLE_W, 0), Vector2(x, TOP - 2)]), spec[1])
	# 秒の目盛り
	var info: Dictionary = AudioEngine.stream.get_sample_info(ch.sample_path)
	var secs := float(info.get("seconds", 0.0))
	if secs > 0.0:
		var step := 0.1 if secs < 2.0 else (0.5 if secs < 8.0 else (1.0 if secs < 30.0 else 5.0))
		var t := step
		while t < secs:
			var x := pos_to_x(t / secs)
			draw_line(Vector2(x, TOP - 4), Vector2(x, TOP), Color(1, 1, 1, 0.3))
			if fmod(t + 0.0001, step * 2.0) < 0.001 or step >= 1.0:
				draw_string(_font, Vector2(x + 2, TOP - 4), "%.1fs" % t if step < 1.0 else "%ds" % roundi(t), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, AppTheme.TEXT_DIM)
			t += step


# ------------------------------------------------------------
# 操作
# ------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	var ch := channel()
	if ch == null:
		return
	var mb := event as InputEventMouseButton
	if mb:
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and mb.double_click:
			add_cut(x_to_pos(mb.position.x))
			_drag = Drag.NONE
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			_press_x = mb.position.x
			_old = ch.edit_values()
			_old["slices"] = ch.slices.duplicate(true)
			if absf(mb.position.x - pos_to_x(ch.sample_start)) <= HANDLE_W and (mb.position.y < TOP or _cut_near(mb.position.x) < 0):
				_drag = Drag.START
			elif absf(mb.position.x - pos_to_x(ch.sample_end)) <= HANDLE_W and (mb.position.y < TOP or _cut_near(mb.position.x) < 0):
				_drag = Drag.END
			else:
				_drag_cut = _cut_near(mb.position.x)
				_drag = Drag.CUT if _drag_cut >= 0 else Drag.NONE
		elif mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			if _drag == Drag.NONE and absf(mb.position.x - _press_x) < 3.0:
				audition_at(x_to_pos(mb.position.x))
			elif _drag != Drag.NONE:
				_commit("サンプルの編集 (%s)" % ch.name)
			_drag = Drag.NONE
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_open_menu(mb.position)
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm:
		var p := x_to_pos(mm.position.x)
		match _drag:
			Drag.START:
				ProjectMgr.preview_channel_values(ch, {"sample_start": minf(p, ch.sample_end - 0.001)})
			Drag.END:
				ProjectMgr.preview_channel_values(ch, {"sample_end": maxf(p, ch.sample_start + 0.001)})
			Drag.CUT:
				var cuts := cuts_of(ch.slices)
				var lo := float(ch.slices[_drag_cut].start) + 0.001
				var hi := float(ch.slices[_drag_cut + 1].end) - 0.001
				cuts[_drag_cut] = clampf(p, lo, hi)
				var first := float(ch.slices[0].start)
				var last := float(ch.slices[ch.slices.size() - 1].end)
				ProjectMgr.preview_channel_values(ch, {"slices": slices_from_cuts(first, last, Array(cuts), ch.slices)})
			_:
				var near := _cut_near(mm.position.x) >= 0 or absf(mm.position.x - pos_to_x(ch.sample_start)) <= HANDLE_W or absf(mm.position.x - pos_to_x(ch.sample_end)) <= HANDLE_W
				mouse_default_cursor_shape = Control.CURSOR_HSIZE if near else Control.CURSOR_POINTING_HAND
		queue_redraw()


func _commit(p_name: String) -> void:
	var ch := channel()
	if ch == null:
		return
	var now := ch.edit_values()
	now["slices"] = ch.slices.duplicate(true)
	var old := {}
	var vals := {}
	for k in now:
		if now[k] != _old.get(k):
			vals[k] = now[k]
			old[k] = _old[k]
	if not vals.is_empty():
		ProjectMgr.update_channel(ch, vals, p_name, old)


## p の位置に切れ目を足す（チョップしていなければ、始まり〜終わりを 2 つに）
func add_cut(p: float) -> void:
	var ch := channel()
	if ch == null or p <= ch.sample_start or p >= ch.sample_end:
		return
	var cuts := Array(cuts_of(ch.slices))
	var first := ch.sample_start if ch.slices.is_empty() else float(ch.slices[0].start)
	var last := ch.sample_end if ch.slices.is_empty() else float(ch.slices[ch.slices.size() - 1].end)
	cuts.append(p)
	ProjectMgr.update_channel(ch, {"slices": slices_from_cuts(first, last, cuts, _reverse_flags_for_insert(ch.slices, p))}, "チョップの切れ目を足す")


## 切れ目を足すと番号がずれるので、逆再生の印を位置で引き継げるように並べ直す
func _reverse_flags_for_insert(p_slices: Array, p_at: float) -> Array:
	var out := []
	for s in p_slices:
		out.append(s)
		if p_at > float(s.start) and p_at < float(s.end):
			out.append(s) # 分かれた後ろ側も同じ印
	return out


func audition_at(p: float) -> void:
	var ch := channel()
	if ch == null:
		return
	if ch.is_chopped():
		var i := _slice_at(p)
		if i >= 0:
			AudioEngine.preview_channel(ch, ChannelData.SLICE_KEY + i, ProjectMgr.project.ppq * 8)
	else:
		AudioEngine.preview_channel(ch, ch.root_key, ProjectMgr.project.ppq * 8)


func _open_menu(p_pos: Vector2) -> void:
	var ch := channel()
	_menu_pos = x_to_pos(p_pos.x)
	_menu.clear()
	var si := _slice_at(_menu_pos)
	if si >= 0:
		_menu.add_check_item("断片 %d を逆再生" % (si + 1), Menu.REVERSE_SLICE)
		_menu.set_item_checked(-1, bool(ch.slices[si].get("reverse", false)))
	_menu.add_item("ここで切る", Menu.CUT_HERE)
	_menu.set_item_disabled(-1, _menu_pos <= ch.sample_start or _menu_pos >= ch.sample_end)
	if _cut_near(p_pos.x) >= 0:
		_menu.add_item("この切れ目を消す", Menu.REMOVE_CUT)
		_menu.set_item_metadata(-1, _cut_near(p_pos.x))
	if ch.is_chopped():
		_menu.add_separator()
		_menu.add_item("チョップをやめる（切れ目をすべて消す）", Menu.CLEAR_SLICES)
	UiUtil.popup_at_mouse(_menu, self)


func _on_menu(p_id: int) -> void:
	var ch := channel()
	if ch == null:
		return
	match p_id:
		Menu.REVERSE_SLICE:
			var si := _slice_at(_menu_pos)
			if si >= 0:
				var sl := ch.slices.duplicate(true)
				sl[si]["reverse"] = not bool(sl[si].get("reverse", false))
				ProjectMgr.update_channel(ch, {"slices": sl}, "断片の逆再生")
		Menu.CUT_HERE:
			add_cut(_menu_pos)
		Menu.REMOVE_CUT:
			var idx := _menu.get_item_metadata(_menu.get_item_index(Menu.REMOVE_CUT)) as int
			var cuts := Array(cuts_of(ch.slices))
			cuts.remove_at(idx)
			var old := ch.slices.duplicate(true)
			old.remove_at(idx + 1) # 消した切れ目の後ろの断片の印は捨てる
			ProjectMgr.update_channel(ch, {"slices": slices_from_cuts(float(ch.slices[0].start), float(ch.slices[ch.slices.size() - 1].end), cuts, old)}, "チョップの切れ目を消す")
		Menu.CLEAR_SLICES:
			ProjectMgr.update_channel(ch, {"slices": []}, "チョップをやめる")
