class_name VoiceView
extends Control
## 歌を 1 音ずつ、ピアノロールのように表示して直す。
##
## ┌────┬ ルーラー（小節番号）───────────┐
## │鍵盤│ 音（枠）と、実際に歌った高さの線          │
##
##   音を上下にドラッグ     : 高さ（「半音に合わせる」がオンなら、半音ちょうどに。Alt を押している間は自由に）
##   音を左右にドラッグ     : タイミング。両端をつかむと長さ
##   空きをドラッグ         : 範囲選択（Shift / Ctrl で追加）
##   クリック               : その音を聴く    ダブルクリック: そこで分ける    右クリック: メニュー
##   ルーラーをクリック     : そこから聴く
##   ↑↓（Shift で 1 オクターブ）/ Delete / Ctrl+A / Esc : 高さ / 元に戻す / 全選択 / 選択解除
##   ホイール / Shift+ホイール / Ctrl+ホイール / 中ボタン : 縦 / 横スクロール / 横ズーム / つかんで動かす
## ドラッグ中は自分の中の写し（_work）だけを変え、離したら ProjectMgr に 1 回の Undo で渡す。

signal view_changed
signal selection_changed

enum Drag { NONE, UNDECIDED, PITCH, TIME, LEFT, RIGHT, BOX, PAN }
enum Menu { PLAY, SPLIT, JOIN, RESET }

const KEY_W := 56.0
const RULER_H := 22.0
const GRIP := 7.0
const SLOP := 4.0
const LOWEST := 24 ## 表示する一番低い音（C1）
const HIGHEST := 96 ## （C7）
const MIN_ZOOM := 10.0
const MAX_ZOOM := 1500.0
const PEAK_BUCKETS := 4000
const LINE_RANGE := 5.0 ## 音の高さからこれより離れた線は描かない（半音）

var row_h := 18.0
var zoom := 100.0 # 1 秒あたりの px
var scroll_x := 0.0
var scroll_y := 0.0
var snap_semitone := true
var snap_beats := 0.0 ## タイミングと長さを合わせる拍（0 なら合わせない）
var scale_mask := 0xfff ## 明るく見せる音（bit 0 = C）
var selection: Array = []: ## 選んでいる音の番号
	set(v):
		selection = v
		selection_changed.emit()
		queue_redraw()

var _work: Array = [] # 表示中の音（ドラッグ中は途中の値）
var _before: Array = [] # ドラッグを始める前の音
var _detected: Array = [] # 声から見つけたままの音
var _path := ""
var _pending := true # 表示されたときに読み込む（解析に時間がかかるので）
var _secs := 0.0
var _pitch := PackedFloat32Array()
var _pitch_step := 1.0 # 音程の 1 フレームの長さ（0..1）
var _peaks := PackedFloat32Array()
var _drag := Drag.NONE
var _press := Vector2.ZERO
var _press_scroll := Vector2.ZERO
var _anchor := -1
var _box_base: Array = []
var _box_end := Vector2.ZERO
var _sounded := -999 # ドラッグ中に最後に鳴らした高さ
var _hover := -1
var _menu: PopupMenu
var _menu_at := 0.0
var _menu_index := -1
var _part_from := 0.0 # 試聴している範囲（0..1）と始めた時刻
var _part_secs := 0.0
var _part_started := -1
var _auto_fit := false # 全体を表示したまま触っていない（開いた直後は大きさが決まっていないので、決まったら合わせ直す）
var _font: Font


func _ready() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = get_theme_default_font()
	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	ProjectMgr.selected_channel_changed.connect(_mark_reload)
	ProjectMgr.project_replaced.connect(_mark_reload)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_CHANNELS and _drag == Drag.NONE:
			_sync()
		queue_redraw())
	visibility_changed.connect(_load_if_visible)
	resized.connect(func() -> void:
		if _auto_fit:
			fit()
		_clamp_scroll()
		view_changed.emit())
	mouse_exited.connect(func() -> void:
		_hover = -1
		queue_redraw())
	mouse_entered.connect(func() -> void:
		var f := get_viewport().gui_get_focus_owner()
		if not (f is LineEdit or f is TextEdit):
			grab_focus())
	_load_if_visible.call_deferred()


