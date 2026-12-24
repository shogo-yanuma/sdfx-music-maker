class_name PianoRollView
extends Control
## ピアノロールの描画と操作。選択中のチャンネル × 選択中のパターンのノートを編集する。
##
## ┌────┬ ルーラー（小節番号）───────────┐
## │鍵盤│ グリッド（ノート）                  │
## ├────┼ ベロシティ ───────────────────┤
##
## 操作（FL Studio に合わせている）
##   ツール「描く」: 左クリック（空き）でノートを置く（そのままドラッグで移動）。空きを長押し（0.4 秒動かさない）で範囲選択
##   ツール「選択」: 左ドラッグ（空き）で範囲選択（Shift で追加）。ノートは置かない
##   左ドラッグ（ノート） : 移動。右端をつかむと長さ変更。Shift+ドラッグで複製
##   右クリック/ドラッグ  : 削除
##   Ctrl+ドラッグ        : 範囲選択（Ctrl+クリックで選択の追加・解除）
##   ホイール / Shift+ホイール / Ctrl+ホイール : 縦スクロール / 横スクロール / 横ズーム
##   Alt+ホイール         : ノートのベロシティ
##   中ボタンドラッグ     : スクロール
##   Delete / Ctrl+A / Esc / ↑↓（Shift で 1 オクターブ）: 削除 / 全選択 / 選択解除 / 移調
##   ←→（Shift で 1 小節）: 選択中のノートを左右にずらす
##   R                    : 選択中のノートを逆再生に切り替え（サンプル・チョップの断片）
##   Ctrl+X / C / V / D   : 切り取り / コピー / 貼り付け（マウスの位置、外なら続き）/ すぐ後ろに複製
##   鍵盤クリック         : 試聴
##   ルーラーをドラッグ   : PAT で繰り返すループ範囲（右クリックで解除）
##   Alt+クリック/ドラッグ: その位置で鳴っているノート（和音）を試聴
##   ベロシティ欄のドラッグ: ベロシティを描く

signal view_changed ## スクロール・ズーム・内容の大きさが変わった（スクロールバーの更新用）
signal tool_changed(tool: Tool)
signal selection_changed ## 選択・クリップボードが変わった（ツールバーのボタンの有効／無効用）

enum Drag { NONE, MOVE, RESIZE, SELECT_BOX, ERASE, VELOCITY, KEYS, PAN, CHORD, LOOP }
enum Tool { DRAW, SELECT } ## 描く: 空いた所のクリックでノートを置く / 選択: 空いた所のドラッグで範囲選択

const KEY_W := 64.0
const RULER_H := 22.0
const VEL_H := 72.0
const RESIZE_GRIP := 6.0
const LONG_PRESS_MS := 400 ## 描くツールで空きをこの時間押し続けると範囲選択になる
const LONG_PRESS_SLOP := 4.0 ## これより動いたら長押しではなくドラッグ
const MIN_ZOOM := 0.15
const MAX_ZOOM := 6.0

var row_h := 14.0
var zoom_x := 0.9 # 1 tick あたりの px
var scroll_x := 0.0
var scroll_y := 0.0
var snap_ticks := 24 # 0 ならスナップしない

var selection: Array[NoteData] = []:
	set(v):
		selection = v
		selection_changed.emit()
var tool := Tool.DRAW
## コピーしたノート（チャンネルによらない。{tick（先頭からの相対）, length, key, velocity}）。パターン・チャンネルをまたいで貼れる
static var clipboard: Array = []
var _paste_tick := 0 # ボタンで貼り付けるときの位置（前回貼ったものの直後に続ける）
var last_length := 24 ## 次に置くノートの長さ（最後にさわった・置いた・長さを変えたノートと同じ）
var last_velocity := 0.8

var _drag := Drag.NONE
var _press_pos := Vector2.ZERO
var _anchor: NoteData
var _drag_notes: Array[NoteData] = []
var _drag_old: Array = [] # note_state の配列
var _creating: Array[NoteData] = [] # このドラッグで新しく作ったノート（置いた・複製した）
var _erased: Array[NoteData] = []
var _box_end := Vector2.ZERO
var _box_base: Array[NoteData] = []
var _preview_key := -1
var _chord_tick := -1.0 # Alt+クリックで試聴している位置
var _hold_pending := false # 空きに置いた直後で、長押しで範囲選択に切り替わる可能性がある
var _hold_start_msec := 0
var _chord_notes: Array[NoteData] = []
var _last_channel_id := -1
var _font: Font
var _live_keys := {} # 鍵盤（MIDI / PC キーボード）で押さえている音


func _ready() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = get_theme_default_font()
	LiveInput.live_note.connect(func(k: int, on: bool) -> void:
		if on:
			_live_keys[k] = true
		else:
			_live_keys.erase(k)
		queue_redraw())
	ProjectMgr.project_changed.connect(func(_k: StringName) -> void: _on_content_changed())
	ProjectMgr.project_replaced.connect(_on_target_changed)
	ProjectMgr.current_pattern_changed.connect(_on_target_changed)
	ProjectMgr.selected_channel_changed.connect(_on_target_changed)
	resized.connect(func() -> void:
		_clamp_scroll()
		view_changed.emit())
	mouse_entered.connect(_focus_on_hover)
	_on_target_changed.call_deferred()


## マウスを乗せただけでキー操作（Ctrl+V など）が届くようにする。文字を入力中の欄からは奪わない
func _focus_on_hover() -> void:
	var owner_ctrl := get_viewport().gui_get_focus_owner()
	if owner_ctrl is LineEdit or owner_ctrl is TextEdit:
		return
	grab_focus()


