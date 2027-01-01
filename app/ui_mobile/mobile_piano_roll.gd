class_name MobilePianoRoll
extends Control
## スマホ用のピアノロール。選択中のチャンネルのノートを、今のパターンに描く。
##
##   ✏ 書く（mode = DRAW）
##     空いた所をタップ     : ノートを置く（そのまま横に動かすと長さを伸ばす）
##     ノートをタップ       : 消す
##     ノートをドラッグ     : 動かす（時間と音の高さ）。右端をつかむと長さを変える
##   ✋ 動かす（mode = PAN）: 1 本指のドラッグで表示を動かす
##   選択（mode = SELECT。✏ も ✋ もオフ）
##     ノートをタップ       : 選ぶ／外す（続けてタップすると複数選べる）。空いた所のタップで選択を外す
##     空いた所をドラッグ   : 四角で囲んで選ぶ
##     ノートをドラッグ     : 選んだノートをまとめて動かす（選んでいないノートならそれだけ）
##     削除・複製           : delete_selection() / duplicate_selection()（画面のボタンから）
##   2 本指                : どちらのモードでも表示を動かす・ピンチで横の拡大縮小
##   左の鍵盤             : 押すとその音を鳴らし、横一列を光らせる。上下にドラッグすると表示を上下に動かす（どのモードでも）
##   上の帯（試聴の帯）     : 触った位置で鳴っている和音（選んでいるチャンネルのノート）を鳴らす。横になぞると動かしながら聴ける（PC 版の Alt+クリック）
##
## 1 本指の操作はマウスのイベント（タッチから作られる）で扱う。PC でもそのまま動く。
## 2 本指目が触れたら、1 本指でしていた操作は取り消して表示の移動に切り替える。

signal view_changed
signal selection_changed

enum Mode { DRAW, PAN, SELECT }
enum Drag { NONE, CREATE, MOVE, RESIZE, PAN, CHORD, SELECT_BOX, MOVE_SELECTION, KEYS }

const KEY_W := 64.0
const RULER_H := 30.0 ## 上の試聴の帯（小節番号）
const ROW_H := 26.0
const RESIZE_GRIP := 14.0 ## ノートの右端からこの幅はつかむと長さを変える
const TAP_SLOP := 8.0 ## これより動かなければタップ
const MIN_ZOOM := 0.05
const MAX_ZOOM := 3.0

var mode := Mode.DRAW:
	set(v):
		mode = v
		if mode != Mode.SELECT:
			clear_selection()
var selection: Array[NoteData] = []
var zoom_x := 0.3 ## 1 tick あたりの幅（_ready で 1 ステップ ≒ 30 にする）
var scroll_x := 0.0
var scroll_y := 0.0
var snap_ticks := 24 ## 置く位置と長さの単位（_ready でステップの長さ）
var last_length := 24 ## 次に置くノートの長さ（最後にさわったノートの長さ）

var _drag := Drag.NONE
var _press_pos := Vector2.ZERO
var _moved := false
var _note: NoteData
var _old: Dictionary = {}
var _grab_offset := 0 ## MOVE: 押した位置とノートの頭の差（tick）
var _touches := {} ## 触れている指（index -> 位置）
var _pinch_dist := 0.0
var _playhead := -1.0
var _chord_tick := -1.0 ## 試聴の帯で聴いている位置
var _chord_notes: Array[NoteData] = []
var _box_end := Vector2.ZERO
var held_key := -1 ## 鍵盤で押している音（横一列を光らせる）
var _sel_old: Array = [] ## MOVE_SELECTION: 動かす前の note_state


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	snap_ticks = ProjectMgr.project.ticks_per_step()
	last_length = snap_ticks
	zoom_x = 30.0 / snap_ticks
	ProjectMgr.project_changed.connect(func(_k: StringName) -> void:
		_prune_selection()
		queue_redraw())
	ProjectMgr.current_pattern_changed.connect(clear_selection)
	ProjectMgr.selected_channel_changed.connect(clear_selection)
	ProjectMgr.project_replaced.connect(func() -> void:
		clear_selection()
		snap_ticks = ProjectMgr.project.ticks_per_step()
		center_on_notes())
	resized.connect(_clamp_scroll)
	center_on_notes.call_deferred()


func channel() -> ChannelData:
	return ProjectMgr.selected_channel()