func channel() -> ChannelData:
	var ch := ProjectMgr.selected_channel()
	return ch if ch and not ch.is_synth() and not ch.sample_path.is_empty() and not SfzInstrument.is_sfz(ch.sample_path) else null


func notes() -> Array:
	return _work


func _mark_reload() -> void:
	_pending = true
	_drag = Drag.NONE
	_load_if_visible()


func _load_if_visible() -> void:
	if not is_visible_in_tree():
		return
	if _pending:
		_load()
	else:
		_sync()


## チャンネルが変わった: 声を解析して、全体が見えるように合わせる
func _load() -> void:
	_pending = false
	_work = []
	_detected = []
	_pitch = PackedFloat32Array()
	_path = ""
	_secs = 0.0
	_part_started = -1
	var ch := channel()
	if ch:
		_path = ch.sample_path
		var file := SoundPacks.resolve(_path)
		var info: Dictionary = AudioEngine.stream.get_sample_info(file)
		_secs = float(info.get("seconds", 0.0))
		if _secs > 0.0:
			_pitch = AudioEngine.stream.get_pitch(file)
			_pitch_step = maxf(1.0, floorf(float(info.rate) * 0.005)) / float(info.frames)
			_peaks = AudioEngine.stream.get_waveform(file, 0.0, 1.0, PEAK_BUCKETS)
			_detected = VoiceNotes.from_detected(AudioEngine.stream.get_voice_notes(file))
			_work = _current_notes(ch)
	selection = []
	fit()


## 直していれば保存してある音、まだなら声から見つけた音
func _current_notes(p_ch: ChannelData) -> Array:
	return p_ch.voice_notes if not p_ch.voice_notes.is_empty() else _detected


## 値が外で変わったかもしれない（Undo・リセット・差し替え）
func _sync() -> void:
	var ch := channel()
	if _pending or (ch.sample_path if ch else "") != _path:
		_mark_reload()
		return
	if ch == null:
		return
	var now := _current_notes(ch)
	if now.size() != _work.size():
		selection = []
	_work = now
	_clamp_scroll()
	view_changed.emit()
	queue_redraw()


# ------------------------------------------------------------
# 座標
# ------------------------------------------------------------

## 鳴らしたときの全体の長さ（秒）
func total_seconds() -> float:
	var ch := channel()
	return maxf(0.001, _secs * ch.length_factor()) if ch else 0.001


## 全体のピッチ（サンプルのタブのつまみ）
func _offset() -> float:
	var ch := channel()
	return ch.pitch if ch else 0.0


func grid_rect() -> Rect2:
	return Rect2(KEY_W, RULER_H, maxf(1.0, size.x - KEY_W), maxf(1.0, size.y - RULER_H))


func content_width() -> float:
	return total_seconds() * zoom


func content_height() -> float:
	return (HIGHEST - LOWEST + 1) * row_h


func pos_to_x(p: float) -> float:
	return KEY_W + p * total_seconds() * zoom - scroll_x


func x_to_pos(x: float) -> float:
	return (x - KEY_W + scroll_x) / zoom / total_seconds()


## 高さ（小数あり）の行の真ん中
func key_to_y(p_key: float) -> float:
	return RULER_H + (HIGHEST - p_key + 0.5) * row_h - scroll_y


func y_to_key(y: float) -> float:
	return HIGHEST + 0.5 - (y - RULER_H + scroll_y) / row_h


func note_key(n: Dictionary) -> float:
	return n.key + n.shift + _offset()


func note_rect(n: Dictionary) -> Rect2:
	var x := pos_to_x(n.to_start)
	return Rect2(x, key_to_y(note_key(n)) - row_h * 0.5, maxf(3.0, pos_to_x(n.to_end) - x), row_h)