# ------------------------------------------------------------
# 対象のデータ
# ------------------------------------------------------------

func channel() -> ChannelData:
	return ProjectMgr.selected_channel()


func pattern() -> PatternData:
	return ProjectMgr.current_pattern()


func notes() -> Array[NoteData]:
	var ch := channel()
	var pat := pattern()
	if ch == null or pat == null:
		return _list()
	return pat.notes_for_channel(ch.id)


func _on_target_changed() -> void:
	selection = _list()
	var ch := channel()
	if ch and ch.id != _last_channel_id:
		_last_channel_id = ch.id
		center_on_notes()
	_on_content_changed()


func _on_content_changed() -> void:
	# Undo などで消えたノートを選択から外す
	var pat := pattern()
	if pat:
		selection = selection.filter(func(n: NoteData) -> bool: return pat.notes.has(n))
	_clamp_scroll()
	view_changed.emit()
	queue_redraw()


# ------------------------------------------------------------
# 座標
# ------------------------------------------------------------

func grid_rect() -> Rect2:
	return Rect2(KEY_W, RULER_H, maxf(0.0, size.x - KEY_W), maxf(0.0, size.y - RULER_H - VEL_H))


func tick_to_x(p_tick: float) -> float:
	return KEY_W + p_tick * zoom_x - scroll_x


func x_to_tick(p_x: float) -> float:
	return (p_x - KEY_W + scroll_x) / zoom_x


func key_to_y(p_key: int) -> float:
	return RULER_H + (127 - p_key) * row_h - scroll_y


func y_to_key(p_y: float) -> int:
	return clampi(127 - floori((p_y - RULER_H + scroll_y) / row_h), 0, 127)


func note_rect(p_note: NoteData) -> Rect2:
	return Rect2(tick_to_x(p_note.tick), key_to_y(p_note.key), maxf(3.0, p_note.length * zoom_x), row_h)


## 横方向に描ける範囲。パターンが短くても 16 小節分はスクロールできるようにする
func content_width() -> float:
	var end := maxi(pattern_length() + ProjectMgr.project.ticks_per_bar(), ProjectMgr.project.ticks_per_bar() * 16)
	for n in notes():
		end = maxi(end, n.end_tick() + ProjectMgr.project.ticks_per_bar())
	return end * zoom_x


func content_height() -> float:
	return 128 * row_h


func pattern_length() -> int:
	var pat := pattern()
	return pat.length_ticks(ProjectMgr.project) if pat else ProjectMgr.project.ticks_per_bar()


func snap(p_tick: float) -> int:
	if snap_ticks <= 1:
		return roundi(p_tick)
	return floori(p_tick / snap_ticks) * snap_ticks


func snap_round(p_tick: float) -> int:
	if snap_ticks <= 1:
		return roundi(p_tick)
	return roundi(p_tick / snap_ticks) * snap_ticks


func set_scroll(p_x: float, p_y: float) -> void:
	scroll_x = p_x
	scroll_y = p_y
	_clamp_scroll()
	view_changed.emit()
	queue_redraw()


func _clamp_scroll() -> void:
	var g := grid_rect()
	scroll_x = clampf(scroll_x, 0.0, maxf(0.0, content_width() - g.size.x))
	scroll_y = clampf(scroll_y, 0.0, maxf(0.0, content_height() - g.size.y))


## ノートがあればその中心、無ければ原音の鍵盤のあたりが見えるようにする
func center_on_notes() -> void:
	var ns := notes()
	var center_key := 72
	if not ns.is_empty():
		var sum := 0
		for n in ns:
			sum += n.key
		center_key = roundi(float(sum) / ns.size())
	elif channel():
		center_key = channel().root_key
	scroll_y = (127 - center_key) * row_h - grid_rect().size.y * 0.5
	_clamp_scroll()
	view_changed.emit()
	queue_redraw()


func note_at(p_pos: Vector2) -> NoteData:
	var ns := notes()
	for i in range(ns.size() - 1, -1, -1): # 後から置いたものを優先
		if note_rect(ns[i]).has_point(p_pos):
			return ns[i]
	return null


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _process(_delta: float) -> void:
	if _hold_pending:
		if _drag != Drag.MOVE:
			_hold_pending = false
		elif Time.get_ticks_msec() - _hold_start_msec >= LONG_PRESS_MS:
			start_hold_select()
		queue_redraw() # 長押しの進み具合の輪
	if AudioEngine.is_playing() and is_visible_in_tree():
		queue_redraw()


## 長押しで範囲選択に切り替える: 押した瞬間に置いたノートを取り消し、そこから範囲選択を始める
func start_hold_select() -> void:
	_hold_pending = false
	if not _creating.is_empty():
		ProjectMgr.apply_notes_live(pattern(), _list(), _creating.duplicate())
	_creating.clear()
	_drag_notes.clear()
	_drag_old.clear()
	_preview_key = -1
	_drag = Drag.SELECT_BOX
	_box_end = _press_pos
	_box_base = _list()
	selection = _list()
	mouse_default_cursor_shape = Control.CURSOR_CROSS
	queue_redraw()


## 今鳴らしている鍵盤か（鍵盤のクリック・ノートの試聴・MIDI / PC キーボード）。鍵盤と横一列を光らせる
func is_key_lit(p_key: int) -> bool:
	return p_key == _preview_key or _live_keys.has(p_key)


