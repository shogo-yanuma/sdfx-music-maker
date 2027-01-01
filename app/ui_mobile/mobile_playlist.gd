class_name MobilePlaylist
extends Control
## スマホ用のプレイリスト（ソング）。上のバーで選んでいるパターンをトラックに並べて 1 曲にする。
##
##   ✏ 置く（mode = DRAW）
##     空いた所をタップ     : 選んでいるパターンを置く（そのまま動かすと位置を決められる）
##     クリップをタップ     : 消す
##     クリップをドラッグ   : 動かす（ほかのトラックへも）。右端をつかむと長さを変える（パターンより長いと繰り返して鳴る）
##   ✋ 動かす（mode = PAN）: 1 本指のドラッグで表示を動かす
##   選択（mode = SELECT。✏ も ✋ もオフ）
##     クリップをタップ     : 選ぶ／外す（複数選べる）。選んだクリップのパターンを開く（ステップ・ピアノロールで編集できる）
##     空いた所をドラッグ   : 四角で囲んで選ぶ。空いた所のタップで選択を外す
##     クリップをドラッグ   : 選んだクリップをまとめて動かす
##     削除・複製           : delete_selection() / duplicate_selection()
##   2 本指                : どちらのモードでも表示を動かす・ピンチで横の拡大縮小
##   上の帯（小節番号）     : 触った所から再生する（SONG の開始位置）
##   左のトラック名         : タップでミュート。いちばん下の「+」でトラックを足す
##
## オートメーションのクリップは表示するだけ（スマホ版ではまだ編集しない）。

signal view_changed
signal selection_changed

enum Mode { DRAW, PAN, SELECT }
enum Drag { NONE, CREATE, MOVE, RESIZE, PAN, RULER, SELECT_BOX, MOVE_SELECTION }

const HEADER_W := 64.0
const RULER_H := 30.0
const TRACK_H := 44.0
const RESIZE_GRIP := 16.0
const TAP_SLOP := 8.0
const MIN_ZOOM := 0.01
const MAX_ZOOM := 1.0

var mode := Mode.DRAW:
	set(v):
		mode = v
		if mode != Mode.SELECT:
			clear_selection()
var selection: Array[ClipData] = []
var zoom_x := 0.15 ## 1 tick あたりの幅（_ready で 1 小節 ≒ 110 にする）
var scroll_x := 0.0
var scroll_y := 0.0
var snap_ticks := 384 ## 置く・動かす単位（_ready で 1 小節）

var _drag := Drag.NONE
var _press_pos := Vector2.ZERO
var _moved := false
var _clip: ClipData
var _old: Dictionary = {}
var _grab_offset := 0
var _touches := {}
var _pinch_dist := 0.0
var _playhead := -1.0
var _box_end := Vector2.ZERO
var _sel_old: Array = []


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	_reset_units()
	ProjectMgr.project_changed.connect(func(_k: StringName) -> void:
		_prune_selection()
		queue_redraw())
	ProjectMgr.current_pattern_changed.connect(queue_redraw)
	ProjectMgr.project_replaced.connect(func() -> void:
		clear_selection()
		_reset_units()
		set_scroll(0, 0))
	AudioEngine.song_start_changed.connect(func(_t: int) -> void: queue_redraw())
	resized.connect(_clamp_scroll)


func _reset_units() -> void:
	snap_ticks = ProjectMgr.project.ticks_per_bar()
	zoom_x = 110.0 / snap_ticks


# ------------------------------------------------------------
# 座標
# ------------------------------------------------------------

func tick_to_x(p_tick: float) -> float:
	return HEADER_W + p_tick * zoom_x - scroll_x


func x_to_tick(p_x: float) -> float:
	return (p_x - HEADER_W + scroll_x) / zoom_x


func track_to_y(p_track: int) -> float:
	return RULER_H + p_track * TRACK_H - scroll_y