func note_at(p_pos: Vector2) -> int:
	if not grid_rect().has_point(p_pos):
		return -1
	var near := -1
	for i in _work.size():
		var r := note_rect(_work[i])
		if r.has_point(p_pos):
			return i
		if r.grow(2.0).has_point(p_pos):
			near = i
	return near


func set_scroll(p_x: float, p_y: float) -> void:
	_auto_fit = false
	scroll_x = p_x
	scroll_y = p_y
	_clamp_scroll()
	view_changed.emit()
	queue_redraw()


func _clamp_scroll() -> void:
	var g := grid_rect()
	scroll_x = clampf(scroll_x, 0.0, maxf(0.0, content_width() - g.size.x))
	scroll_y = clampf(scroll_y, 0.0, maxf(0.0, content_height() - g.size.y))


func zoom_at(p_x: float, p_factor: float) -> void:
	var sec := (p_x - KEY_W + scroll_x) / zoom
	zoom = clampf(zoom * p_factor, MIN_ZOOM, MAX_ZOOM)
	set_scroll(sec * zoom - (p_x - KEY_W), scroll_y)


## 歌っている所全体が見えるようにする
func fit() -> void:
	var g := grid_rect()
	var from := 0.0
	var to := 1.0
	var lo := 60.0
	var hi := 60.0
	if not _work.is_empty():
		from = maxf(0.0, _work[0].to_start - 0.2 / total_seconds())
		to = minf(1.0, _work[-1].to_end + 0.2 / total_seconds())
		var keys := _work.map(note_key)
		lo = keys.min()
		hi = keys.max()
	zoom = clampf(g.size.x / maxf(0.05, (to - from) * total_seconds()), MIN_ZOOM, MAX_ZOOM)
	set_scroll(from * total_seconds() * zoom, (HIGHEST - (lo + hi) * 0.5 + 0.5) * row_h - g.size.y * 0.5)
	_auto_fit = true


func _ticks_per_sec() -> float:
	return ProjectMgr.project.bpm / 60.0 * ProjectMgr.project.ppq


## 今のパターンでこのサンプルが始まる位置。置いていなければ 0（小節の線を曲に合わせるため）
func _placed_tick() -> int:
	var ch := channel()
	var pat := ProjectMgr.current_pattern()
	if ch == null or pat == null or ch.is_chopped():
		return 0
	var first := -1
	for n in pat.notes_for_channel(ch.id):
		first = n.tick if first < 0 else mini(first, n.tick)
	return maxi(0, first)


func tick_to_pos(p_tick: float) -> float:
	return channel().sample_start + (p_tick - _placed_tick()) / _ticks_per_sec() / total_seconds()


func pos_to_tick(p_pos: float) -> float:
	return _placed_tick() + (p_pos - channel().sample_start) * total_seconds() * _ticks_per_sec()