func _draw() -> void:
	var g := grid_rect()
	var p := ProjectMgr.project
	var ch := channel()
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_DARK)

	# 行（黒鍵の行は暗く）
	var top_key := y_to_key(g.position.y)
	var bottom_key := y_to_key(g.end.y)
	for k in range(bottom_key, top_key + 1):
		var y := key_to_y(k)
		var c := Color(0.17, 0.18, 0.21) if NoteUtil.is_black(k) else Color(0.21, 0.22, 0.26)
		draw_rect(Rect2(g.position.x, y, g.size.x, row_h), c)
		if is_key_lit(k):
			draw_rect(Rect2(g.position.x, y, g.size.x, row_h), Color(AppTheme.ACCENT, 0.3)) # 弾いている鍵盤の行
		if posmod(k, 12) == 0:
			draw_line(Vector2(g.position.x, y + row_h), Vector2(g.end.x, y + row_h), Color(0, 0, 0, 0.5))

	# パターンの範囲外を暗く
	var end_x := tick_to_x(pattern_length())
	if end_x < g.end.x:
		draw_rect(Rect2(maxf(end_x, g.position.x), g.position.y, g.end.x - maxf(end_x, g.position.x), g.size.y), Color(0, 0, 0, 0.35))

	# ループ範囲
	var loop := _shown_loop()
	if loop.y > loop.x:
		var lx := maxf(tick_to_x(loop.x), g.position.x)
		var rx := minf(tick_to_x(loop.y), g.end.x)
		if rx > lx:
			draw_rect(Rect2(lx, g.position.y, rx - lx, g.size.y), Color(AppTheme.ACCENT, 0.08))

	# 縦線（ステップ・拍・小節）
	var step := p.ticks_per_step()
	var first := maxi(0, floori(x_to_tick(g.position.x) / step) * step)
	var t := first
	while tick_to_x(t) <= g.end.x:
		var x := tick_to_x(t)
		var col := Color(1, 1, 1, 0.04)
		if t % p.ticks_per_bar() == 0:
			col = Color(1, 1, 1, 0.22)
		elif t % p.ticks_per_beat() == 0:
			col = Color(1, 1, 1, 0.1)
		draw_line(Vector2(x, g.position.y), Vector2(x, g.end.y), col)
		t += step

	# 他のチャンネルのノート（ゴースト）
	var pat := pattern()
	if pat and ch:
		for n in pat.notes:
			if n.channel_id != ch.id:
				var r := note_rect(n)
				if r.intersects(g):
					draw_rect(r.grow(-1), Color(1, 1, 1, 0.07))

	# ノート
	var base := ch.color if ch else AppTheme.ACCENT
	var limit := pattern_length()
	for n in notes():
		var r := note_rect(n)
		if not r.intersects(g):
			continue
		var sel := selection.has(n)
		var col := base.darkened(0.45).lerp(base, 0.35 + 0.65 * n.velocity)
		if n.tick >= limit:
			col.a = 0.35
		draw_rect(r.grow(-0.5), col)
		if n.reverse:
			# 逆再生: 紫の斜線と、右から左への矢印
			var rc := Color(0.55, 0.3, 0.95, 0.55)
			var xx := r.position.x - r.size.y
			while xx < r.end.x:
				var a := Vector2(maxf(xx, r.position.x), r.end.y - maxf(0.0, r.position.x - xx))
				var b := Vector2(minf(xx + r.size.y, r.end.x), r.position.y + maxf(0.0, xx + r.size.y - r.end.x))
				draw_line(a, b, rc, 1.0)
				xx += 6.0
		draw_rect(r.grow(-0.5), Color.WHITE if sel else (Color(0.75, 0.55, 1.0) if n.reverse else col.darkened(0.5)), false, 1.5 if sel or n.reverse else 1.0)
		if r.size.x > 26 and row_h >= 11:
			draw_string(_font, Vector2(r.position.x + 3, r.position.y + row_h - 3), ("↺ " if n.reverse else "") + _note_label(n.key),
				HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 4, 10, Color(0, 0, 0, 0.75))
		elif n.reverse and r.size.x > 10:
			draw_string(_font, Vector2(r.position.x + 1, r.position.y + row_h - 3), "↺", HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 2, 10, Color(0, 0, 0, 0.8))

	# 長押しの進み具合（輪が一周すると範囲選択になる）
	if _hold_pending:
		var hold_t := clampf(float(Time.get_ticks_msec() - _hold_start_msec) / LONG_PRESS_MS, 0.0, 1.0)
		if hold_t > 0.15:
			draw_arc(_press_pos, 11.0, -PI / 2, -PI / 2 + TAU * hold_t, 32, Color(AppTheme.ACCENT, 0.9), 2.5, true)

	# 範囲選択の枠
	if _drag == Drag.SELECT_BOX:
		var box := Rect2(_press_pos, _box_end - _press_pos).abs()
		draw_rect(box, Color(AppTheme.ACCENT, 0.15))
		draw_rect(box, AppTheme.ACCENT, false, 1.0)

	_draw_chord_cursor(g)
	_draw_playhead(g)
	_draw_ruler(g)
	_draw_keyboard(g)
	_draw_velocity_lane(g)


func _draw_chord_cursor(p_g: Rect2) -> void:
	if _drag != Drag.CHORD or _chord_tick < 0.0:
		return
	var x := tick_to_x(_chord_tick)
	draw_line(Vector2(x, p_g.position.y), Vector2(x, p_g.end.y), Color(AppTheme.ACCENT, 0.8), 1.5)
	for n in _chord_notes:
		draw_rect(note_rect(n).grow(1.0), AppTheme.ACCENT, false, 2.0)