func pattern() -> PatternData:
	return ProjectMgr.current_pattern()


func notes() -> Array[NoteData]:
	var pat := pattern()
	var ch := channel()
	if pat == null or ch == null:
		return [] as Array[NoteData]
	return pat.notes_for_channel(ch.id)


# ------------------------------------------------------------
# 座標
# ------------------------------------------------------------

func tick_to_x(p_tick: float) -> float:
	return KEY_W + p_tick * zoom_x - scroll_x


func x_to_tick(p_x: float) -> float:
	return (p_x - KEY_W + scroll_x) / zoom_x


func key_to_y(p_key: int) -> float:
	return RULER_H + (127 - p_key) * ROW_H - scroll_y


func y_to_key(p_y: float) -> int:
	return clampi(127 - int(floor((p_y - RULER_H + scroll_y) / ROW_H)), 0, 127)


func note_rect(p_note: NoteData) -> Rect2:
	return Rect2(tick_to_x(p_note.tick), key_to_y(p_note.key), maxf(4.0, p_note.length * zoom_x), ROW_H)


func note_at(p_pos: Vector2) -> NoteData:
	if p_pos.x < KEY_W or p_pos.y < RULER_H:
		return null
	var list := notes()
	for i in range(list.size() - 1, -1, -1): # 上に描いたもの（後ろ）から
		if note_rect(list[i]).grow_individual(0, 2, 0, 2).has_point(p_pos):
			return list[i]
	return null


func _pattern_ticks() -> int:
	var pat := pattern()
	return pat.length_ticks(ProjectMgr.project) if pat else ProjectMgr.project.ticks_per_bar()


func content_size() -> Vector2:
	return Vector2(_pattern_ticks() * zoom_x + 200.0, 128 * ROW_H)


func set_scroll(p_x: float, p_y: float) -> void:
	scroll_x = p_x
	scroll_y = p_y
	_clamp_scroll()


func _clamp_scroll() -> void:
	var c := content_size()
	scroll_x = clampf(scroll_x, 0.0, maxf(0.0, c.x - (size.x - KEY_W)))
	scroll_y = clampf(scroll_y, 0.0, maxf(0.0, c.y - (size.y - RULER_H)))
	queue_redraw()
	view_changed.emit()


## ノートがあればその真ん中の高さ、無ければ C4〜C5 あたりを見せる
func center_on_notes() -> void:
	var list := notes()
	var mid := 66.0
	if not list.is_empty():
		var lo := 127
		var hi := 0
		for n in list:
			lo = mini(lo, n.key)
			hi = maxi(hi, n.key)
		mid = (lo + hi) * 0.5
	set_scroll(0.0, (127 - mid) * ROW_H - (size.y - RULER_H) * 0.5)


func set_zoom(p_zoom: float, p_anchor_x: float) -> void:
	var tick := x_to_tick(p_anchor_x)
	zoom_x = clampf(p_zoom, MIN_ZOOM, MAX_ZOOM)
	set_scroll(tick * zoom_x - (p_anchor_x - KEY_W), scroll_y)


func snap_floor(p_tick: float) -> int:
	return int(floor(p_tick / snap_ticks)) * snap_ticks


func snap_round(p_tick: float) -> int:
	return roundi(p_tick / snap_ticks) * snap_ticks


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _process(_delta: float) -> void:
	var ph := -1.0
	if AudioEngine.is_playing() and AudioEngine.play_mode == AudioEngine.PlayMode.PATTERN:
		ph = AudioEngine.get_display_tick()
	if ph != _playhead:
		_playhead = ph
		queue_redraw()


