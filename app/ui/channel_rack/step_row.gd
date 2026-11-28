class_name StepRow
extends Control
## チャンネルラックの 1 行分のステップ（16 分音符のマス）。
## 左クリック/ドラッグで描く、右クリック/ドラッグで消す（FL Studio と同じ）。
## Alt+ホイールで、そのマスのベロシティを変える（色の濃さで表示）。
## ドラッグ中の変更はその場で音に反映し、離した時点で 1 つの Undo にまとめる。

const CELL_W := 26.0
const CELL_H := 34.0
const GAP := 3.0
const BEAT_GAP := 6.0 # 拍の切れ目は少し広く空ける

var channel: ChannelData

var _paint_on := true
var _dragging := false
var _pattern: PatternData
var _added: Array[NoteData] = []
var _removed: Array[NoteData] = []
var _playhead_step := -1
var _style_cache := {}


func _init(p_channel: ChannelData) -> void:
	channel = p_channel
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE


func _ready() -> void:
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(_refresh_size)
	_refresh_size()


func step_count() -> int:
	var pat := ProjectMgr.current_pattern()
	if pat == null:
		return 16
	return pat.length_ticks(ProjectMgr.project) / ProjectMgr.project.ticks_per_step()


func _refresh_size() -> void:
	var n := step_count()
	custom_minimum_size = Vector2(_cell_x(n), CELL_H)
	queue_redraw()


func _cell_x(p_step: int) -> float:
	return p_step * (CELL_W + GAP) + (p_step / 4) * (BEAT_GAP - GAP)


func _step_at(p_x: float) -> int:
	for s in step_count():
		var x := _cell_x(s)
		if p_x >= x and p_x < x + CELL_W + GAP:
			return s
	return -1


func _on_project_changed(p_kind: StringName) -> void:
	if p_kind == ProjectMgr.KIND_NOTES or p_kind == ProjectMgr.KIND_PATTERNS:
		_refresh_size()


func _process(_delta: float) -> void:
	var step := -1
	if AudioEngine.is_playing() and AudioEngine.play_mode == AudioEngine.PlayMode.PATTERN:
		step = int(AudioEngine.get_display_tick()) / ProjectMgr.project.ticks_per_step()
	if step != _playhead_step:
		_playhead_step = step
		queue_redraw()


func _draw() -> void:
	var pat := ProjectMgr.current_pattern()
	var step_ticks := ProjectMgr.project.ticks_per_step()
	for s in step_count():
		var note := pat.find_note(channel.id, s * step_ticks) if pat else null
		var base := AppTheme.STEP_OFF if (s / 4) % 2 == 0 else AppTheme.STEP_OFF_ALT
		var rect := Rect2(_cell_x(s), 0, CELL_W, CELL_H)
		if note:
			# ベロシティが小さいほど地の色に近づける（8 段階に丸めてスタイルを使い回す）
			var v := snappedf(note.velocity, 0.125)
			draw_style_box(_box(base.lerp(AppTheme.STEP_ON, 0.3 + 0.7 * v)), rect)
		else:
			draw_style_box(_box(base), rect)
		if s == _playhead_step:
			draw_style_box(_box(AppTheme.PLAYHEAD), rect)


func _box(p_color: Color) -> StyleBoxFlat:
	if not _style_cache.has(p_color):
		_style_cache[p_color] = AppTheme.flat(p_color, 3)
	return _style_cache[p_color]


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and mb.alt_pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		if _adjust_velocity(_step_at(mb.position.x), 0.05 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -0.05):
			accept_event()
		return
	if mb and (mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT):
		if mb.pressed and not _dragging:
			_begin_stroke(mb.button_index == MOUSE_BUTTON_LEFT, mb.position.x)
		elif not mb.pressed and _dragging:
			_end_stroke()
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _dragging:
		_paint(_step_at(mm.position.x))
		accept_event()


## 左クリックは「押したマスが空なら描く／埋まっていれば消す」、右クリックは常に消す
func _begin_stroke(p_left: bool, p_x: float) -> void:
	_pattern = ProjectMgr.current_pattern()
	var step := _step_at(p_x)
	if _pattern == null or step < 0:
		return
	var exists := _pattern.find_note(channel.id, step * ProjectMgr.project.ticks_per_step()) != null
	_paint_on = p_left and not exists
	_dragging = true
	_added.clear()
	_removed.clear()
	_paint(step)


func _paint(p_step: int) -> void:
	if p_step < 0 or _pattern == null:
		return
	var step_ticks := ProjectMgr.project.ticks_per_step()
	var tick := p_step * step_ticks
	var existing := _pattern.find_note(channel.id, tick)
	var none: Array[NoteData] = []
	if _paint_on and existing == null:
		var add: Array[NoteData] = [NoteData.create(channel.id, tick, step_ticks)]
		_added.append_array(add)
		ProjectMgr.apply_notes_live(_pattern, add, none)
	elif not _paint_on and existing != null:
		var remove: Array[NoteData] = [existing]
		_removed.append(existing)
		ProjectMgr.apply_notes_live(_pattern, none, remove)


func _adjust_velocity(p_step: int, p_delta: float) -> bool:
	var pat := ProjectMgr.current_pattern()
	if pat == null or p_step < 0:
		return false
	var note := pat.find_note(channel.id, p_step * ProjectMgr.project.ticks_per_step())
	if note == null:
		return false
	ProjectMgr.set_note_velocity(note, note.velocity + p_delta)
	tooltip_text = "ベロシティ %d%%" % roundi(note.velocity * 100)
	return true


func _end_stroke() -> void:
	_dragging = false
	if _pattern:
		ProjectMgr.edit_notes("ステップの入力" if _paint_on else "ステップの削除", _pattern, _added.duplicate(), _removed.duplicate(), true)
	_pattern = null