func _draw_playhead(p_g: Rect2) -> void:
	if not AudioEngine.is_playing() or AudioEngine.play_mode != AudioEngine.PlayMode.PATTERN:
		return
	var x := tick_to_x(AudioEngine.get_display_tick())
	if x >= p_g.position.x and x <= p_g.end.x:
		draw_line(Vector2(x, RULER_H), Vector2(x, size.y), Color(1, 1, 1, 0.7), 1.5)


## 表示するループ範囲（ドラッグ中はこれから決まる範囲）。無ければ空
func _shown_loop() -> Vector2i:
	if _drag == Drag.LOOP:
		var r := _loop_drag_range()
		if r.y > r.x:
			return r
	return pattern().play_range(ProjectMgr.project) if has_loop() else Vector2i.ZERO


func _draw_ruler(p_g: Rect2) -> void:
	var p := ProjectMgr.project
	draw_rect(Rect2(0, 0, size.x, RULER_H), AppTheme.PANEL_HEADER)
	var loop := _shown_loop()
	if loop.y > loop.x:
		var lx := maxf(tick_to_x(loop.x), p_g.position.x)
		var rx := minf(tick_to_x(loop.y), size.x)
		if rx > lx:
			draw_rect(Rect2(lx, 0, rx - lx, RULER_H), Color(AppTheme.ACCENT, 0.25))
			draw_rect(Rect2(lx, 0, rx - lx, 5), AppTheme.ACCENT)
	var bar := p.ticks_per_bar()
	var b := maxi(0, floori(x_to_tick(p_g.position.x) / bar))
	while tick_to_x(b * bar) <= size.x:
		var x := tick_to_x(b * bar)
		if x >= p_g.position.x - 1:
			draw_line(Vector2(x, 8), Vector2(x, RULER_H), AppTheme.TEXT_DIM)
			draw_string(_font, Vector2(x + 4, 15), str(b + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, AppTheme.TEXT)
		b += 1
	var end_x := tick_to_x(pattern_length())
	if end_x >= p_g.position.x and end_x <= size.x:
		draw_rect(Rect2(end_x - 2, 0, 4, RULER_H), AppTheme.ACCENT)


## ノートに出す名前（GM のドラムセットなら楽器の名前）
func _note_label(p_key: int) -> String:
	if channel() and channel().is_gm_drums():
		var d := GmCatalog.drum_note_name(p_key)
		if d != "":
			return d
	return NoteUtil.key_name(p_key)


func _draw_keyboard(p_g: Rect2) -> void:
	draw_rect(Rect2(0, RULER_H, KEY_W, p_g.size.y), AppTheme.PANEL_DARK)
	var top_key := y_to_key(p_g.position.y)
	var bottom_key := y_to_key(p_g.end.y)
	var root := channel().root_key if channel() and not channel().is_soundfont() else -1
	var gm_drums := channel() != null and channel().is_gm_drums()
	for k in range(bottom_key, top_key + 1):
		var y := key_to_y(k)
		var black := NoteUtil.is_black(k)
		var white_col := Color(0.86, 0.87, 0.9)
		var col := Color(0.12, 0.12, 0.14) if black else white_col
		if is_key_lit(k):
			col = AppTheme.ACCENT
		if black:
			# 黒鍵の行は、右側に白鍵の続きを見せて鍵盤らしくする
			draw_rect(Rect2(0, y, KEY_W, row_h), white_col)
			draw_rect(Rect2(0, y + 1, KEY_W * 0.62, row_h - 2), col)
		else:
			draw_rect(Rect2(0, y, KEY_W, row_h), col)
			# 白鍵どうしの境目（E-F、B-C の間と、黒鍵をはさまない所）
			if not NoteUtil.is_black(k + 1):
				draw_line(Vector2(0, y), Vector2(KEY_W, y), Color(0.55, 0.56, 0.6))
		var slice_i := k - ChannelData.SLICE_KEY
		var chopped := channel() != null and channel().is_chopped() and slice_i >= 0 and slice_i < channel().slices.size()
		var drum := GmCatalog.drum_note_name(k) if gm_drums else ""
		if drum != "" and row_h >= 9:
			# GM のドラムセット: 鍵盤に楽器の名前を出す
			draw_string(_font, Vector2(2, y + row_h - 2), drum, HORIZONTAL_ALIGNMENT_LEFT, KEY_W - 4, 9,
				Color(0.15, 0.15, 0.2) if not black else AppTheme.TEXT)
		elif chopped:
			draw_string(_font, Vector2(KEY_W - 46, y + row_h - 3), "断片%d" % (slice_i + 1), HORIZONTAL_ALIGNMENT_LEFT, 44, 10,
				Color(0.15, 0.15, 0.2) if not black else AppTheme.TEXT)
		elif posmod(k, 12) == 0 or k == root:
			var label := NoteUtil.key_name(k) + (" ●" if k == root else "")
			draw_string(_font, Vector2(KEY_W - 46, y + row_h - 3), label, HORIZONTAL_ALIGNMENT_LEFT, 44, 10,
				Color(0.15, 0.15, 0.2) if not black else AppTheme.TEXT)
	draw_rect(Rect2(0, 0, KEY_W, RULER_H), AppTheme.PANEL_HEADER)


func _draw_velocity_lane(p_g: Rect2) -> void:
	var top := size.y - VEL_H
	draw_rect(Rect2(0, top, size.x, VEL_H), AppTheme.PANEL)
	draw_line(Vector2(0, top), Vector2(size.x, top), AppTheme.BORDER, 2.0)
	draw_string(_font, Vector2(6, top + 16), "ベロシティ", HORIZONTAL_ALIGNMENT_LEFT, KEY_W - 8, 10, AppTheme.TEXT_DIM)
	var base := channel().color if channel() else AppTheme.ACCENT
	var h := VEL_H - 10.0
	for n in notes():
		var x := tick_to_x(n.tick)
		if x < KEY_W - 2 or x > size.x:
			continue
		var bh := h * n.velocity
		var col := Color.WHITE if selection.has(n) else base
		draw_line(Vector2(x + 1, size.y - 2), Vector2(x + 1, size.y - 2 - bh), col, 3.0)
		draw_circle(Vector2(x + 1, size.y - 2 - bh), 3.0, col)


# ------------------------------------------------------------
# 入力
# ------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb:
		_on_mouse_button(mb)
		return
	var mm := event as InputEventMouseMotion
	if mm:
		_on_mouse_motion(mm)
		return
	var key := event as InputEventKey
	if key and key.pressed:
		_on_key(key)


func _on_mouse_button(mb: InputEventMouseButton) -> void:
	if mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		_on_wheel(mb)
		accept_event()
		return
	if mb.pressed:
		grab_focus()
		_press_pos = mb.position
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			_drag = Drag.PAN
		elif mb.position.x < KEY_W and mb.position.y > RULER_H and mb.position.y < size.y - VEL_H:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_drag = Drag.KEYS
				_preview(y_to_key(mb.position.y))
		elif mb.position.x >= KEY_W and mb.position.y <= RULER_H:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_drag = Drag.LOOP
				_box_end = mb.position
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				clear_loop()
		elif mb.position.y >= size.y - VEL_H:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_begin_velocity()
				_paint_velocity(mb.position)
		elif mb.position.y > RULER_H:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.alt_pressed:
					_drag = Drag.CHORD
					_audition_chord(x_to_tick(mb.position.x))
				else:
					_on_grid_left_press(mb)
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				_drag = Drag.ERASE
				_erased.clear()
				_erase_at(mb.position)
		accept_event()
	else:
		_end_drag()
		accept_event()


func _on_wheel(mb: InputEventMouseButton) -> void:
	var dir := -1.0 if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT] else 1.0
	if mb.alt_pressed:
		var n := note_at(mb.position)
		if n:
			ProjectMgr.set_note_velocity(n, n.velocity - dir * 0.05)
			last_velocity = n.velocity
	elif mb.is_command_or_control_pressed():
		var tick_at_mouse := x_to_tick(mb.position.x)
		zoom_x = clampf(zoom_x * (0.85 if dir > 0 else 1.0 / 0.85), MIN_ZOOM, MAX_ZOOM)
		scroll_x = tick_at_mouse * zoom_x - (mb.position.x - KEY_W)
		set_scroll(scroll_x, scroll_y)
	elif mb.shift_pressed or mb.button_index in [MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		set_scroll(scroll_x + dir * 60.0, scroll_y)
	else:
		set_scroll(scroll_x, scroll_y + dir * row_h * 3)


func _on_grid_left_press(mb: InputEventMouseButton) -> void:
	var hit := note_at(mb.position)
	if hit:
		last_length = hit.length # 次に置くノートは、最後にさわったノートと同じ長さにする
	if mb.is_command_or_control_pressed():
		if hit:
			if selection.has(hit):
				selection.erase(hit)
			else:
				selection.append(hit)
			selection_changed.emit()
			queue_redraw()
		else:
			_drag = Drag.SELECT_BOX
			_box_end = mb.position
			_box_base = selection.duplicate() if mb.shift_pressed else _list()
		return

	if tool == Tool.SELECT and hit == null:
		_drag = Drag.SELECT_BOX
		_box_end = mb.position
		_box_base = selection.duplicate() if mb.shift_pressed else _list()
		selection = _box_base.duplicate()
		queue_redraw()
		return

	_creating.clear()
	if hit == null:
		hit = _create_note_at(mb.position)
		if hit == null:
			return
		_creating.append(hit)
		selection = _list(hit)
	elif not selection.has(hit):
		selection = _list(hit)

	if mb.shift_pressed and _creating.is_empty():
		# Shift+ドラッグ: 選択中のノートを複製して、複製したほうを動かす
		var copies: Array[NoteData] = []
		for n in selection:
			copies.append(n.copy())
		ProjectMgr.apply_notes_live(pattern(), copies, _list())
		hit = copies[selection.find(hit)]
		selection = copies
		_creating = copies.duplicate()

	_anchor = hit
	var r := note_rect(hit)
	_drag = Drag.RESIZE if mb.position.x >= r.end.x - RESIZE_GRIP and _creating.is_empty() else Drag.MOVE
	_drag_notes = selection.duplicate()
	_drag_old = _drag_notes.map(ProjectMgr.note_state)
	_preview(hit.key)
	# 空きに置いたときだけ、長押しで範囲選択に切り替えられるようにする
	_hold_pending = tool == Tool.DRAW and _creating.size() == 1 and not mb.shift_pressed
	_hold_start_msec = Time.get_ticks_msec()
	queue_redraw()


func _create_note_at(p_pos: Vector2) -> NoteData:
	var ch := channel()
	var pat := pattern()
	if ch == null or pat == null:
		return null
	var tick := maxi(0, snap(x_to_tick(p_pos.x)))
	var n := NoteData.create(ch.id, tick, last_length, y_to_key(p_pos.y), last_velocity)
	var none: Array[NoteData] = []
	var add: Array[NoteData] = [n]
	ProjectMgr.apply_notes_live(pat, add, none)
	return n


func _on_mouse_motion(mm: InputEventMouseMotion) -> void:
	match _drag:
		Drag.NONE:
			var hit := note_at(mm.position) if mm.position.x >= KEY_W and mm.position.y > RULER_H and mm.position.y < size.y - VEL_H else null
			if hit and mm.position.x >= note_rect(hit).end.x - RESIZE_GRIP:
				mouse_default_cursor_shape = Control.CURSOR_HSIZE
			elif hit:
				mouse_default_cursor_shape = Control.CURSOR_MOVE if tool == Tool.SELECT else Control.CURSOR_ARROW
			else:
				mouse_default_cursor_shape = Control.CURSOR_CROSS if tool == Tool.SELECT else Control.CURSOR_ARROW
		Drag.MOVE:
			if _hold_pending and mm.position.distance_to(_press_pos) > LONG_PRESS_SLOP:
				_hold_pending = false # 動かしたので普通のドラッグ（置いたノートを動かす）
			_drag_move(mm.position)
		Drag.RESIZE:
			_drag_resize(mm.position)
		Drag.SELECT_BOX:
			_box_end = mm.position
			_update_box_selection()
			queue_redraw()
		Drag.ERASE:
			_erase_at(mm.position)
		Drag.LOOP:
			_box_end = mm.position
			queue_redraw()
		Drag.VELOCITY:
			_paint_velocity(mm.position)
		Drag.CHORD:
			_audition_chord(x_to_tick(mm.position.x))
		Drag.KEYS:
			var k := y_to_key(mm.position.y)
			if k != _preview_key:
				_preview(k)
		Drag.PAN:
			set_scroll(scroll_x - mm.relative.x, scroll_y - mm.relative.y)


func _drag_move(p_pos: Vector2) -> void:
	var a_old: Dictionary = _drag_old[_drag_notes.find(_anchor)]
	var raw := x_to_tick(p_pos.x) - x_to_tick(_press_pos.x)
	var dt: int = snap_round(a_old.tick + raw) - a_old.tick if snap_ticks > 1 else roundi(raw)
	var dk := y_to_key(p_pos.y) - y_to_key(_press_pos.y)
	# 全部のノートが範囲内に収まるよう、ずらし量を制限する
	for st in _drag_old:
		dt = maxi(dt, -st.tick)
		dk = clampi(dk, -st.key, 127 - st.key)
	var key_before := _anchor.key
	for i in _drag_notes.size():
		_drag_notes[i].tick = _drag_old[i].tick + dt
		_drag_notes[i].key = _drag_old[i].key + dk
	if _anchor.key != key_before:
		_preview(_anchor.key)
	ProjectMgr.notify_notes_changed()


func _drag_resize(p_pos: Vector2) -> void:
	var a_old: Dictionary = _drag_old[_drag_notes.find(_anchor)]
	var raw := x_to_tick(p_pos.x) - x_to_tick(_press_pos.x)
	var min_len := maxi(1, snap_ticks)
	var new_end: int = snap_round(a_old.tick + a_old.length + raw) if snap_ticks > 1 else roundi(a_old.tick + a_old.length + raw)
	var dl: int = maxi(min_len, new_end - a_old.tick) - a_old.length
	for i in _drag_notes.size():
		_drag_notes[i].length = maxi(min_len, _drag_old[i].length + dl)
	last_length = _anchor.length
	ProjectMgr.notify_notes_changed()


func _update_box_selection() -> void:
	var box := Rect2(_press_pos, _box_end - _press_pos).abs()
	var sel: Array[NoteData] = _box_base.duplicate()
	for n in notes():
		if box.intersects(note_rect(n)) and not sel.has(n):
			sel.append(n)
	selection = sel


func _erase_at(p_pos: Vector2) -> void:
	var hit := note_at(p_pos)
	if hit == null:
		return
	var none: Array[NoteData] = []
	var rm: Array[NoteData] = [hit]
	ProjectMgr.apply_notes_live(pattern(), none, rm)
	_erased.append(hit)
	selection.erase(hit)
	selection_changed.emit()


func _begin_velocity() -> void:
	_drag = Drag.VELOCITY
	_drag_notes.clear()
	_drag_old.clear()


## マウスの x 位置にある（選択中があれば選択中のうちの）ノートのベロシティを、y 位置の値にする
func _paint_velocity(p_pos: Vector2) -> void:
	var v := clampf((size.y - 2 - p_pos.y) / (VEL_H - 10.0), 0.0, 1.0)
	var targets := selection if not selection.is_empty() else notes()
	var changed := false
	for n in targets:
		if absf(tick_to_x(n.tick) - p_pos.x) <= 5.0:
			if not _drag_notes.has(n):
				_drag_notes.append(n)
				_drag_old.append(ProjectMgr.note_state(n))
			n.velocity = v
			changed = true
	if changed:
		last_velocity = v
		ProjectMgr.notify_notes_changed()


## ルーラーをドラッグしている範囲（さわったマスを全部含める）。ほとんど動いていなければ空
func _loop_drag_range() -> Vector2i:
	if absf(_box_end.x - _press_pos.x) <= LONG_PRESS_SLOP:
		return Vector2i.ZERO
	var unit := maxi(1, snap_ticks)
	var a := floori(x_to_tick(minf(_press_pos.x, _box_end.x)) / unit) * unit
	var b := ceili(x_to_tick(maxf(_press_pos.x, _box_end.x)) / unit) * unit
	return Vector2i(clampi(a, 0, pattern_length()), clampi(b, 0, pattern_length()))


## 選択中のノートがある区間を、PAT のループ範囲にする。音の切れ目に左右されないよう拍の単位に広げる
func loop_selection() -> void:
	if selection.is_empty() or pattern() == null:
		return
	var a := selection[0].tick
	var b := 0
	for n in selection:
		a = mini(a, n.tick)
		b = maxi(b, n.end_tick())
	var beat := ProjectMgr.project.ticks_per_beat()
	ProjectMgr.set_pattern_loop(pattern(), floori(float(a) / beat) * beat, ceili(float(b) / beat) * beat)


func clear_loop() -> void:
	if pattern():
		ProjectMgr.set_pattern_loop(pattern(), 0, 0)


func has_loop() -> bool:
	return pattern() != null and pattern().has_loop(ProjectMgr.project)


func _get_tooltip(p_pos: Vector2) -> String:
	if p_pos.x >= KEY_W and p_pos.y <= RULER_H and _drag == Drag.NONE:
		return "ドラッグ: PAT で繰り返す区間を決める / 右クリック: 解除"
	return ""


func _end_drag() -> void:
	_hold_pending = false
	var pat := pattern()
	match _drag:
		Drag.LOOP:
			var r := _loop_drag_range()
			if pat and r.y > r.x:
				ProjectMgr.set_pattern_loop(pat, r.x, r.y)
		Drag.MOVE, Drag.RESIZE:
			if not _creating.is_empty():
				# 置いた・複製したノートは「追加」として 1 回の Undo にする（最終位置で）
				ProjectMgr.edit_notes("ノートの追加" if _creating.size() == 1 else "ノートの複製", pat, _creating.duplicate(), _list(), true)
				last_length = _anchor.length
			else:
				var new_states := _drag_notes.map(ProjectMgr.note_state)
				ProjectMgr.commit_note_states("ノートの移動" if _drag == Drag.MOVE else "ノートの長さ", _drag_notes.duplicate(), _drag_old.duplicate(), new_states)
		Drag.VELOCITY:
			ProjectMgr.commit_note_states("ベロシティの編集", _drag_notes.duplicate(), _drag_old.duplicate(), _drag_notes.map(ProjectMgr.note_state))
		Drag.ERASE:
			if not _erased.is_empty():
				ProjectMgr.edit_notes("ノートの削除", pat, _list(), _erased.duplicate(), true)
	_drag = Drag.NONE
	_creating.clear()
	_erased.clear()
	_drag_notes.clear()
	_drag_old.clear()
	_preview_key = -1
	_chord_tick = -1.0
	_chord_notes.clear()
	queue_redraw()


func _on_key(key: InputEventKey) -> void:
	match key.keycode:
		KEY_DELETE, KEY_BACKSPACE:
			if not selection.is_empty():
				delete_selection()
				accept_event()
		KEY_X, KEY_C, KEY_V, KEY_D:
			if key.is_command_or_control_pressed():
				match key.keycode:
					KEY_X: cut_selection()
					KEY_C: copy_selection()
					KEY_V: paste(_mouse_tick())
					KEY_D: duplicate_selection()
				accept_event()
		KEY_LEFT, KEY_RIGHT:
			if not selection.is_empty():
				var unit := ProjectMgr.project.ticks_per_bar() if key.shift_pressed else maxi(1, snap_ticks)
				move_selection(unit * (1 if key.keycode == KEY_RIGHT else -1))
				accept_event()
		KEY_R:
			if not key.is_command_or_control_pressed() and not LiveInput.pc_keyboard and not selection.is_empty():
				toggle_reverse_selection()
				accept_event()
		KEY_B, KEY_P:
			if not key.is_command_or_control_pressed() and not key.shift_pressed and not LiveInput.pc_keyboard:
				set_tool(Tool.DRAW if key.keycode == KEY_P else Tool.SELECT)
				accept_event()
		KEY_A:
			if key.is_command_or_control_pressed():
				select_all()
				queue_redraw()
				accept_event()
		KEY_ESCAPE:
			selection = _list()
			queue_redraw()
			accept_event()
		KEY_UP, KEY_DOWN:
			if not selection.is_empty():
				transpose_selection((12 if key.shift_pressed else 1) * (1 if key.keycode == KEY_UP else -1))
				accept_event()


## p_tick の位置で鳴っているノート（開始 <= tick < 終了）
func notes_at_tick(p_tick: float) -> Array[NoteData]:
	var out: Array[NoteData] = []
	for n in notes():
		if n.tick <= p_tick and p_tick < n.end_tick():
			out.append(n)
	return out


## その位置の和音を鳴らす。ドラッグ中は、鳴っているノートの組み合わせが変わったときだけ鳴らし直す
func _audition_chord(p_tick: float) -> void:
	_chord_tick = maxf(0.0, p_tick)
	var found := notes_at_tick(_chord_tick)
	var same := found.size() == _chord_notes.size() and found.all(func(n: NoteData) -> bool: return _chord_notes.has(n))
	if not same:
		_chord_notes = found
		var ch := channel()
		if ch:
			for n in found:
				# クリックした位置からノートの終わりまで鳴らす
				AudioEngine.preview_channel(ch, n.key, maxi(1, n.end_tick() - int(_chord_tick)), n.velocity)
	queue_redraw()


func transpose_selection(p_semitones: int) -> void:
	for n in selection:
		p_semitones = clampi(p_semitones, -n.key, 127 - n.key)
	if p_semitones == 0:
		return
	var old := selection.map(ProjectMgr.note_state)
	for n in selection:
		n.key += p_semitones
	ProjectMgr.commit_note_states("移調", selection.duplicate(), old, selection.map(ProjectMgr.note_state))
	ProjectMgr.notify_notes_changed()
	_preview(selection[0].key)


# ------------------------------------------------------------
# ツール・選択・クリップボード
# ------------------------------------------------------------

func set_tool(p_tool: Tool) -> void:
	if tool == p_tool:
		return
	tool = p_tool
	tool_changed.emit(p_tool)


## 選択中のノートの逆再生を切り替える（1 つでも順再生があれば全部を逆再生に、全部逆再生なら全部を順再生に）
func toggle_reverse_selection() -> void:
	if selection.is_empty():
		return
	var to := not selection.all(func(n: NoteData) -> bool: return n.reverse)
	ProjectMgr.set_notes_reverse(selection.duplicate(), to)
	var ch := channel()
	if ch:
		var n: NoteData = selection[0]
		AudioEngine.preview_channel(ch, n.key, n.length, n.velocity, n.reverse)
	queue_redraw()


func select_all() -> void:
	selection = notes()
	queue_redraw()


func delete_selection() -> void:
	if selection.is_empty():
		return
	ProjectMgr.edit_notes("ノートの削除（%d）" % selection.size(), pattern(), _list(), selection.duplicate())
	selection = _list()


func copy_selection() -> void:
	if selection.is_empty():
		return
	var first := selection[0].tick
	var last_end := 0
	for n in selection:
		first = mini(first, n.tick)
	var arr := []
	for n in selection:
		arr.append({"tick": n.tick - first, "length": n.length, "key": n.key, "velocity": n.velocity, "reverse": n.reverse})
		last_end = maxi(last_end, n.end_tick())
	arr.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.tick < b.tick)
	clipboard = arr
	_paste_tick = first + _block_length(last_end - first)
	selection_changed.emit()