func y_to_track(p_y: float) -> int:
	return maxi(0, floori((p_y - RULER_H + scroll_y) / TRACK_H))


func clip_rect(p_clip: ClipData) -> Rect2:
	return Rect2(tick_to_x(p_clip.start_tick), track_to_y(p_clip.track) + 2,
		maxf(6.0, p_clip.effective_length(ProjectMgr.project) * zoom_x), TRACK_H - 4)


func clip_at(p_pos: Vector2) -> ClipData:
	if p_pos.x < HEADER_W or p_pos.y < RULER_H:
		return null
	var clips := ProjectMgr.project.clips
	for i in range(clips.size() - 1, -1, -1):
		if clip_rect(clips[i]).has_point(p_pos):
			return clips[i]
	return null


## 曲の終わり（最後のクリップの終わり）
func song_end() -> int:
	var e := 0
	for c in ProjectMgr.project.clips:
		e = maxi(e, c.start_tick + c.effective_length(ProjectMgr.project))
	return e


func content_size() -> Vector2:
	var bars := ceili(float(song_end()) / ProjectMgr.project.ticks_per_bar()) + 16 # 後ろに 16 小節ぶん空けておく
	return Vector2(bars * ProjectMgr.project.ticks_per_bar() * zoom_x, (ProjectMgr.project.track_count + 1) * TRACK_H)


func set_scroll(p_x: float, p_y: float) -> void:
	scroll_x = p_x
	scroll_y = p_y
	_clamp_scroll()


func _clamp_scroll() -> void:
	var c := content_size()
	scroll_x = clampf(scroll_x, 0.0, maxf(0.0, c.x - (size.x - HEADER_W)))
	scroll_y = clampf(scroll_y, 0.0, maxf(0.0, c.y - (size.y - RULER_H)))
	queue_redraw()
	view_changed.emit()


func set_zoom(p_zoom: float, p_anchor_x: float) -> void:
	var tick := x_to_tick(p_anchor_x)
	zoom_x = clampf(p_zoom, MIN_ZOOM, MAX_ZOOM)
	set_scroll(tick * zoom_x - (p_anchor_x - HEADER_W), scroll_y)


func snap_floor(p_tick: float) -> int:
	return int(floor(p_tick / snap_ticks)) * snap_ticks


func snap_round(p_tick: float) -> int:
	return roundi(p_tick / snap_ticks) * snap_ticks


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _process(_delta: float) -> void:
	var ph := -1.0
	if AudioEngine.is_playing() and AudioEngine.play_mode == AudioEngine.PlayMode.SONG:
		ph = AudioEngine.get_display_tick()
	if ph != _playhead:
		_playhead = ph
		queue_redraw()


