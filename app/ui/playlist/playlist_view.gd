class_name PlaylistView
extends Control
## プレイリストの描画と操作。パターンのクリップをトラックに並べて曲を組み立てる。
##
## ┌トラック名┬ ルーラー（小節番号・ループ範囲・開始位置）┐
## │テンポ     │ ♩=128        ◆♩=150    ◆♩=96             │（曲の途中のテンポの切り替え）
## │Track 1 ● │ クリップ                                  │
##
## 操作（FL Studio に合わせている）
##   左クリック（空き）   : 選択中のパターン（またはオートメーション）を置く（そのままドラッグで移動）
##   左ドラッグ（クリップ）: 移動（別のトラックへも）。右端をつかむと長さ変更。Shift+ドラッグで複製
##   クリップをクリック   : そのパターンを選択（チャンネルラック・ピアノロールで編集できる）。
##                          オートメーションのクリップならオートメーションの編集を開く
##   右クリック/ドラッグ  : 削除
##   Ctrl+ドラッグ        : 範囲選択（Ctrl+クリックで選択の追加・解除）
##   選択ツール（ツールバーの ⬚、B キー。P で戻る）: 空いた所をドラッグで範囲選択（Shift で追加）。クリップのドラッグはいつもどおり移動
##   ルーラーをクリック   : 再生開始位置（再生中ならそこへ移動）
##   ルーラーをドラッグ   : ループ範囲。右クリックで解除
##   テンポの行           : 空いた所をクリックでテンポの切り替えを置く（BPM を入力）。◆ をクリックで BPM を変える、
##                          ドラッグで移動、右クリックで消す。左端の「♩=」は見えている範囲の先頭のテンポ（曲の頭をクリックで最初のテンポを変える）
##   トラック名の ●       : トラックのミュート
##   ホイール / Shift+ホイール / Ctrl+ホイール / 中ボタンドラッグ : 縦 / 横スクロール / 横ズーム / スクロール
##   Delete / Ctrl+A / Esc : 削除 / 全選択 / 選択解除
##   分割ツール（ツールバーの ✂、C キー）: クリップをクリックした位置で 2 つに分ける（選んだクリップが複数なら、そこにかかるものすべて）

signal view_changed
signal automation_editor_requested ## オートメーションのクリップをクリックした
signal split_tool_changed(on: bool)
signal select_tool_changed(on: bool)
signal selection_changed
signal message(text: String) ## ステータスバーに出す知らせ

enum Drag { NONE, MOVE, RESIZE, SELECT_BOX, ERASE, PAN, RULER, TRACK, TEMPO }
enum TrackMenu { RENAME, INSERT_ABOVE, INSERT_BELOW, MOVE_UP, MOVE_DOWN, DELETE }

const HEADER_W := 120.0
const RULER_H := 24.0
const TEMPO_H := 20.0 ## ルーラーの下のテンポの行
const TOP_H := RULER_H + TEMPO_H ## トラックの行が始まる位置
const TEMPO_GRAB := 7.0 ## テンポの切り替えの ◆ をつかめる幅（左右）
const TRACK_H := 46.0
const CLIP_HEADER_H := 14.0
const RESIZE_GRIP := 6.0
const MIN_ZOOM := 0.03
const MAX_ZOOM := 2.0

var zoom_x := 0.25 # 1 tick あたりの px（4/4・PPQ 96 で 1 小節 = 96px）
var scroll_x := 0.0
var scroll_y := 0.0
var snap_ticks := 384
var follow_playhead := true

var selection: Array[ClipData] = []:
	set(v):
		selection = v
		selection_changed.emit()
var split_tool := false: ## 分割ツール（クリップをクリックすると、その位置で分ける）
	set(v):
		if split_tool != v:
			split_tool = v
			if v:
				select_tool = false
			split_tool_changed.emit(v)
			queue_redraw()
var select_tool := false: ## 選択ツール（空いた所のドラッグで範囲選択。クリップは置かない）
	set(v):
		if select_tool != v:
			select_tool = v
			if v:
				split_tool = false
			select_tool_changed.emit(v)
			queue_redraw()

var _drag := Drag.NONE
var _press_pos := Vector2.ZERO
var _anchor: ClipData
var _drag_clips: Array[ClipData] = []
var _drag_old: Array = []
var _creating: Array[ClipData] = []
var _erased: Array[ClipData] = []
var _box_end := Vector2.ZERO
var _box_base: Array[ClipData] = []
var _font: Font
var _hover_pos := Vector2(-1, -1)
var _drag_track := -1 ## Drag.TRACK で動かしているトラック
var _track_menu: PopupMenu
var _menu_track := -1
var _text_dialog: TextInputDialog
var _tempo_tick := -1 ## Drag.TEMPO で動かしている切り替えの元の位置
var _tempo_old: Array = [] ## Drag.TEMPO を始める前の一覧


func _ready() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = get_theme_default_font()
	tooltip_text = " " # 空だと _get_tooltip() が呼ばれない（トラック名の欄だけ説明を出す）
	_track_menu = PopupMenu.new()
	_track_menu.add_item("名前の変更...", TrackMenu.RENAME)
	_track_menu.add_separator()
	_track_menu.add_item("上にトラックを挿入", TrackMenu.INSERT_ABOVE)
	_track_menu.add_item("下にトラックを挿入", TrackMenu.INSERT_BELOW)
	_track_menu.add_item("上へ移動", TrackMenu.MOVE_UP)
	_track_menu.add_item("下へ移動", TrackMenu.MOVE_DOWN)
	_track_menu.add_separator()
	_track_menu.add_item("トラックを削除", TrackMenu.DELETE)
	_track_menu.id_pressed.connect(_on_track_menu)
	add_child(_track_menu)
	_text_dialog = TextInputDialog.new()
	add_child(_text_dialog)
	ProjectMgr.project_changed.connect(func(_k: StringName) -> void: _on_content_changed())
	ProjectMgr.project_replaced.connect(func() -> void:
		selection = _list()
		set_scroll(0, 0))
	ProjectMgr.current_pattern_changed.connect(queue_redraw)
	ProjectMgr.selected_automation_changed.connect(queue_redraw)
	AudioEngine.song_start_changed.connect(func(_t: int) -> void: queue_redraw())
	AudioEngine.play_mode_changed.connect(func(_m: int) -> void: queue_redraw())
	resized.connect(func() -> void:
		_clamp_scroll()
		view_changed.emit())