func cut_selection() -> void:
	if selection.is_empty():
		return
	copy_selection()
	_paste_tick -= _block_length(_clipboard_span()) # 切り取ったら、元の位置に貼れるようにする
	ProjectMgr.edit_notes("ノートの切り取り（%d）" % selection.size(), pattern(), _list(), selection.duplicate())
	selection = _list()


## 選択中のチャンネルの今のパターンに貼る。p_tick < 0 なら前回の続き（コピーした直後なら、元のすぐ後ろ）
func paste(p_tick := -1) -> void:
	var ch := channel()
	var pat := pattern()
	if clipboard.is_empty() or ch == null or pat == null:
		return
	var at := p_tick if p_tick >= 0 else _paste_tick
	var added: Array[NoteData] = []
	for c in clipboard:
		var nd := NoteData.create(ch.id, at + c.tick, c.length, c.key, c.velocity)
		nd.reverse = bool(c.get("reverse", false))
		added.append(nd)
	ProjectMgr.edit_notes("ノートの貼り付け（%d）" % added.size(), pat, added, _list())
	selection = added
	_paste_tick = at + _block_length(_clipboard_span())
	queue_redraw()


## 選択中のノートをすぐ後ろに複製する（コピーと貼り付けを 1 回で。クリップボードは変えない）
func duplicate_selection() -> void:
	if selection.is_empty():
		return
	var first := selection[0].tick
	var last_end := 0
	for n in selection:
		first = mini(first, n.tick)
		last_end = maxi(last_end, n.end_tick())
	var offset := _block_length(last_end - first)
	var added: Array[NoteData] = []
	for n in selection:
		added.append(n.copy(n.tick + offset))
	ProjectMgr.edit_notes("ノートの複製（%d）" % added.size(), pattern(), added, _list())
	selection = added
	queue_redraw()