func _draw() -> void:
	var p := ProjectMgr.project
	var g := Rect2(KEY_W, 0, size.x - KEY_W, size.y)
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_DARK)
	var top := y_to_key(RULER_H)
	var bottom := y_to_key(size.y)
	for k in range(bottom, top + 1):
		var y := key_to_y(k)
		var black := [1, 3, 6, 8, 10].has(k % 12)
		draw_rect(Rect2(KEY_W, y, g.size.x, ROW_H), Color(0.15, 0.16, 0.19) if black else Color(0.19, 0.2, 0.24))
		draw_line(Vector2(KEY_W, y + ROW_H), Vector2(size.x, y + ROW_H), Color(0, 0, 0, 0.35))

	if held_key >= 0:
		draw_rect(Rect2(KEY_W, key_to_y(held_key), g.size.x, ROW_H), Color(AppTheme.ACCENT, 0.22)) # 押している鍵盤の横一列

	# 拍・小節の線とパターンの外
	var end_x := tick_to_x(_pattern_ticks())
	if end_x < size.x:
		draw_rect(Rect2(maxf(end_x, KEY_W), 0, size.x - maxf(end_x, KEY_W), size.y), Color(0, 0, 0, 0.35))
	var beat := p.ticks_per_beat()
	var bar := p.ticks_per_bar()
	var t := maxi(0, int(x_to_tick(KEY_W)) / snap_ticks * snap_ticks)
	while tick_to_x(t) < size.x:
		var x := tick_to_x(t)
		var col := Color(1, 1, 1, 0.22) if t % bar == 0 else (Color(1, 1, 1, 0.1) if t % beat == 0 else Color(1, 1, 1, 0.04))
		draw_line(Vector2(x, RULER_H), Vector2(x, size.y), col, 2.0 if t % bar == 0 else 1.0)
		t += snap_ticks

	# ノート
	var ch := channel()
	var base := ch.color if ch else AppTheme.ACCENT
	for n in notes():
		var r := note_rect(n)
		if r.end.x < KEY_W or r.position.x > size.x or r.end.y < 0 or r.position.y > size.y:
			continue
		var c := base.lerp(Color.WHITE, 0.15) if n == _note else base
		draw_rect(r.grow(-1), c.darkened(0.35 * (1.0 - n.velocity)))
		if selection.has(n):
			draw_rect(r.grow(-1), Color.WHITE, false, 2.0)
		draw_rect(Rect2(r.end.x - 4, r.position.y + 3, 2, r.size.y - 6), Color(0, 0, 0, 0.35)) # 右端（長さを変える所）の目印

	if _playhead >= 0.0:
		var px := tick_to_x(_playhead)
		if px >= KEY_W:
			draw_line(Vector2(px, 0), Vector2(px, size.y), Color(1, 1, 1, 0.7), 2.0)

	if _drag == Drag.SELECT_BOX:
		var box := Rect2(_press_pos, _box_end - _press_pos).abs()
		draw_rect(box, Color(AppTheme.ACCENT, 0.15))
		draw_rect(box, AppTheme.ACCENT, false, 1.0)
	if _chord_tick >= 0.0:
		var cx := tick_to_x(_chord_tick)
		draw_line(Vector2(cx, RULER_H), Vector2(cx, size.y), Color(AppTheme.ACCENT, 0.8), 2.0)
		for n in _chord_notes:
			draw_rect(note_rect(n), Color(1, 1, 1, 0.35))

	# 試聴の帯（小節番号）
	draw_rect(Rect2(KEY_W, 0, size.x - KEY_W, RULER_H), AppTheme.PANEL_HEADER)
	var font := get_theme_default_font()
	var b := 0
	while tick_to_x(b) < size.x:
		var bx := tick_to_x(b)
		if bx >= KEY_W - 1:
			draw_line(Vector2(bx, 0), Vector2(bx, RULER_H), Color(1, 1, 1, 0.35), 1.0)
			draw_string(font, Vector2(bx + 4, RULER_H - 9), str(b / bar + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, AppTheme.TEXT_DIM)
		b += bar
	if _chord_tick >= 0.0:
		var cx := tick_to_x(_chord_tick)
		draw_rect(Rect2(cx - 5, 0, 10, RULER_H), AppTheme.ACCENT)
	draw_line(Vector2(KEY_W, RULER_H), Vector2(size.x, RULER_H), AppTheme.BORDER, 1.0)

	# 鍵盤
	draw_rect(Rect2(0, RULER_H, KEY_W, size.y - RULER_H), AppTheme.PANEL)
	for k in range(bottom, top + 1):
		var y := key_to_y(k)
		if y + ROW_H <= RULER_H:
			continue
		var black := [1, 3, 6, 8, 10].has(k % 12)
		var key_col := Color(0.12, 0.12, 0.14) if black else Color(0.82, 0.83, 0.86)
		if k == held_key:
			key_col = AppTheme.ACCENT
		draw_rect(Rect2(0, y + 1, KEY_W - 2, ROW_H - 2), key_col)
		var label := _key_label(k)
		if label != "":
			draw_string(font, Vector2(4, y + ROW_H * 0.5 + 5), label, HORIZONTAL_ALIGNMENT_LEFT, KEY_W - 6, 12,
				Color(0.85, 0.85, 0.9) if black else Color(0.15, 0.15, 0.2))
	# 左上の角（帯の説明。鍵盤より上に描く）
	draw_rect(Rect2(0, 0, KEY_W, RULER_H), AppTheme.PANEL_HEADER)
	draw_string(get_theme_default_font(), Vector2(8, RULER_H - 9), "試聴", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, AppTheme.TEXT_DIM)


## 鍵盤に出す名前（GM のドラムならドラムの名前、それ以外は C だけ）
func _key_label(p_key: int) -> String:
	var ch := channel()
	if ch and ch.is_gm_drums():
		return GmCatalog.drum_note_name(p_key)
	return NoteUtil.key_name(p_key) if p_key % 12 == 0 else ""


# ------------------------------------------------------------
# 入力
# ------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	var st := event as InputEventScreenTouch
	if st:
		_on_touch(st)
		return
	var sd := event as InputEventScreenDrag
	if sd:
		_on_screen_drag(sd)
		return
	if _touches.size() >= 2:
		return # 2 本指の間はマウス（1 本目の指から作られたもの）を無視する
	var mb := event as InputEventMouseButton
	if mb:
		_on_mouse_button(mb)
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _drag != Drag.NONE:
		_on_mouse_motion(mm)
		accept_event()


func _on_mouse_button(mb: InputEventMouseButton) -> void:
	if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		if not mb.pressed:
			return
		var dir := -1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
		if mb.is_command_or_control_pressed():
			set_zoom(zoom_x * (0.85 if dir > 0 else 1.0 / 0.85), mb.position.x)
		elif mb.shift_pressed:
			set_scroll(scroll_x + dir * 60.0, scroll_y)
		else:
			set_scroll(scroll_x, scroll_y + dir * ROW_H * 3)
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if mb.pressed:
		_begin(mb.position)
	else:
		_end(mb.position)


func _begin(p_pos: Vector2) -> void:
	_press_pos = p_pos
	_moved = false
	if p_pos.y < RULER_H:
		if p_pos.x >= KEY_W:
			_drag = Drag.CHORD # 試聴の帯はどちらのモードでも和音を聴く
			audition_chord(x_to_tick(p_pos.x))
		return
	if p_pos.x < KEY_W:
		_drag = Drag.KEYS # 鍵盤: 押すと鳴らし、上下にドラッグすると表示を動かす
		held_key = y_to_key(p_pos.y)
		if channel():
			AudioEngine.preview_channel(channel(), held_key)
		queue_redraw()
		return
	if mode == Mode.PAN:
		_drag = Drag.PAN
		return
	if mode == Mode.SELECT:
		_note = note_at(p_pos)
		_box_end = p_pos
		_drag = Drag.MOVE_SELECTION if _note else Drag.SELECT_BOX
		return
	var pat := pattern()
	var ch := channel()
	if pat == null or ch == null:
		return
	var hit := note_at(p_pos)
	if hit:
		_note = hit
		_old = ProjectMgr.note_state(hit)
		last_length = hit.length
		var r := note_rect(hit)
		_drag = Drag.RESIZE if p_pos.x >= r.end.x - RESIZE_GRIP and r.size.x > RESIZE_GRIP * 2 else Drag.MOVE
		_grab_offset = roundi(x_to_tick(p_pos.x)) - hit.tick
	else:
		var tick := snap_floor(x_to_tick(p_pos.x))
		if tick < 0 or tick >= _pattern_ticks():
			return
		_note = NoteData.create(ch.id, tick, last_length, y_to_key(p_pos.y))
		ProjectMgr.apply_notes_live(pat, [_note] as Array[NoteData], [] as Array[NoteData])
		_drag = Drag.CREATE
		AudioEngine.preview_channel(ch, _note.key)
	queue_redraw()


func _on_mouse_motion(mm: InputEventMouseMotion) -> void:
	if mm.position.distance_to(_press_pos) > TAP_SLOP:
		_moved = true
	match _drag:
		Drag.KEYS:
			if _moved:
				if held_key >= 0:
					held_key = -1 # スクロールを始めたら光らせるのをやめる
					AudioEngine.stop_preview()
				set_scroll(scroll_x, scroll_y - mm.relative.y)
		Drag.SELECT_BOX:
			_box_end = mm.position
			var box := Rect2(_press_pos, _box_end - _press_pos).abs()
			var sel: Array[NoteData] = []
			for n in notes():
				if box.intersects(note_rect(n)):
					sel.append(n)
			_set_selection(sel)
		Drag.MOVE_SELECTION:
			if not _moved:
				return
			if _sel_old.is_empty():
				if not selection.has(_note):
					_set_selection([_note] as Array[NoteData])
				_sel_old = selection.map(ProjectMgr.note_state)
			_move_selection(mm.position)
		Drag.CHORD:
			audition_chord(x_to_tick(mm.position.x))
		Drag.PAN:
			set_scroll(scroll_x - mm.relative.x, scroll_y - mm.relative.y)
		Drag.CREATE:
			var end := snap_round(x_to_tick(mm.position.x))
			_note.length = maxi(snap_ticks, end - _note.tick)
			ProjectMgr.notify_notes_changed()
		Drag.RESIZE:
			var end := snap_round(x_to_tick(mm.position.x))
			_note.length = maxi(snap_ticks, end - _note.tick)
			ProjectMgr.notify_notes_changed()
		Drag.MOVE:
			if not _moved:
				return
			var tick := clampi(snap_round(x_to_tick(mm.position.x) - _grab_offset), 0, maxi(0, _pattern_ticks() - snap_ticks))
			var key := y_to_key(mm.position.y)
			if key != _note.key and channel():
				AudioEngine.preview_channel(channel(), key)
			_note.tick = tick
			_note.key = key
			ProjectMgr.notify_notes_changed()


func _end(_p_pos: Vector2) -> void:
	var pat := pattern()
	match _drag:
		Drag.SELECT_BOX:
			if not _moved:
				clear_selection() # 空いた所のタップは選択を外す
		Drag.MOVE_SELECTION:
			if not _moved:
				var sel := selection.duplicate()
				if sel.has(_note):
					sel.erase(_note)
				else:
					sel.append(_note)
				_set_selection(sel)
				if channel():
					AudioEngine.preview_channel(channel(), _note.key)
			elif not _sel_old.is_empty():
				ProjectMgr.commit_note_states("ノートの移動", selection.duplicate(), _sel_old.duplicate(), selection.map(ProjectMgr.note_state))
		Drag.CREATE:
			last_length = _note.length
			ProjectMgr.edit_notes("ノートの入力", pat, [_note] as Array[NoteData], [] as Array[NoteData], true)
		Drag.MOVE, Drag.RESIZE:
			if not _moved and _drag == Drag.MOVE:
				ProjectMgr.edit_notes("ノートの削除", pat, [] as Array[NoteData], [_note] as Array[NoteData]) # タップは消す
			else:
				if _drag == Drag.RESIZE:
					last_length = _note.length
				ProjectMgr.commit_note_states("ノートの移動" if _drag == Drag.MOVE else "ノートの長さ",
					[_note] as Array[NoteData], [_old], [ProjectMgr.note_state(_note)])
	_drag = Drag.NONE
	_note = null
	held_key = -1
	_sel_old.clear()
	_chord_tick = -1.0
	_chord_notes.clear()
	queue_redraw()


# ------------------------------------------------------------
# 選択
# ------------------------------------------------------------

func _set_selection(p_notes: Array) -> void:
	var sel: Array[NoteData] = []
	sel.assign(p_notes)
	selection = sel
	selection_changed.emit()
	queue_redraw()


func clear_selection() -> void:
	if selection.is_empty():
		return
	_set_selection([])


## 消えたノート（Undo・チャンネルの削除など）を選択から外す
func _prune_selection() -> void:
	var list := notes()
	var kept := selection.filter(func(n: NoteData) -> bool: return list.has(n))
	if kept.size() != selection.size():
		_set_selection(kept)


## 選んだノートを、押した所からの差だけ動かす（時間はスナップ、音の高さは 0..127 に収める）
func _move_selection(p_pos: Vector2) -> void:
	var dt := snap_round(x_to_tick(p_pos.x) - x_to_tick(_press_pos.x))
	var dk := y_to_key(p_pos.y) - y_to_key(_press_pos.y)
	for st in _sel_old:
		dt = maxi(dt, -int(st.tick))
		dk = clampi(dk, -int(st.key), 127 - int(st.key))
	var key_changed := false
	for i in selection.size():
		var n := selection[i]
		var st: Dictionary = _sel_old[i]
		if n.key != st.key + dk:
			key_changed = true
		n.tick = st.tick + dt
		n.key = st.key + dk
	if key_changed and channel():
		AudioEngine.preview_channel(channel(), _note.key)
	ProjectMgr.notify_notes_changed()


func delete_selection() -> void:
	if selection.is_empty() or pattern() == null:
		return
	ProjectMgr.edit_notes("ノートの削除（%d）" % selection.size(), pattern(), [] as Array[NoteData], selection.duplicate())
	clear_selection()


## 選んだノートを、選んだ範囲のすぐ後ろ（スナップにそろえる）に複製して、複製したほうを選ぶ
func duplicate_selection() -> void:
	if selection.is_empty() or pattern() == null:
		return
	var first := selection[0].tick
	var last := 0
	for n in selection:
		first = mini(first, n.tick)
		last = maxi(last, n.end_tick())
	var offset := maxi(snap_ticks, ceili(float(last - first) / snap_ticks) * snap_ticks)
	var copies: Array[NoteData] = []
	for n in selection:
		copies.append(n.copy(n.tick + offset))
	ProjectMgr.edit_notes("ノートの複製（%d）" % copies.size(), pattern(), copies, [] as Array[NoteData])
	_set_selection(copies)


## p_tick で鳴っているノート（選んでいるチャンネル）
func notes_at_tick(p_tick: float) -> Array[NoteData]:
	var out: Array[NoteData] = []
	for n in notes():
		if n.tick <= p_tick and p_tick < n.end_tick():
			out.append(n)
	return out


## その位置の和音を鳴らす（PC 版の Alt+クリックと同じ）。なぞっている間は、組み合わせが変わったときだけ鳴らし直す
func audition_chord(p_tick: float) -> void:
	_chord_tick = clampf(p_tick, 0.0, maxf(0.0, _pattern_ticks() - 1))
	var found := notes_at_tick(_chord_tick)
	var same := found.size() == _chord_notes.size() and found.all(func(n: NoteData) -> bool: return _chord_notes.has(n))
	if not same:
		_chord_notes = found
		var ch := channel()
		if ch:
			for n in found:
				AudioEngine.preview_channel(ch, n.key, maxi(1, n.end_tick() - int(_chord_tick)), n.velocity)
	queue_redraw()


## 1 本指でしていた操作を取り消す（2 本指目が触れたとき）
func _cancel() -> void:
	match _drag:
		Drag.CREATE:
			ProjectMgr.apply_notes_live(pattern(), [] as Array[NoteData], [_note] as Array[NoteData])
		Drag.MOVE, Drag.RESIZE:
			for k in _old:
				_note.set(k, _old[k])
			ProjectMgr.notify_notes_changed()
		Drag.MOVE_SELECTION:
			for i in _sel_old.size():
				for k in _sel_old[i]:
					selection[i].set(k, _sel_old[i][k])
			ProjectMgr.notify_notes_changed()
	_drag = Drag.NONE
	_note = null
	held_key = -1
	_sel_old.clear()
	_chord_tick = -1.0
	_chord_notes.clear()
	queue_redraw()


func _on_touch(st: InputEventScreenTouch) -> void:
	if st.pressed:
		_touches[st.index] = st.position
		if _touches.size() == 2:
			_cancel()
			_pinch_dist = _touch_distance()
	else:
		_touches.erase(st.index)
	accept_event()


func _on_screen_drag(sd: InputEventScreenDrag) -> void:
	if not _touches.has(sd.index):
		return
	_touches[sd.index] = sd.position
	if _touches.size() >= 2:
		set_scroll(scroll_x - sd.relative.x * 0.5, scroll_y - sd.relative.y * 0.5) # 2 本の指の平均で動かす
		var d := _touch_distance()
		if _pinch_dist > 0.0 and d > 0.0:
			var v := _touches.values()
			var center: Vector2 = (v[0] + v[1]) * 0.5
			set_zoom(zoom_x * d / _pinch_dist, center.x)
		_pinch_dist = d
	accept_event()


func _touch_distance() -> float:
	var v := _touches.values()
	return (v[0] as Vector2).distance_to(v[1]) if v.size() >= 2 else 0.0