func _on_content_changed() -> void:
	var clips := ProjectMgr.project.clips
	selection = selection.filter(func(c: ClipData) -> bool: return clips.has(c))
	_clamp_scroll()
	view_changed.emit()
	queue_redraw()


# ------------------------------------------------------------
# 座標
# ------------------------------------------------------------

func grid_rect() -> Rect2:
	return Rect2(HEADER_W, TOP_H, maxf(0.0, size.x - HEADER_W), maxf(0.0, size.y - TOP_H))


func tick_to_x(p_tick: float) -> float:
	return HEADER_W + p_tick * zoom_x - scroll_x


func x_to_tick(p_x: float) -> float:
	return (p_x - HEADER_W + scroll_x) / zoom_x


func track_to_y(p_track: int) -> float:
	return TOP_H + p_track * TRACK_H - scroll_y


func y_to_track(p_y: float) -> int:
	return maxi(0, floori((p_y - TOP_H + scroll_y) / TRACK_H))


func clip_rect(p_clip: ClipData) -> Rect2:
	return Rect2(tick_to_x(p_clip.start_tick), track_to_y(p_clip.track) + 1,
		maxf(4.0, p_clip.effective_length(ProjectMgr.project) * zoom_x), TRACK_H - 2)


func visible_track_count() -> int:
	# 最後のトラックの下に「＋ トラックを追加」の行を 1 つ出す（スクロールした分も含めて画面を埋める）
	return maxi(ProjectMgr.project.track_count + 1, ceili((grid_rect().size.y + scroll_y) / TRACK_H))


## 「＋ トラックを追加」の行（最後のトラックのすぐ下）
func add_track_row() -> int:
	return ProjectMgr.project.track_count


func content_width() -> float:
	var p := ProjectMgr.project
	return maxi(p.song_length_ticks() + p.ticks_per_bar() * 8, p.ticks_per_bar() * 64) * zoom_x


func content_height() -> float:
	return (ProjectMgr.project.track_count + 1) * TRACK_H


func snap(p_tick: float) -> int:
	return floori(p_tick / snap_ticks) * snap_ticks if snap_ticks > 1 else roundi(p_tick)


func snap_round(p_tick: float) -> int:
	return roundi(p_tick / snap_ticks) * snap_ticks if snap_ticks > 1 else roundi(p_tick)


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


func clip_at(p_pos: Vector2) -> ClipData:
	var clips := ProjectMgr.project.clips
	for i in range(clips.size() - 1, -1, -1):
		if clip_rect(clips[i]).has_point(p_pos):
			return clips[i]
	return null


func _led_rect(p_track: int) -> Rect2:
	return Rect2(HEADER_W - 24, track_to_y(p_track) + TRACK_H * 0.5 - 7, 14, 14)


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _process(_delta: float) -> void:
	if AudioEngine.is_playing() and AudioEngine.play_mode == AudioEngine.PlayMode.SONG and is_visible_in_tree():
		if follow_playhead and _drag == Drag.NONE:
			# 再生位置が画面の右端に近づいたら、左寄りに来るようにスクロールする
			var x := tick_to_x(AudioEngine.get_display_tick())
			var g := grid_rect()
			if x > g.end.x - 30 or x < g.position.x:
				set_scroll(scroll_x + (x - g.position.x) - g.size.x * 0.15, scroll_y)
		queue_redraw()


func _draw() -> void:
	var g := grid_rect()
	var p := ProjectMgr.project
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_DARK)

	# トラックの行
	for tr in visible_track_count():
		var y := track_to_y(tr)
		if y > size.y or y + TRACK_H < TOP_H:
			continue
		var c := Color(0.19, 0.2, 0.23) if tr % 2 == 0 else Color(0.17, 0.18, 0.21)
		if p.is_track_muted(tr):
			c = c.darkened(0.35)
		draw_rect(Rect2(g.position.x, y, g.size.x, TRACK_H), c)
		draw_line(Vector2(g.position.x, y + TRACK_H), Vector2(g.end.x, y + TRACK_H), Color(0, 0, 0, 0.35))

	# ループ範囲
	if p.has_song_loop():
		var lx := tick_to_x(p.loop_start)
		var rx := tick_to_x(p.loop_end)
		draw_rect(Rect2(lx, g.position.y, rx - lx, g.size.y), Color(AppTheme.ACCENT, 0.06))

	# 縦線（拍は幅が十分なときだけ）
	var beat := p.ticks_per_beat()
	var bar := p.ticks_per_bar()
	var draw_beats := beat * zoom_x >= 10.0
	var step := beat if draw_beats else bar
	var t := maxi(0, floori(x_to_tick(g.position.x) / step) * step)
	while tick_to_x(t) <= g.end.x:
		var x := tick_to_x(t)
		draw_line(Vector2(x, g.position.y), Vector2(x, g.end.y), Color(1, 1, 1, 0.16 if t % bar == 0 else 0.05))
		t += step

	# クリップ
	for clip in p.clips:
		var r := clip_rect(clip)
		if r.intersects(g):
			_draw_clip(clip, r, p)

	if _drag == Drag.SELECT_BOX:
		var box := Rect2(_press_pos, _box_end - _press_pos).abs()
		draw_rect(box, Color(AppTheme.ACCENT, 0.15))
		draw_rect(box, AppTheme.ACCENT, false, 1.0)

	# テンポの切り替えの位置（うっすら縦線）
	for tc in p.tempo_changes:
		var tx := tick_to_x(tc.tick)
		if tx >= g.position.x and tx <= g.end.x:
			draw_line(Vector2(tx, g.position.y), Vector2(tx, g.end.y), Color(AppTheme.TEMPO, 0.25), 1.0)

	_draw_split_line(g)
	_draw_playhead(g)
	_draw_ruler(g)
	_draw_tempo_lane(g)
	_draw_headers(g)