func _snap_pos(p_pos: float) -> float:
	if snap_beats <= 0.0:
		return p_pos
	var step := snap_beats * ProjectMgr.project.ticks_per_beat()
	return tick_to_pos(roundf(pos_to_tick(p_pos) / step) * step)


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_DARK)
	var ch := channel()
	if ch == null or _secs <= 0.0:
		return
	var g := grid_rect()
	var top := mini(HIGHEST, ceili(y_to_key(g.position.y)))
	var bottom := maxi(LOWEST, floori(y_to_key(g.end.y)))
	for k in range(bottom, top + 1):
		var used := (scale_mask >> posmod(k, 12)) & 1
		draw_rect(Rect2(g.position.x, key_to_y(k) - row_h * 0.5, g.size.x, row_h - 1), Color(0.2, 0.22, 0.26) if used else Color(0.145, 0.155, 0.18))
	_draw_beats(g)
	for r: Vector2 in [Vector2(0.0, ch.sample_start), Vector2(ch.sample_end, 1.0)]: # 切り取って鳴らない所
		if r.y > r.x:
			draw_rect(Rect2(pos_to_x(r.x), g.position.y, pos_to_x(r.y) - pos_to_x(r.x), g.size.y), Color(0, 0, 0, 0.45))
	for i in _work.size():
		_draw_note(i, ch)
	if _drag == Drag.BOX:
		var box := Rect2(_press, Vector2.ZERO).expand(_box_end)
		draw_rect(box, Color(1, 1, 1, 0.08))
		draw_rect(box, Color(1, 1, 1, 0.5), false)
	# ルーラー・再生位置・鍵盤（上に重ねる）
	draw_rect(Rect2(0, 0, size.x, RULER_H), AppTheme.PANEL_HEADER)
	_draw_ruler()
	var head := playing_pos()
	if head >= 0.0:
		var hx := pos_to_x(head)
		draw_line(Vector2(hx, 0), Vector2(hx, size.y), Color(1, 1, 1, 0.8), 1.5)
	draw_rect(Rect2(0, 0, KEY_W, size.y), AppTheme.PANEL_DARK)
	for k in range(bottom, top + 1):
		var r := Rect2(0, key_to_y(k) - row_h * 0.5, KEY_W - 2, row_h - 1)
		var black := NoteUtil.is_black(k)
		draw_rect(r, Color(0.16, 0.17, 0.2) if black else Color(0.82, 0.84, 0.88))
		draw_string(_font, Vector2(6, r.end.y - 4), NoteUtil.key_name(k), HORIZONTAL_ALIGNMENT_LEFT, KEY_W - 10, 11, AppTheme.TEXT_DIM if black else Color(0.15, 0.16, 0.2))
	draw_rect(Rect2(0, 0, KEY_W, RULER_H), AppTheme.PANEL_HEADER)