## 選択中のノートを左右にずらす（0 より前には出さない）
func move_selection(p_ticks: int) -> void:
	for n in selection:
		p_ticks = maxi(p_ticks, -n.tick)
	if p_ticks == 0:
		return
	var old := selection.map(ProjectMgr.note_state)
	for n in selection:
		n.tick += p_ticks
	ProjectMgr.commit_note_states("ノートの移動", selection.duplicate(), old, selection.map(ProjectMgr.note_state))
	ProjectMgr.notify_notes_changed()


func _clipboard_span() -> int:
	var e := 0
	for c in clipboard:
		e = maxi(e, c.tick + c.length)
	return e


## 並べるときの長さ（スナップの単位に切り上げ。スナップなしならそのまま）
func _block_length(p_span: int) -> int:
	var unit := maxi(1, snap_ticks)
	return maxi(unit, ceili(float(p_span) / unit) * unit)


## マウスがノートの欄の上にあれば、その位置（スナップ済み）。無ければ -1
func _mouse_tick() -> int:
	var m := get_local_mouse_position()
	if not grid_rect().has_point(m):
		return -1
	return maxi(0, snap(x_to_tick(m.x)))


## 型付きの NoteData 配列を作る（空、または 1 要素）
func _list(p_note: NoteData = null) -> Array[NoteData]:
	var a: Array[NoteData] = []
	if p_note:
		a.append(p_note)
	return a


func _preview(p_key: int) -> void:
	_preview_key = p_key
	var ch := channel()
	if ch:
		AudioEngine.preview_channel(ch, p_key)
	queue_redraw()