func _draw_clip(p_clip: ClipData, p_r: Rect2, p_project: SongProject) -> void:
	if p_clip.is_automation():
		_draw_automation_clip(p_clip, p_r, p_project)
		return
	var pat := p_project.find_pattern(p_clip.pattern_id)
	var col := pat.color if pat else Color.GRAY
	var muted := p_project.is_track_muted(p_clip.track)
	var alpha := 0.4 if muted else 1.0
	draw_rect(p_r, Color(col.darkened(0.6), alpha))
	draw_rect(Rect2(p_r.position, Vector2(p_r.size.x, CLIP_HEADER_H)), Color(col.darkened(0.15), alpha))
	if p_r.size.x > 20:
		draw_string(_font, p_r.position + Vector2(4, CLIP_HEADER_H - 3), pat.name if pat else "?",
			HORIZONTAL_ALIGNMENT_LEFT, p_r.size.x - 6, 11, Color(0, 0, 0, 0.85 * alpha))

	# ノートの縮小表示（パターン内の音域を本体の高さに合わせる）
	if pat and not pat.notes.is_empty():
		var lo := 127
		var hi := 0
		for n in pat.notes:
			lo = mini(lo, n.key)
			hi = maxi(hi, n.key)
		var body := Rect2(p_r.position.x, p_r.position.y + CLIP_HEADER_H + 2, p_r.size.x, p_r.size.y - CLIP_HEADER_H - 4)
		var span := maxf(1.0, hi - lo)
		var limit := p_clip.effective_length(p_project)
		var pat_len := pat.length_ticks(p_project)
		# パターンより長いクリップは繰り返して鳴るので、繰り返し分も描く（2 回目以降は少し薄く、境目に線）
		var offset := 0
		while offset < limit and p_r.position.x + offset * zoom_x < size.x:
			if offset > 0:
				var bx := p_r.position.x + offset * zoom_x
				draw_line(Vector2(bx, body.position.y), Vector2(bx, body.end.y), Color(col.lightened(0.3), 0.5 * alpha), 1.0)
			var a := alpha * (1.0 if offset == 0 else 0.6)
			for n in pat.notes:
				var t := offset + n.tick
				if n.tick >= pat_len or t >= limit:
					continue
				var x := p_r.position.x + t * zoom_x
				if x > size.x:
					continue
				var w := maxf(1.5, mini(n.length, limit - t) * zoom_x)
				var y := body.position.y + (1.0 - (n.key - lo) / span) * (body.size.y - 2)
				draw_rect(Rect2(x, y, w, 2), Color(col.lightened(0.3), a))
			offset += pat_len

	var sel := selection.has(p_clip)
	draw_rect(p_r, Color.WHITE if sel else Color(0, 0, 0, 0.6), false, 1.5 if sel else 1.0)


## 分割ツール: マウスの下のクリップに、分ける位置の線を出す
func _draw_split_line(p_g: Rect2) -> void:
	if not split_tool or not p_g.has_point(_hover_pos):
		return
	var hit := clip_at(_hover_pos)
	if hit == null or hit.is_automation():
		return
	var t := snap_round(x_to_tick(_hover_pos.x))
	if not ClipTools.can_split(ProjectMgr.project, hit, t):
		return
	var x := tick_to_x(t)
	var targets: Array = selection if selection.has(hit) else [hit]
	for c: ClipData in targets:
		if ClipTools.can_split(ProjectMgr.project, c, t):
			var r := clip_rect(c)
			draw_line(Vector2(x, r.position.y - 2), Vector2(x, r.end.y + 2), AppTheme.ACCENT, 2.0)


## オートメーションのクリップ: 曲線を描く
func _draw_automation_clip(p_clip: ClipData, p_r: Rect2, p_project: SongProject) -> void:
	var a := p_project.find_automation(p_clip.automation_id)
	var col := a.color if a else Color.GRAY
	var ok := a != null and AutomationTarget.exists(p_project, a.target)
	var alpha := 0.4 if p_project.is_track_muted(p_clip.track) or not ok else 1.0
	draw_rect(p_r, Color(col.darkened(0.75), alpha))
	draw_rect(Rect2(p_r.position, Vector2(p_r.size.x, CLIP_HEADER_H)), Color(col.darkened(0.35), alpha))
	if p_r.size.x > 20:
		draw_string(_font, p_r.position + Vector2(4, CLIP_HEADER_H - 3), ("〜 " + a.name) if a else "?",
			HORIZONTAL_ALIGNMENT_LEFT, p_r.size.x - 6, 11, Color(1, 1, 1, 0.85 * alpha))
	if a and not a.points.is_empty():
		var body := Rect2(p_r.position.x, p_r.position.y + CLIP_HEADER_H + 2, p_r.size.x, p_r.size.y - CLIP_HEADER_H - 4)
		var length := p_clip.effective_length(p_project)
		var loop_len := a.loop_length(p_project.ticks_per_bar())
		var line := PackedVector2Array()
		for p in a.clip_points(length, loop_len):
			line.append(Vector2(p_r.position.x + p.x * zoom_x, body.position.y + (1.0 - p.y) * body.size.y))
		draw_polyline(line, Color(col.lightened(0.2), alpha), 1.5, true)
		# 繰り返しの境目
		var t := loop_len
		while t < length and p_r.position.x + t * zoom_x < size.x:
			var bx := p_r.position.x + t * zoom_x
			draw_line(Vector2(bx, body.position.y), Vector2(bx, body.end.y), Color(col.lightened(0.2), 0.35 * alpha), 1.0)
			t += loop_len
	var sel := selection.has(p_clip)
	draw_rect(p_r, Color.WHITE if sel else Color(0, 0, 0, 0.6), false, 1.5 if sel else 1.0)