func _visible_ticks(p_step: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var last := pos_to_tick(x_to_pos(size.x))
	var t := ceilf(pos_to_tick(x_to_pos(KEY_W)) / p_step) * p_step
	while t <= last:
		out.append(t)
		t += p_step
	return out


func _draw_beats(g: Rect2) -> void:
	var p := ProjectMgr.project
	var px_per_beat := p.ticks_per_beat() / _ticks_per_sec() * zoom
	# [拍, 濃さ, これより狭ければ描かない（px）]
	for spec in [[0.25, 0.04, 10.0], [1.0, 0.1, 8.0], [float(p.ticks_per_bar()) / p.ticks_per_beat(), 0.28, 4.0]]:
		if px_per_beat * spec[0] < spec[2]:
			continue
		for t in _visible_ticks(spec[0] * p.ticks_per_beat()):
			var x := pos_to_x(tick_to_pos(t))
			draw_line(Vector2(x, g.position.y), Vector2(x, g.end.y), Color(1, 1, 1, spec[1]))


func _draw_ruler() -> void:
	var bar := ProjectMgr.project.ticks_per_bar()
	var last_x := -100.0
	for t in _visible_ticks(bar):
		var x := pos_to_x(tick_to_pos(t))
		if t >= 0.0 and x - last_x > 36.0: # 曲の始まりより前（カウントインなど）には番号を付けない
			draw_string(_font, Vector2(x + 4, 15), str(roundi(t / bar) + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, AppTheme.TEXT_DIM)
			last_x = x


func _draw_note(p_index: int, p_ch: ChannelData) -> void:
	var n: Dictionary = _work[p_index]
	var r := note_rect(n)
	if r.end.x < KEY_W or r.position.x > size.x:
		return
	var picked := selection.has(p_index)
	var edited := VoiceNotes.is_note_edited(n)
	var col := AppTheme.ACCENT if edited else p_ch.color
	draw_rect(r, Color(col, 0.6 if picked else 0.35))
	var x0 := maxf(r.position.x, KEY_W)
	var x1 := minf(r.end.x, size.x)
	var mid := r.position.y + r.size.y * 0.5
	var line := PackedVector2Array() # 歌った高さの線（直した分だけ動かして）
	var lines: Array[PackedVector2Array] = []
	var x := x0
	while x <= x1:
		var src: float = remap(x_to_pos(x), n.to_start, n.to_end, n.start, n.end)
		# 波形（言葉の頭や息の位置の目安）
		var b := clampi(int(src * PEAK_BUCKETS), 0, _peaks.size() / 2 - 1)
		var h := minf(0.5, maxf(absf(_peaks[b * 2]), absf(_peaks[b * 2 + 1]))) * r.size.y
		draw_line(Vector2(x, mid - h), Vector2(x, mid + h + 0.5), Color(col.lightened(0.3), 0.45), 2.0)
		var f := roundi(src / _pitch_step)
		# 検出が一瞬 1 オクターブ外れた所などは描かない
		if f >= 0 and f < _pitch.size() and _pitch[f] >= 0.0 and absf(_pitch[f] - n.key) < LINE_RANGE:
			line.append(Vector2(x, key_to_y(_pitch[f] + n.shift + _offset())))
		elif not line.is_empty():
			lines.append(line)
			line = PackedVector2Array()
		x += 2.0
	draw_rect(r, Color.WHITE if picked else Color(col.lightened(0.3), 1.0 if p_index == _hover else 0.6), false, 1.5 if picked else 1.0)
	lines.append(line)
	for l in lines:
		if l.size() >= 2:
			draw_polyline(l, Color(1, 1, 1, 0.85), 1.2, true)
	if r.size.x > 26.0:
		var key := note_key(n)
		var cents := roundi((key - roundf(key)) * 100.0)
		var text := NoteUtil.key_name(roundi(key))
		if absi(cents) >= 5 and r.size.x > 58.0:
			text += " %+d" % cents
		draw_string(_font, Vector2(maxf(r.position.x, KEY_W) + 3, r.position.y - 3), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, AppTheme.TEXT if picked or edited else AppTheme.TEXT_DIM)


# ------------------------------------------------------------
# 再生・試聴
# ------------------------------------------------------------

## p_from〜p_to（直した後の 0..1）を鳴らす
func play_part(p_from: float, p_to: float, p_notes: Variant = null) -> void:
	var ch := channel()
	if ch == null or p_to <= p_from:
		return
	_part_secs = AudioEngine.preview_part(ch, p_from, p_to, p_notes)
	_part_from = p_from
	_part_started = Time.get_ticks_msec()


func play_all() -> void:
	var ch := channel()
	if ch:
		play_part(ch.sample_start, ch.sample_end)


func stop_part() -> void:
	if _part_started >= 0:
		AudioEngine.stop_preview()
	_part_started = -1
	queue_redraw()


func _play_note(p_index: int, p_notes: Variant = null) -> void:
	if AudioEngine.is_playing() or p_index < 0 or p_index >= _work.size():
		return # 曲の再生中は、曲の中で聴く
	play_part(_work[p_index].to_start, _work[p_index].to_end, p_notes)


## 今鳴っている位置（0..1）。鳴っていなければ -1
func playing_pos() -> float:
	var ch := channel()
	if ch == null:
		return -1.0
	if AudioEngine.is_playing():
		return _song_pos(ch)
	if _part_started < 0:
		return -1.0
	var t := (Time.get_ticks_msec() - _part_started) / 1000.0 - AudioServer.get_output_latency()
	if t > _part_secs:
		_part_started = -1
		return -1.0
	return _part_from + maxf(0.0, t) / total_seconds()


func _song_pos(p_ch: ChannelData) -> float:
	if p_ch.is_chopped() or p_ch.reverse:
		return -1.0
	var p := ProjectMgr.project
	var now := AudioEngine.get_display_tick()
	var found := -1.0
	if AudioEngine.play_mode == AudioEngine.PlayMode.PATTERN:
		found = _started_at(p_ch, ProjectMgr.current_pattern(), now)
	else:
		for c in p.clips:
			if not c.is_automation() and now >= c.start_tick and now < c.start_tick + c.effective_length(p):
				found = maxf(found, _started_at(p_ch, p.find_pattern(c.pattern_id), now - c.start_tick))
	if found < 0.0:
		return -1.0
	var pos := p_ch.sample_start + found / _ticks_per_sec() / total_seconds()
	return pos if pos <= p_ch.sample_end else -1.0


## p_tick の時点で、このチャンネルのノートが始まってからの tick。鳴っていなければ -1
func _started_at(p_ch: ChannelData, p_pattern: PatternData, p_tick: float) -> float:
	var best := -1.0
	if p_pattern:
		for n in p_pattern.notes_for_channel(p_ch.id):
			if n.tick <= p_tick and (p_ch.one_shot or p_tick < n.end_tick()) and (best < 0.0 or p_tick - n.tick < best):
				best = p_tick - n.tick
	return best


func _process(_delta: float) -> void:
	if is_visible_in_tree() and (_part_started >= 0 or AudioEngine.is_playing()):
		queue_redraw()


# ------------------------------------------------------------
# 編集
# ------------------------------------------------------------

func _commit(p_notes: Array, p_name: String) -> void:
	var ch := channel()
	if ch == null:
		return
	if p_notes == _current_notes(ch): # 何も変わっていない
		_work = _current_notes(ch)
		queue_redraw()
		return
	_work = p_notes
	ProjectMgr.update_channel(ch, {"voice_notes": p_notes}, p_name)


## ボタンの対象: 選んだ音。選んでいなければ全部
func targets() -> Array:
	return selection if not selection.is_empty() else range(_work.size())


## 選んだ音（無ければ全部）を、一番近い音階の音に合わせる
func snap_to_scale(p_mask: int) -> void:
	_commit(VoiceNotes.snap_pitch(_work, targets(), p_mask, _offset()), "歌の音程を合わせる")


func shift_selection(p_semitones: float) -> void:
	if selection.is_empty():
		return
	_commit(VoiceNotes.shift_pitch(_work, selection, p_semitones), "歌の音程")
	_play_note(selection[0])


func reset_selection() -> void:
	if not selection.is_empty():
		_commit(VoiceNotes.reset_notes(_work, selection), "歌の音を元に戻す")


## 全部やめて、声から見つけたままの状態に戻す
func reset_all() -> void:
	var ch := channel()
	if ch and not ch.voice_notes.is_empty():
		selection = []
		ProjectMgr.update_channel(ch, {"voice_notes": []}, "歌の直しをすべて元に戻す")


func split_at(p_index: int, p_pos: float) -> void:
	var out := VoiceNotes.split(_work, p_index, p_pos, total_seconds())
	if out.size() == _work.size():
		return
	for i in [p_index, p_index + 1]: # 表示する高さを、分けた後のそれぞれに合わせる（音は変わらない）
		out[i].key = _sung_key(out[i])
	selection = []
	_commit(out, "歌の音を分ける")


## 選んだ音どうしをまとめて 1 つにする（1 つだけ選んでいれば、次の音と）
func join_selection() -> void:
	if selection.is_empty():
		return
	var first: int = selection.min()
	var last: int = maxi(selection.max(), first + 1)
	if last >= _work.size():
		return
	var out := _work
	for i in last - first:
		out = VoiceNotes.join(out, first)
	_commit(out, "歌の音をつなぐ")
	selection = [first]


## 音の範囲の、歌った高さの真ん中の値
func _sung_key(n: Dictionary) -> float:
	var v := Array(_pitch.slice(ceili(n.start / _pitch_step), floori(n.end / _pitch_step))).filter(func(m: float) -> bool: return m >= 0.0)
	v.sort()
	return v[v.size() / 2] if not v.is_empty() else n.key


func _on_menu(p_id: int) -> void:
	match p_id:
		Menu.PLAY:
			_play_note(_menu_index)
		Menu.SPLIT:
			split_at(_menu_index, _menu_at)
		Menu.JOIN:
			join_selection()
		Menu.RESET:
			reset_selection()


func _open_menu(p_index: int, p_pos: Vector2) -> void:
	if not selection.has(p_index):
		selection = [p_index]
	_menu_index = p_index
	_menu_at = x_to_pos(p_pos.x)
	_menu.clear()
	_menu.add_item("この音を聴く", Menu.PLAY)
	_menu.add_separator()
	_menu.add_item("ここで 2 つに分ける", Menu.SPLIT)
	_menu.add_item("選んだ音をつなぐ" if selection.size() > 1 else "次の音とつなぐ", Menu.JOIN)
	_menu.set_item_disabled(_menu.get_item_index(Menu.JOIN), selection.size() == 1 and p_index == _work.size() - 1)
	_menu.add_separator()
	_menu.add_item("元の高さ・長さに戻す", Menu.RESET)
	UiUtil.popup_at_mouse(_menu, self)


# ------------------------------------------------------------
# 入力
# ------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if channel() == null:
		return
	if event is InputEventMouseButton:
		_on_button(event)
	elif event is InputEventMouseMotion:
		_on_motion(event)
	elif event is InputEventKey and event.pressed and _drag == Drag.NONE:
		_on_key(event)


func _on_button(event: InputEventMouseButton) -> void:
	if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var dir := -1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
		if _drag == Drag.NONE:
			if event.is_command_or_control_pressed():
				zoom_at(event.position.x, 1.2 if dir < 0.0 else 1.0 / 1.2)
			elif event.shift_pressed:
				set_scroll(scroll_x + dir * 80.0, scroll_y)
			else:
				set_scroll(scroll_x, scroll_y + dir * row_h * 3.0)
		accept_event()
		return
	if not event.pressed:
		if _drag != Drag.NONE and event.button_index == (MOUSE_BUTTON_MIDDLE if _drag == Drag.PAN else MOUSE_BUTTON_LEFT):
			_end_drag()
			accept_event()
		return
	if _drag != Drag.NONE:
		return
	_auto_fit = false
	_press = event.position
	accept_event()
	var i := note_at(event.position)
	match event.button_index:
		MOUSE_BUTTON_MIDDLE:
			_drag = Drag.PAN
			_press_scroll = Vector2(scroll_x, scroll_y)
		MOUSE_BUTTON_RIGHT:
			if i >= 0:
				_open_menu(i, event.position)
		MOUSE_BUTTON_LEFT:
			if event.position.x < KEY_W:
				return
			if event.position.y < RULER_H:
				var from := clampf(x_to_pos(event.position.x), 0.0, 1.0)
				play_part(from, channel().sample_end if from < channel().sample_end else 1.0)
			elif i >= 0:
				_press_note(i, event)
			else:
				_drag = Drag.BOX
				_box_end = event.position
				_box_base = selection.duplicate() if event.shift_pressed or event.is_command_or_control_pressed() else []
				selection = _box_base.duplicate()


func _press_note(p_index: int, event: InputEventMouseButton) -> void:
	if event.double_click:
		split_at(p_index, x_to_pos(event.position.x))
		return
	if event.shift_pressed or event.is_command_or_control_pressed():
		var s := selection.duplicate()
		if s.has(p_index):
			s.erase(p_index)
		else:
			s.append(p_index)
		selection = s
		return
	if not selection.has(p_index):
		selection = [p_index]
	_anchor = p_index
	_before = _work
	_sounded = roundi(note_key(_work[p_index]))
	_drag = _edge_at(p_index, event.position.x)
	if _drag == Drag.NONE:
		_drag = Drag.UNDECIDED


## 端をつかんでいれば LEFT / RIGHT。短い音では、真ん中の 1/3 を移動用に残す
func _edge_at(p_index: int, p_x: float) -> Drag:
	var r := note_rect(_work[p_index])
	var grip := minf(GRIP, r.size.x / 3.0)
	if p_x <= r.position.x + grip:
		return Drag.LEFT
	if p_x >= r.end.x - grip:
		return Drag.RIGHT
	return Drag.NONE


func _on_motion(event: InputEventMouseMotion) -> void:
	var d := event.position - _press
	if _drag in [Drag.UNDECIDED, Drag.LEFT, Drag.RIGHT] and d.length() < SLOP and _work == _before:
		return # 押しただけで少し動いたのは、クリックとみなす
	if _drag == Drag.UNDECIDED:
		# 高さを直すつもりでタイミングまでずれないよう、先に動いた向きのどちらかに決める
		_drag = Drag.PITCH if absf(d.y) >= absf(d.x) else Drag.TIME
	match _drag:
		Drag.NONE:
			_hover = note_at(event.position)
			var edge := _hover >= 0 and _edge_at(_hover, event.position.x) != Drag.NONE
			mouse_default_cursor_shape = Control.CURSOR_HSIZE if edge else Control.CURSOR_POINTING_HAND if _hover >= 0 else Control.CURSOR_ARROW
		Drag.PAN:
			set_scroll(_press_scroll.x - d.x, _press_scroll.y - d.y)
		Drag.BOX:
			_box_end = event.position
			var box := Rect2(_press, Vector2.ZERO).expand(_box_end)
			var s := _box_base.duplicate()
			for i in _work.size():
				if box.intersects(note_rect(_work[i])) and not s.has(i):
					s.append(i)
			selection = s
		Drag.PITCH:
			_drag_pitch(-d.y / row_h, snap_semitone and not event.alt_pressed)
		Drag.TIME:
			var start: float = _before[_anchor].to_start
			_work = VoiceNotes.move_time(_before, selection, _snap_pos(start + d.x / zoom / total_seconds()) - start, total_seconds())
		Drag.LEFT, Drag.RIGHT:
			var right := _drag == Drag.RIGHT
			var edge: float = _before[_anchor].to_end if right else _before[_anchor].to_start
			_work = VoiceNotes.move_edge(_before, _anchor, right, _snap_pos(edge + d.x / zoom / total_seconds()), total_seconds())
	queue_redraw()


func _drag_pitch(p_semitones: float, p_snap: bool) -> void:
	var semi := p_semitones
	if p_snap:
		# つかんだ音がちょうど半音の高さになるように（一緒に選んだ音は同じだけ動く）
		var now := note_key(_before[_anchor])
		semi = roundf(now + semi) - now
	_work = VoiceNotes.shift_pitch(_before, selection, semi)
	var key := roundi(note_key(_work[_anchor]))
	if key != _sounded:
		_sounded = key
		_play_note(_anchor, _work)


func _end_drag() -> void:
	var was := _drag
	_drag = Drag.NONE
	var names := {Drag.PITCH: "歌の音程", Drag.TIME: "歌のタイミング", Drag.LEFT: "歌の音の長さ", Drag.RIGHT: "歌の音の長さ"}
	if was == Drag.UNDECIDED or (names.has(was) and _work == _before): # 動かさずに離した = クリック
		selection = [_anchor]
		_play_note(_anchor)
	elif names.has(was):
		_commit(_work, names[was])
		_play_note(_anchor)
	queue_redraw()


func _on_key(event: InputEventKey) -> void:
	match event.keycode:
		KEY_UP, KEY_DOWN:
			shift_selection((1.0 if event.keycode == KEY_UP else -1.0) * (12.0 if event.shift_pressed else 1.0))
		KEY_DELETE, KEY_BACKSPACE:
			if not event.echo:
				reset_selection()
		KEY_ESCAPE:
			selection = []
		KEY_A:
			if not event.is_command_or_control_pressed():
				return
			selection = range(_work.size())
		_:
			return
	accept_event()