func _draw() -> void:
	var p := ProjectMgr.project
	var font := get_theme_default_font()
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_DARK)
	var tracks := p.track_count
	for t in range(y_to_track(RULER_H), mini(tracks, y_to_track(size.y) + 1)):
		var y := track_to_y(t)
		draw_rect(Rect2(HEADER_W, y, size.x - HEADER_W, TRACK_H), Color(0.19, 0.2, 0.24) if t % 2 == 0 else Color(0.17, 0.18, 0.22))
		draw_line(Vector2(HEADER_W, y + TRACK_H), Vector2(size.x, y + TRACK_H), Color(0, 0, 0, 0.35))

	var bar := p.ticks_per_bar()
	var beat := p.ticks_per_beat()
	var step := beat if snap_ticks < bar and beat * zoom_x >= 8.0 else bar
	var t0 := maxi(0, int(x_to_tick(HEADER_W)) / step * step)
	while tick_to_x(t0) < size.x:
		var x := tick_to_x(t0)
		draw_line(Vector2(x, RULER_H), Vector2(x, size.y), Color(1, 1, 1, 0.18) if t0 % bar == 0 else Color(1, 1, 1, 0.06), 1.0)
		t0 += step

	for c in p.clips:
		var r := clip_rect(c)
		if r.end.x < HEADER_W or r.position.x > size.x or r.end.y < RULER_H or r.position.y > size.y:
			continue
		_draw_clip(c, r, p, font)

	if _drag == Drag.SELECT_BOX:
		var box := Rect2(_press_pos, _box_end - _press_pos).abs()
		draw_rect(box, Color(AppTheme.ACCENT, 0.15))
		draw_rect(box, AppTheme.ACCENT, false, 1.0)

	# 再生位置・開始位置
	var start_x := tick_to_x(AudioEngine.song_start_tick)
	if start_x >= HEADER_W:
		draw_line(Vector2(start_x, RULER_H), Vector2(start_x, size.y), Color(AppTheme.PLAY, 0.5), 1.0)
	if _playhead >= 0.0:
		var px := tick_to_x(_playhead)
		if px >= HEADER_W:
			draw_line(Vector2(px, RULER_H), Vector2(px, size.y), Color(1, 1, 1, 0.75), 2.0)

	# 上の帯（小節番号。触ると、そこから再生する）
	draw_rect(Rect2(HEADER_W, 0, size.x - HEADER_W, RULER_H), AppTheme.PANEL_HEADER)
	var every := maxi(1, ceili(36.0 / (bar * zoom_x))) # 番号が重ならないように間引く
	var b := maxi(0, int(x_to_tick(HEADER_W)) / bar)
	while tick_to_x(b * bar) < size.x:
		var bx := tick_to_x(b * bar)
		if bx >= HEADER_W - 1 and b % every == 0:
			draw_line(Vector2(bx, 0), Vector2(bx, RULER_H), Color(1, 1, 1, 0.35), 1.0)
			draw_string(font, Vector2(bx + 4, RULER_H - 9), str(b + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, AppTheme.TEXT_DIM)
		b += 1
	if start_x >= HEADER_W:
		draw_colored_polygon(PackedVector2Array([Vector2(start_x, RULER_H - 12), Vector2(start_x + 10, RULER_H - 6), Vector2(start_x, RULER_H)]), AppTheme.PLAY)
	draw_line(Vector2(HEADER_W, RULER_H), Vector2(size.x, RULER_H), AppTheme.BORDER, 1.0)

	# 左のトラック名（タップでミュート）
	draw_rect(Rect2(0, RULER_H, HEADER_W, size.y - RULER_H), AppTheme.PANEL)
	for t in range(y_to_track(RULER_H), mini(tracks + 1, y_to_track(size.y) + 1)):
		var y := track_to_y(t)
		if t == tracks:
			draw_string(font, Vector2(0, y + TRACK_H * 0.5 + 6), "+", HORIZONTAL_ALIGNMENT_CENTER, HEADER_W, 20, AppTheme.ACCENT)
			continue
		var muted := p.is_track_muted(t)
		draw_rect(Rect2(6, y + TRACK_H * 0.5 - 5, 10, 10), AppTheme.LED_OFF if muted else AppTheme.LED_ON)
		draw_string(font, Vector2(20, y + TRACK_H * 0.5 + 5), str(t + 1), HORIZONTAL_ALIGNMENT_LEFT, HEADER_W - 22, 13, AppTheme.TEXT_DIM if muted else AppTheme.TEXT)
		draw_line(Vector2(0, y + TRACK_H), Vector2(HEADER_W, y + TRACK_H), Color(0, 0, 0, 0.35))
	draw_rect(Rect2(0, 0, HEADER_W, RULER_H), AppTheme.PANEL_HEADER)
	draw_string(font, Vector2(8, RULER_H - 9), "再生", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, AppTheme.TEXT_DIM)


func _draw_clip(p_clip: ClipData, p_r: Rect2, p_project: SongProject, p_font: Font) -> void:
	var alpha := 0.4 if p_project.is_track_muted(p_clip.track) else 1.0
	if p_clip.is_automation():
		var a := p_project.find_automation(p_clip.automation_id)
		draw_rect(p_r, Color(AppTheme.AUTOMATION.darkened(0.6), alpha * 0.8))
		draw_string(p_font, p_r.position + Vector2(4, 14), a.name if a else "?", HORIZONTAL_ALIGNMENT_LEFT, p_r.size.x - 6, 11, Color(AppTheme.AUTOMATION, alpha))
		return
	var pat := p_project.find_pattern(p_clip.pattern_id)
	var col := pat.color if pat else Color.GRAY
	draw_rect(p_r, Color(col.darkened(0.55), alpha))
	draw_rect(Rect2(p_r.position, Vector2(p_r.size.x, 16)), Color(col.darkened(0.1), alpha))
	if pat and p_r.size.x > 16:
		draw_string(p_font, p_r.position + Vector2(4, 13), pat.name, HORIZONTAL_ALIGNMENT_LEFT, p_r.size.x - 8, 11, Color(0, 0, 0, 0.85 * alpha))
	var pat_len := pat.length_ticks(p_project) if pat else 0
	# ノートの縮小表示（パターンの音域を本体の高さに合わせる。繰り返し分も描く）
	if pat and not pat.notes.is_empty() and pat_len > 0:
		var lo := 127
		var hi := 0
		for n in pat.notes:
			lo = mini(lo, n.key)
			hi = maxi(hi, n.key)
		var body := Rect2(p_r.position.x, p_r.position.y + 18, p_r.size.x, p_r.size.y - 21)
		var span := maxf(1.0, hi - lo)
		var limit := p_clip.effective_length(p_project)
		var offset := 0
		while offset < limit:
			for n in pat.notes:
				if n.tick >= pat_len or offset + n.tick >= limit:
					continue
				var x := tick_to_x(p_clip.start_tick + offset + n.tick)
				var w := maxf(1.5, mini(n.length, limit - offset - n.tick) * zoom_x)
				var y := body.position.y + (1.0 - (n.key - lo) / span) * (body.size.y - 3)
				draw_rect(Rect2(x, y, w, 2.5), Color(col.lightened(0.35), alpha * (1.0 if offset == 0 else 0.7)))
			offset += pat_len
	# パターンより長いクリップは、繰り返しの境目に線
	if pat_len > 0:
		var rep := pat_len
		while rep < p_clip.effective_length(p_project):
			var x := tick_to_x(p_clip.start_tick + rep)
			draw_line(Vector2(x, p_r.position.y + 16), Vector2(x, p_r.end.y), Color(1, 1, 1, 0.25 * alpha), 1.0)
			rep += pat_len
	if selection.has(p_clip):
		draw_rect(p_r, Color.WHITE, false, 3.0) # 選んでいるクリップ
	elif pat == ProjectMgr.current_pattern():
		draw_rect(p_r, Color(1, 1, 1, 0.6 * alpha), false, 1.5) # 選んでいるパターン
	draw_rect(Rect2(p_r.end.x - 5, p_r.position.y + 18, 3, p_r.size.y - 22), Color(0, 0, 0, 0.35)) # 右端（長さを変える所）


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
		return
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
			set_scroll(scroll_x + dir * 80.0, scroll_y)
		else:
			set_scroll(scroll_x, scroll_y + dir * TRACK_H)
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
		if p_pos.x >= HEADER_W:
			_drag = Drag.RULER
		return
	if p_pos.x < HEADER_W:
		var t := y_to_track(p_pos.y)
		var p := ProjectMgr.project
		if t < p.track_count:
			ProjectMgr.set_track_muted(t, not p.is_track_muted(t))
		elif t == p.track_count:
			ProjectMgr.add_playlist_tracks(1)
		return
	if mode == Mode.PAN:
		_drag = Drag.PAN
		return
	if mode == Mode.SELECT:
		_clip = clip_at(p_pos)
		if _clip and _clip.is_automation():
			_clip = null
		_box_end = p_pos
		_drag = Drag.MOVE_SELECTION if _clip else Drag.SELECT_BOX
		return
	var hit := clip_at(p_pos)
	if hit:
		if hit.is_automation():
			return # オートメーションは表示だけ
		_clip = hit
		_old = ProjectMgr.clip_state(hit)
		var r := clip_rect(hit)
		_drag = Drag.RESIZE if p_pos.x >= r.end.x - RESIZE_GRIP and r.size.x > RESIZE_GRIP * 2 else Drag.MOVE
		_grab_offset = roundi(x_to_tick(p_pos.x)) - hit.start_tick
		return
	var pat := ProjectMgr.current_pattern()
	var track := y_to_track(p_pos.y)
	if pat == null or track >= ProjectMgr.project.track_count:
		return
	_clip = ClipData.create(track, maxi(0, snap_floor(x_to_tick(p_pos.x))), pat.id)
	_grab_offset = 0
	ProjectMgr.apply_clips_live([_clip] as Array[ClipData], [] as Array[ClipData])
	_drag = Drag.CREATE
	queue_redraw()


func _on_mouse_motion(mm: InputEventMouseMotion) -> void:
	if mm.position.distance_to(_press_pos) > TAP_SLOP:
		_moved = true
	match _drag:
		Drag.SELECT_BOX:
			_box_end = mm.position
			var box := Rect2(_press_pos, _box_end - _press_pos).abs()
			var sel: Array[ClipData] = []
			for c in ProjectMgr.project.clips:
				if not c.is_automation() and box.intersects(clip_rect(c)):
					sel.append(c)
			_set_selection(sel)
		Drag.MOVE_SELECTION:
			if not _moved:
				return
			if _sel_old.is_empty():
				if not selection.has(_clip):
					_set_selection([_clip])
				_sel_old = selection.map(ProjectMgr.clip_state)
			_move_selection(mm.position)
		Drag.PAN:
			set_scroll(scroll_x - mm.relative.x, scroll_y - mm.relative.y)
		Drag.RULER:
			queue_redraw()
		Drag.CREATE, Drag.MOVE:
			if not _moved:
				return
			if _drag == Drag.MOVE:
				_clip.start_tick = maxi(0, snap_round(x_to_tick(mm.position.x) - _grab_offset))
			else:
				_clip.start_tick = maxi(0, snap_floor(x_to_tick(mm.position.x)))
			_clip.track = clampi(y_to_track(mm.position.y), 0, ProjectMgr.project.track_count - 1)
			ProjectMgr.notify_clips_changed()
		Drag.RESIZE:
			var p := ProjectMgr.project
			var end := snap_round(x_to_tick(mm.position.x))
			_clip.length_ticks = maxi(maxi(p.ticks_per_step(), snap_ticks), end - _clip.start_tick)
			ProjectMgr.notify_clips_changed()


func _end(p_pos: Vector2) -> void:
	match _drag:
		Drag.SELECT_BOX:
			if not _moved:
				clear_selection()
		Drag.MOVE_SELECTION:
			if not _moved:
				var sel := selection.duplicate()
				if sel.has(_clip):
					sel.erase(_clip)
				else:
					sel.append(_clip)
					ProjectMgr.select_pattern(_clip.pattern_id) # 選んだクリップのパターンを開く
				_set_selection(sel)
			elif not _sel_old.is_empty():
				ProjectMgr.commit_clip_states("クリップの移動", selection.duplicate(), _sel_old.duplicate(), selection.map(ProjectMgr.clip_state))
		Drag.CREATE:
			ProjectMgr.edit_clips("クリップの配置", [_clip] as Array[ClipData], [] as Array[ClipData], true)
		Drag.MOVE, Drag.RESIZE:
			if not _moved and _drag == Drag.MOVE:
				ProjectMgr.edit_clips("クリップの削除", [] as Array[ClipData], [_clip] as Array[ClipData]) # タップは消す
			else:
				if _drag == Drag.MOVE:
					ProjectMgr.select_pattern(_clip.pattern_id) # 動かしたクリップのパターンを選ぶ（続けて編集できる）
				ProjectMgr.commit_clip_states("クリップの移動" if _drag == Drag.MOVE else "クリップの長さ",
					[_clip] as Array[ClipData], [_old], [ProjectMgr.clip_state(_clip)])
		Drag.RULER:
			AudioEngine.set_song_start(maxi(0, snap_floor(x_to_tick(p_pos.x))))
	_drag = Drag.NONE
	_clip = null
	_sel_old.clear()
	queue_redraw()


# ------------------------------------------------------------
# 選択
# ------------------------------------------------------------

func _set_selection(p_clips: Array) -> void:
	var sel: Array[ClipData] = []
	sel.assign(p_clips)
	selection = sel
	selection_changed.emit()
	queue_redraw()


func clear_selection() -> void:
	if selection.is_empty():
		return
	_set_selection([])


func _prune_selection() -> void:
	var clips := ProjectMgr.project.clips
	var kept := selection.filter(func(c: ClipData) -> bool: return clips.has(c))
	if kept.size() != selection.size():
		_set_selection(kept)


func _move_selection(p_pos: Vector2) -> void:
	var dt := snap_round(x_to_tick(p_pos.x) - x_to_tick(_press_pos.x))
	var dtr := y_to_track(p_pos.y) - y_to_track(_press_pos.y)
	var last := ProjectMgr.project.track_count - 1
	for st in _sel_old:
		dt = maxi(dt, -int(st.start_tick))
		dtr = clampi(dtr, -int(st.track), last - int(st.track))
	for i in selection.size():
		selection[i].start_tick = _sel_old[i].start_tick + dt
		selection[i].track = _sel_old[i].track + dtr
	ProjectMgr.notify_clips_changed()


func delete_selection() -> void:
	if selection.is_empty():
		return
	ProjectMgr.edit_clips("クリップの削除（%d）" % selection.size(), [] as Array[ClipData], selection.duplicate())
	clear_selection()


## 選んだクリップを、選んだ範囲のすぐ後ろ（小節・拍にそろえる）に複製して、複製したほうを選ぶ
func duplicate_selection() -> void:
	if selection.is_empty():
		return
	var p := ProjectMgr.project
	var first := selection[0].start_tick
	var last := 0
	for c in selection:
		first = mini(first, c.start_tick)
		last = maxi(last, c.start_tick + c.effective_length(p))
	var offset := maxi(snap_ticks, ceili(float(last - first) / snap_ticks) * snap_ticks)
	var copies: Array[ClipData] = []
	for c in selection:
		var n := c.copy()
		n.start_tick = c.start_tick + offset
		copies.append(n)
	ProjectMgr.edit_clips("クリップの複製（%d）" % copies.size(), copies, [] as Array[ClipData])
	_set_selection(copies)


func _cancel() -> void:
	match _drag:
		Drag.CREATE:
			ProjectMgr.apply_clips_live([] as Array[ClipData], [_clip] as Array[ClipData])
		Drag.MOVE, Drag.RESIZE:
			for k in _old:
				_clip.set(k, _old[k])
			ProjectMgr.notify_clips_changed()
		Drag.MOVE_SELECTION:
			for i in _sel_old.size():
				for k in _sel_old[i]:
					selection[i].set(k, _sel_old[i][k])
			ProjectMgr.notify_clips_changed()
	_drag = Drag.NONE
	_clip = null
	_sel_old.clear()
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
		set_scroll(scroll_x - sd.relative.x * 0.5, scroll_y - sd.relative.y * 0.5)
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