func _draw_playhead(p_g: Rect2) -> void:
	# 再生開始位置（停止中も表示）
	var sx := tick_to_x(AudioEngine.song_start_tick)
	if sx >= p_g.position.x and sx <= p_g.end.x:
		draw_line(Vector2(sx, p_g.position.y), Vector2(sx, p_g.end.y), Color(AppTheme.PLAY, 0.35), 1.0)
	if not AudioEngine.is_playing() or AudioEngine.play_mode != AudioEngine.PlayMode.SONG:
		return
	var x := tick_to_x(AudioEngine.get_display_tick())
	if x >= p_g.position.x and x <= p_g.end.x:
		draw_line(Vector2(x, RULER_H), Vector2(x, size.y), Color(1, 1, 1, 0.75), 1.5)


## テンポの行: 曲の最初のテンポ（左端）と、途中の切り替え（◆ と BPM）
func _draw_tempo_lane(p_g: Rect2) -> void:
	var p := ProjectMgr.project
	var lane := Rect2(p_g.position.x, RULER_H, p_g.size.x, TEMPO_H)
	draw_rect(lane, AppTheme.PANEL_DARK.lightened(0.04))
	draw_line(Vector2(lane.position.x, lane.end.y - 0.5), Vector2(lane.end.x, lane.end.y - 0.5), AppTheme.BORDER)
	# 左端: 見えている範囲の先頭の位置のテンポ（スクロールしても今のテンポが分かるように）。
	# すぐ右に切り替えの ◆ があるときは、文字が重なるので出さない
	var left_x := maxf(tick_to_x(0), p_g.position.x)
	var near := p.tempo_changes.any(func(c: Dictionary) -> bool:
		var cx := tick_to_x(c.tick)
		return cx >= left_x - TEMPO_GRAB and cx < left_x + 56.0)
	if not near:
		var bpm := p.tempo_map().bpm_at(maxf(0.0, x_to_tick(left_x)))
		draw_string(_font, Vector2(left_x + 4, RULER_H + 14), "♩=%s" % _bpm_text(bpm), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, AppTheme.TEXT_DIM)
	for tc in p.tempo_changes:
		var x := tick_to_x(tc.tick)
		if x < p_g.position.x - 60 or x > p_g.end.x + 6:
			continue
		var cy := RULER_H + TEMPO_H * 0.5
		var col := AppTheme.ACCENT if _drag == Drag.TEMPO and int(tc.tick) == _tempo_dragged_tick() else AppTheme.TEMPO
		draw_colored_polygon(PackedVector2Array([Vector2(x, cy - 6), Vector2(x + 5, cy), Vector2(x, cy + 6), Vector2(x - 5, cy)]), col)
		draw_string(_font, Vector2(x + 7, RULER_H + 14), "♩=%s" % _bpm_text(tc.bpm), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, AppTheme.TEXT)


static func _bpm_text(p_bpm: float) -> String:
	return str(snappedf(p_bpm, 0.01)).trim_suffix(".0")


func _draw_ruler(p_g: Rect2) -> void:
	var p := ProjectMgr.project
	draw_rect(Rect2(0, 0, size.x, RULER_H), AppTheme.PANEL_HEADER)
	if p.has_song_loop():
		var lx := tick_to_x(p.loop_start)
		var rx := tick_to_x(p.loop_end)
		draw_rect(Rect2(lx, 0, rx - lx, 6), AppTheme.ACCENT)
	var bar := p.ticks_per_bar()
	# 小節番号が詰まりすぎないよう、表示間隔を広げる
	var every := 1
	while bar * every * zoom_x < 28.0:
		every *= 2
	var b := maxi(0, floori(x_to_tick(p_g.position.x) / bar))
	b -= b % every
	while tick_to_x(b * bar) <= size.x:
		var x := tick_to_x(b * bar)
		if x >= p_g.position.x - 1:
			draw_line(Vector2(x, 10), Vector2(x, RULER_H), AppTheme.TEXT_DIM)
			draw_string(_font, Vector2(x + 4, 19), str(b + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, AppTheme.TEXT)
		b += every
	# 再生開始位置の三角
	var sx := tick_to_x(AudioEngine.song_start_tick)
	if sx >= p_g.position.x - 6:
		draw_colored_polygon(PackedVector2Array([Vector2(sx - 6, 8), Vector2(sx + 6, 8), Vector2(sx, RULER_H - 2)]), AppTheme.PLAY)
	if _drag == Drag.RULER and absf(_box_end.x - _press_pos.x) > 4.0:
		var a := tick_to_x(snap_round(x_to_tick(minf(_press_pos.x, _box_end.x))))
		var z := tick_to_x(snap_round(x_to_tick(maxf(_press_pos.x, _box_end.x))))
		draw_rect(Rect2(a, 0, z - a, RULER_H), Color(AppTheme.ACCENT, 0.3))


func _draw_headers(p_g: Rect2) -> void:
	var p := ProjectMgr.project
	draw_rect(Rect2(0, RULER_H, HEADER_W, p_g.size.y), AppTheme.PANEL_HEADER)
	for tr in visible_track_count():
		var y := track_to_y(tr)
		if y > size.y or y + TRACK_H < TOP_H:
			continue
		draw_line(Vector2(0, y + TRACK_H), Vector2(HEADER_W, y + TRACK_H), AppTheme.BORDER)
		if tr >= p.track_count:
			if tr == add_track_row():
				draw_string(_font, Vector2(10, y + TRACK_H * 0.5 + 5), "＋ トラックを追加", HORIZONTAL_ALIGNMENT_LEFT, HEADER_W - 14, 13, AppTheme.ACCENT)
			continue
		var muted := p.is_track_muted(tr)
		if _drag == Drag.TRACK and tr == _drag_track:
			draw_rect(Rect2(0, y, HEADER_W, TRACK_H), Color(AppTheme.ACCENT, 0.25))
		draw_string(_font, Vector2(10, y + TRACK_H * 0.5 + 5), p.track_name(tr), HORIZONTAL_ALIGNMENT_LEFT, HEADER_W - 40, 13,
			AppTheme.TEXT_DIM if muted else AppTheme.TEXT)
		var led := _led_rect(tr)
		draw_rect(led, AppTheme.LED_OFF if muted else AppTheme.LED_ON)
	if _drag == Drag.TRACK:
		# 落とす位置の線（下へ動かすときはその行の下、上へはその行の上）
		var to := _track_drop_target(_box_end.y)
		if to != _drag_track:
			var ly := maxf(TOP_H + 2.0, track_to_y(to) + (TRACK_H if to > _drag_track else 0.0))
			draw_line(Vector2(0, ly), Vector2(size.x, ly), Color.WHITE, 3.0)
	draw_rect(Rect2(0, 0, HEADER_W, TOP_H), AppTheme.PANEL_HEADER)
	draw_string(_font, Vector2(10, RULER_H + 14), "テンポ", HORIZONTAL_ALIGNMENT_LEFT, HEADER_W - 14, 12, AppTheme.TEMPO)
	draw_line(Vector2(0, TOP_H - 0.5), Vector2(HEADER_W, TOP_H - 0.5), AppTheme.BORDER)
	draw_line(Vector2(HEADER_W, 0), Vector2(HEADER_W, size.y), AppTheme.BORDER, 2.0)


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
	if not mb.pressed:
		_end_drag(mb.position)
		accept_event()
		return
	grab_focus()
	_press_pos = mb.position
	_box_end = mb.position
	if mb.button_index == MOUSE_BUTTON_MIDDLE:
		_drag = Drag.PAN
	elif mb.position.y < RULER_H:
		if mb.position.x >= HEADER_W:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_drag = Drag.RULER
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				ProjectMgr.set_song_loop(0, 0)
	elif mb.position.y < TOP_H:
		if mb.position.x >= HEADER_W:
			_on_tempo_press(mb)
	elif mb.position.x < HEADER_W:
		var tr := y_to_track(mb.position.y)
		if tr >= ProjectMgr.project.track_count:
			if mb.button_index == MOUSE_BUTTON_LEFT and tr == add_track_row():
				ProjectMgr.add_playlist_tracks(1)
		elif mb.button_index == MOUSE_BUTTON_LEFT and _led_rect(tr).grow(4).has_point(mb.position):
			ProjectMgr.set_track_muted(tr, not ProjectMgr.project.is_track_muted(tr))
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.double_click:
			_rename_track(tr)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_drag = Drag.TRACK
			_drag_track = tr
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_open_track_menu(tr)
	elif mb.button_index == MOUSE_BUTTON_LEFT:
		_on_grid_left_press(mb)
	elif mb.button_index == MOUSE_BUTTON_RIGHT:
		_drag = Drag.ERASE
		_erased.clear()
		_erase_at(mb.position)
	accept_event()


func _on_wheel(mb: InputEventMouseButton) -> void:
	var dir := -1.0 if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT] else 1.0
	if mb.is_command_or_control_pressed():
		var tick_at_mouse := x_to_tick(mb.position.x)
		zoom_x = clampf(zoom_x * (0.85 if dir > 0 else 1.0 / 0.85), MIN_ZOOM, MAX_ZOOM)
		set_scroll(tick_at_mouse * zoom_x - (mb.position.x - HEADER_W), scroll_y)
	elif mb.shift_pressed or mb.button_index in [MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		set_scroll(scroll_x + dir * 80.0, scroll_y)
	else:
		set_scroll(scroll_x, scroll_y + dir * TRACK_H)


func _on_grid_left_press(mb: InputEventMouseButton) -> void:
	var hit := clip_at(mb.position)
	if split_tool and hit and not mb.is_command_or_control_pressed():
		split_at(hit, x_to_tick(mb.position.x))
		return
	if select_tool and hit == null and not mb.is_command_or_control_pressed():
		_drag = Drag.SELECT_BOX
		_box_base = selection.duplicate() if mb.shift_pressed else _list()
		selection = _box_base.duplicate()
		queue_redraw()
		return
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
			_box_base = selection.duplicate() if mb.shift_pressed else _list()
		return

	_creating.clear()
	if hit == null:
		hit = _new_clip_from_brush(y_to_track(mb.position.y), maxi(0, snap(x_to_tick(mb.position.x))))
		if hit == null:
			return
		ProjectMgr.apply_clips_live(_list(hit), _list())
		_creating.append(hit)
		selection = _list(hit)
	else:
		if not selection.has(hit):
			selection = _list(hit)
		# クリップをクリックしたら、そのパターン（オートメーション）を編集対象にする（FL Studio と同じ）
		if hit.is_automation():
			ProjectMgr.select_automation(hit.automation_id)
			automation_editor_requested.emit()
		else:
			ProjectMgr.select_pattern(hit.pattern_id)

	if mb.shift_pressed and _creating.is_empty():
		var copies: Array[ClipData] = []
		for c in selection:
			copies.append(c.copy())
		ProjectMgr.apply_clips_live(copies, _list())
		hit = copies[selection.find(hit)]
		selection = copies
		_creating = copies.duplicate()

	_anchor = hit
	var r := clip_rect(hit)
	_drag = Drag.RESIZE if mb.position.x >= r.end.x - RESIZE_GRIP and _creating.is_empty() else Drag.MOVE
	_drag_clips = selection.duplicate()
	_drag_old = _drag_clips.map(ProjectMgr.clip_state)
	queue_redraw()


## 分割ツールで p_tick（スナップする）の位置で分ける。クリックしたクリップを選んでいれば、選んだものすべて
func split_at(p_clip: ClipData, p_tick: float) -> void:
	var t := snap_round(p_tick)
	var targets: Array = selection.duplicate() if selection.has(p_clip) else [p_clip]
	if p_clip.is_automation():
		message.emit("オートメーションのクリップは分割できません")
	elif not ClipTools.can_split(ProjectMgr.project, p_clip, t):
		message.emit("クリップの端では分けられません（スナップを細かくすると、途中で分けられます）")
	else:
		selection = ProjectMgr.split_clips(targets, t)
	queue_redraw()


## 選んだクリップを結合する
func join_selection() -> void:
	var err := ProjectMgr.join_clips(selection)
	if not err.is_empty():
		message.emit(err)
		return
	var p := ProjectMgr.project
	selection = p.clips.filter(func(c: ClipData) -> bool: return c.pattern_id == ProjectMgr.current_pattern_id)
	queue_redraw()


func _on_mouse_motion(mm: InputEventMouseMotion) -> void:
	_hover_pos = mm.position
	if split_tool:
		queue_redraw()
	match _drag:
		Drag.NONE:
			var hit := clip_at(mm.position) if mm.position.x >= HEADER_W and mm.position.y > TOP_H else null
			if split_tool:
				mouse_default_cursor_shape = Control.CURSOR_IBEAM if hit else Control.CURSOR_ARROW
				return
			if hit and mm.position.x >= clip_rect(hit).end.x - RESIZE_GRIP:
				mouse_default_cursor_shape = Control.CURSOR_HSIZE
			elif select_tool and hit == null and mm.position.x >= HEADER_W and mm.position.y > TOP_H:
				mouse_default_cursor_shape = Control.CURSOR_CROSS
			else:
				mouse_default_cursor_shape = Control.CURSOR_ARROW
		Drag.MOVE:
			_drag_move(mm.position)
		Drag.RESIZE:
			_drag_resize(mm.position)
		Drag.SELECT_BOX:
			_box_end = mm.position
			var box := Rect2(_press_pos, _box_end - _press_pos).abs()
			var sel: Array[ClipData] = _box_base.duplicate()
			for c in ProjectMgr.project.clips:
				if box.intersects(clip_rect(c)) and not sel.has(c):
					sel.append(c)
			selection = sel
			queue_redraw()
		Drag.ERASE:
			_erase_at(mm.position)
		Drag.PAN:
			set_scroll(scroll_x - mm.relative.x, scroll_y - mm.relative.y)
		Drag.RULER, Drag.TRACK:
			_box_end = mm.position
			queue_redraw()
		Drag.TEMPO:
			_box_end = mm.position
			if absf(mm.position.x - _press_pos.x) > 4.0:
				ProjectMgr.preview_tempo_changes(_moved_tempo_list(mm.position.x))


func _drag_move(p_pos: Vector2) -> void:
	var a_old: Dictionary = _drag_old[_drag_clips.find(_anchor)]
	var raw := x_to_tick(p_pos.x) - x_to_tick(_press_pos.x)
	var dt: int = snap_round(a_old.start_tick + raw) - a_old.start_tick
	var dtr := y_to_track(p_pos.y) - y_to_track(_press_pos.y)
	for st in _drag_old:
		dt = maxi(dt, -st.start_tick)
		dtr = maxi(dtr, -st.track)
	for i in _drag_clips.size():
		_drag_clips[i].start_tick = _drag_old[i].start_tick + dt
		_drag_clips[i].track = _drag_old[i].track + dtr
	ProjectMgr.project.track_count = maxi(ProjectMgr.project.track_count, _anchor.track + 1)
	ProjectMgr.notify_clips_changed()


func _drag_resize(p_pos: Vector2) -> void:
	var p := ProjectMgr.project
	var a_len := _anchor_old_length()
	var a_old: Dictionary = _drag_old[_drag_clips.find(_anchor)]
	var raw := x_to_tick(p_pos.x) - x_to_tick(_press_pos.x)
	var min_len := maxi(p.ticks_per_step(), snap_ticks)
	var new_end: int = snap_round(a_old.start_tick + a_len + raw)
	var dl := maxi(min_len, new_end - a_old.start_tick) - a_len
	for i in _drag_clips.size():
		var c := _drag_clips[i]
		var old_len: int = _drag_old[i].length_ticks if _drag_old[i].length_ticks > 0 else _pattern_length(c)
		c.length_ticks = maxi(min_len, old_len + dl)
	ProjectMgr.notify_clips_changed()


func _anchor_old_length() -> int:
	var st: Dictionary = _drag_old[_drag_clips.find(_anchor)]
	return st.length_ticks if st.length_ticks > 0 else _pattern_length(_anchor)


## クリップの元の長さ（パターン／オートメーションの長さ）
func _pattern_length(p_clip: ClipData) -> int:
	var c := p_clip.copy()
	c.length_ticks = 0
	return c.effective_length(ProjectMgr.project)


## プレイリストに置くもの（ProjectMgr.playlist_brush_id）のクリップを作る
func _new_clip_from_brush(p_track: int, p_tick: int) -> ClipData:
	var p := ProjectMgr.project
	var a := p.find_automation(ProjectMgr.playlist_brush_id)
	if a:
		var c := ClipData.create(p_track, p_tick, 0)
		c.automation_id = a.id
		return c
	var pat := ProjectMgr.current_pattern()
	return ClipData.create(p_track, p_tick, pat.id) if pat else null


func _erase_at(p_pos: Vector2) -> void:
	var hit := clip_at(p_pos)
	if hit == null:
		return
	ProjectMgr.apply_clips_live(_list(), _list(hit))
	_erased.append(hit)
	selection.erase(hit)
	selection_changed.emit()


func _end_drag(p_pos: Vector2) -> void:
	match _drag:
		Drag.MOVE, Drag.RESIZE:
			if not _creating.is_empty():
				ProjectMgr.edit_clips("クリップの配置" if _creating.size() == 1 else "クリップの複製", _creating.duplicate(), _list(), true)
			else:
				ProjectMgr.commit_clip_states("クリップの移動" if _drag == Drag.MOVE else "クリップの長さ",
					_drag_clips.duplicate(), _drag_old.duplicate(), _drag_clips.map(ProjectMgr.clip_state))
		Drag.ERASE:
			if not _erased.is_empty():
				ProjectMgr.edit_clips("クリップの削除", _list(), _erased.duplicate(), true)
		Drag.RULER:
			if absf(p_pos.x - _press_pos.x) <= 4.0:
				AudioEngine.set_song_start(maxi(0, snap(x_to_tick(p_pos.x))))
			else:
				var a := maxi(0, snap_round(x_to_tick(minf(_press_pos.x, p_pos.x))))
				var b := maxi(0, snap_round(x_to_tick(maxf(_press_pos.x, p_pos.x))))
				ProjectMgr.set_song_loop(a, b)
		Drag.TRACK:
			if absf(p_pos.y - _press_pos.y) > 4.0:
				ProjectMgr.move_playlist_track(_drag_track, _track_drop_target(p_pos.y))
		Drag.TEMPO:
			if absf(p_pos.x - _press_pos.x) > 4.0:
				ProjectMgr.set_tempo_changes(_moved_tempo_list(p_pos.x), "テンポの切り替えの移動", _tempo_old)
			else:
				ProjectMgr.preview_tempo_changes(_tempo_old) # 動かしていなければ元のまま。BPM を入力する
				edit_tempo_change(_tempo_tick)
	_drag = Drag.NONE
	_tempo_tick = -1
	_drag_track = -1
	_creating.clear()
	_erased.clear()
	_drag_clips.clear()
	_drag_old.clear()
	queue_redraw()


func _get_tooltip(p_pos: Vector2) -> String:
	if p_pos.y >= RULER_H and p_pos.y < TOP_H:
		if p_pos.x < HEADER_W or tempo_change_at(p_pos.x) < 0:
			return "テンポ（BPM）の切り替え（ソフラン）\nクリック: その位置にテンポの切り替えを置く\n左端の ♩=: 見えている範囲の先頭のテンポ\n曲の頭（1 小節目）をクリック: 曲の最初のテンポ（ツールバーの BPM と同じ）"
		return "クリック: BPM を変える / ドラッグ: 移動 / 右クリック: 消す"
	if p_pos.x >= HEADER_W or p_pos.y < TOP_H:
		return ""
	var tr := y_to_track(p_pos.y)
	if tr == add_track_row():
		return "クリックでトラックを 1 本増やす"
	if tr > add_track_row():
		return ""
	return "%s\nドラッグ: 順番を入れ替え / ダブルクリック: 名前の変更\n● クリック: ミュート / 右クリック: 挿入・移動・削除" % ProjectMgr.project.track_name(tr)


## トラックをドラッグして落とす先（既存のトラックの範囲に収める）
func _track_drop_target(p_y: float) -> int:
	return clampi(y_to_track(p_y), 0, ProjectMgr.project.track_count - 1)


func _rename_track(p_track: int) -> void:
	var p := ProjectMgr.project
	_text_dialog.ask("トラック名の変更（空にすると番号に戻る）", p.track_names.get(p_track, ""), func(n: String) -> void:
		ProjectMgr.rename_playlist_track(p_track, n))


func _open_track_menu(p_track: int) -> void:
	_menu_track = p_track
	var p := ProjectMgr.project
	var n := p.clips.filter(func(c: ClipData) -> bool: return c.track == p_track).size()
	var del_i := _track_menu.get_item_index(TrackMenu.DELETE)
	_track_menu.set_item_text(del_i, "トラックを削除（クリップ %d 個も消えます）" % n if n > 0 else "トラックを削除")
	_track_menu.set_item_disabled(del_i, p.track_count <= 1)
	_track_menu.set_item_disabled(_track_menu.get_item_index(TrackMenu.MOVE_UP), p_track == 0)
	_track_menu.set_item_disabled(_track_menu.get_item_index(TrackMenu.MOVE_DOWN), p_track >= p.track_count - 1)
	UiUtil.popup_at_mouse(_track_menu, self)


func _on_track_menu(p_id: int) -> void:
	var t := _menu_track
	match p_id:
		TrackMenu.RENAME:
			_rename_track(t)
		TrackMenu.INSERT_ABOVE:
			ProjectMgr.insert_playlist_track(t)
		TrackMenu.INSERT_BELOW:
			ProjectMgr.insert_playlist_track(t + 1)
		TrackMenu.MOVE_UP:
			ProjectMgr.move_playlist_track(t, t - 1)
		TrackMenu.MOVE_DOWN:
			ProjectMgr.move_playlist_track(t, t + 1)
		TrackMenu.DELETE:
			ProjectMgr.delete_playlist_track(t)


func _on_key(key: InputEventKey) -> void:
	match key.keycode:
		KEY_DELETE, KEY_BACKSPACE:
			if not selection.is_empty():
				ProjectMgr.edit_clips("クリップの削除", _list(), selection.duplicate())
				selection = _list()
				accept_event()
		KEY_A:
			if key.is_command_or_control_pressed():
				selection = ProjectMgr.project.clips.duplicate()
				queue_redraw()
				accept_event()
		KEY_ESCAPE:
			if split_tool:
				split_tool = false
			elif select_tool and selection.is_empty():
				select_tool = false
			else:
				selection = _list()
			queue_redraw()
			accept_event()
		KEY_C:
			if not key.is_command_or_control_pressed():
				split_tool = not split_tool
				accept_event()
		KEY_B, KEY_P:
			if not key.is_command_or_control_pressed() and not key.shift_pressed and not LiveInput.pc_keyboard:
				select_tool = key.keycode == KEY_B # P は置くツールに戻す（ピアノロールと同じ）
				if not select_tool:
					split_tool = false
				accept_event()


# ------------------------------------------------------------
# テンポの行
# ------------------------------------------------------------

## p_x の近くにあるテンポの切り替えの tick（無ければ -1）
func tempo_change_at(p_x: float) -> int:
	var best := -1
	var best_d := TEMPO_GRAB
	for tc in ProjectMgr.project.tempo_changes:
		var d := absf(tick_to_x(tc.tick) - p_x)
		if d <= best_d:
			best_d = d
			best = int(tc.tick)
	return best


func _on_tempo_press(mb: InputEventMouseButton) -> void:
	var p := ProjectMgr.project
	var at := tempo_change_at(mb.position.x)
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		if at >= 0:
			ProjectMgr.remove_tempo_change(at)
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if at >= 0:
		_drag = Drag.TEMPO
		_tempo_tick = at
		_tempo_old = p.tempo_changes.duplicate(true)
		return
	var tick := maxi(0, snap_round(x_to_tick(mb.position.x)))
	if tick <= 0:
		edit_base_tempo()
	else:
		add_tempo_change(tick)


## p_tick に切り替えを置く（BPM を入力してもらう。最初はその位置のテンポ）
func add_tempo_change(p_tick: int) -> void:
	var p := ProjectMgr.project
	_text_dialog.ask("%s 小節目からのテンポ（BPM）" % p.format_position(p_tick), _bpm_text(p.tempo_map().bpm_at(p_tick)), func(t: String) -> void:
		var bpm := _parse_bpm(t)
		if bpm > 0.0:
			ProjectMgr.put_tempo_change(p_tick, bpm))


## 置いてある切り替えの BPM を変える
func edit_tempo_change(p_tick: int) -> void:
	var p := ProjectMgr.project
	var cur: Array = p.tempo_changes.filter(func(c: Dictionary) -> bool: return int(c.tick) == p_tick)
	if cur.is_empty():
		return
	_text_dialog.ask("%s 小節目からのテンポ（BPM。消すときは ◆ を右クリック）" % p.format_position(p_tick), _bpm_text(cur[0].bpm), func(t: String) -> void:
		var bpm := _parse_bpm(t)
		if bpm > 0.0:
			ProjectMgr.put_tempo_change(p_tick, bpm))


func edit_base_tempo() -> void:
	_text_dialog.ask("曲の最初のテンポ（BPM）", _bpm_text(ProjectMgr.project.bpm), func(t: String) -> void:
		var bpm := _parse_bpm(t)
		if bpm > 0.0:
			ProjectMgr.set_bpm(bpm))


## 入力された BPM（20〜400）。数でなければ 0
static func _parse_bpm(p_text: String) -> float:
	var t := p_text.strip_edges()
	if not t.is_valid_float():
		return 0.0
	return clampf(t.to_float(), 20.0, 400.0)


func _tempo_dragged_tick() -> int:
	return maxi(1, snap_round(x_to_tick(_box_end.x))) if absf(_box_end.x - _press_pos.x) > 4.0 else _tempo_tick


## ドラッグ中の一覧（つかんだ切り替えを p_x へ。曲の頭より前には動かさない）
func _moved_tempo_list(p_x: float) -> Array:
	var to := maxi(1, snap_round(x_to_tick(p_x)))
	var list := []
	var moved := {}
	for c in _tempo_old:
		if int(c.tick) == _tempo_tick:
			moved = {"tick": to, "bpm": c.bpm}
		else:
			list.append(c.duplicate())
	if not moved.is_empty():
		list.append(moved) # 同じ位置にほかの切り替えがあれば、動かしたほうが残る
	return list


func _list(p_clip: ClipData = null) -> Array[ClipData]:
	var a: Array[ClipData] = []
	if p_clip:
		a.append(p_clip)
	return a
