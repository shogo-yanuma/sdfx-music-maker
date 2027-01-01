class_name MobileStepRow
extends Control
## スマホ用のステップの 1 行（1 チャンネル分）。指で触りやすいよう、幅いっぱいに 16 マス（1 ページ）を並べる。
## タップで置く／消す。そのまま横になぞると同じ向き（置く・消す）で続けて塗れる。離した所で 1 つの Undo にまとめる。
## 16 マスより長いパターンは page で表示する範囲を切り替える（page 0 = 1〜16 マス目）。

const STEPS_PER_PAGE := 16
const GAP := 3.0
const BEAT_GAP := 8.0 ## 拍の切れ目は広めに空ける

var channel: ChannelData
var page := 0:
	set(v):
		page = v
		queue_redraw()

var _paint_on := true
var _dragging := false
var _pattern: PatternData
var _added: Array[NoteData] = []
var _removed: Array[NoteData] = []
var _last_step := -1 ## なぞっている間の直前のマス（速く動かして飛ばしたマスも埋める）
var _playhead_step := -1
var _style_cache := {}


func _init(p_channel: ChannelData) -> void:
	channel = p_channel
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(queue_redraw)
	resized.connect(queue_redraw)


func step_count() -> int:
	var pat := ProjectMgr.current_pattern()
	if pat == null:
		return STEPS_PER_PAGE
	return pat.length_ticks(ProjectMgr.project) / ProjectMgr.project.ticks_per_step()


## 表示しているページの p_i 番目（0..15）のマスの四角
func cell_rect(p_i: int) -> Rect2:
	var beats := STEPS_PER_PAGE / 4
	var w := (size.x - GAP * (STEPS_PER_PAGE - beats) - BEAT_GAP * (beats - 1)) / STEPS_PER_PAGE
	var x := p_i * (w + GAP) + (p_i / 4) * (BEAT_GAP - GAP)
	return Rect2(x, 0, w, size.y)


## p_x の位置のステップ（パターンの中の番号。マスが無ければ -1）
func step_at(p_x: float) -> int:
	for i in STEPS_PER_PAGE:
		var r := cell_rect(i)
		if p_x >= r.position.x - GAP * 0.5 and p_x < r.end.x + GAP * 0.5:
			var s := page * STEPS_PER_PAGE + i
			return s if s < step_count() else -1
	return -1


func _on_project_changed(p_kind: StringName) -> void:
	if p_kind == ProjectMgr.KIND_NOTES or p_kind == ProjectMgr.KIND_PATTERNS:
		queue_redraw()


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
	var count := step_count()
	for i in STEPS_PER_PAGE:
		var s := page * STEPS_PER_PAGE + i
		var rect := cell_rect(i)
		if s >= count:
			draw_style_box(_box(AppTheme.PANEL_DARK), rect) # パターンの外
			continue
		var note := pat.find_note(channel.id, s * step_ticks) if pat else null
		var base := AppTheme.STEP_OFF if (i / 4) % 2 == 0 else AppTheme.STEP_OFF_ALT
		if note:
			var v := snappedf(note.velocity, 0.125)
			draw_style_box(_box(base.lerp(AppTheme.STEP_ON, 0.3 + 0.7 * v)), rect)
		else:
			draw_style_box(_box(base), rect)
		if s == _playhead_step:
			draw_style_box(_box(AppTheme.PLAYHEAD), rect)


func _box(p_color: Color) -> StyleBoxFlat:
	if not _style_cache.has(p_color):
		_style_cache[p_color] = AppTheme.flat(p_color, 4)
	return _style_cache[p_color]


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed and not _dragging:
			_begin_stroke(mb.position.x)
		elif not mb.pressed and _dragging:
			_end_stroke()
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _dragging:
		var s := step_at(mm.position.x)
		if s >= 0:
			var from := _last_step if _last_step >= 0 else s
			for i in range(mini(from, s), maxi(from, s) + 1):
				_paint(i)
			_last_step = s
		accept_event()


## 押したマスが空なら「置く」、埋まっていれば「消す」でなぞり始める
func _begin_stroke(p_x: float) -> void:
	_pattern = ProjectMgr.current_pattern()
	var step := step_at(p_x)
	if _pattern == null or step < 0:
		return
	_paint_on = _pattern.find_note(channel.id, step * ProjectMgr.project.ticks_per_step()) == null
	_dragging = true
	_added.clear()
	_removed.clear()
	_last_step = step
	_paint(step)
	if _paint_on and not AudioEngine.is_playing():
		AudioEngine.preview_channel(channel) # 止まっているときは置いた音を鳴らす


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


func _end_stroke() -> void:
	_dragging = false
	if _pattern and (not _added.is_empty() or not _removed.is_empty()):
		ProjectMgr.edit_notes("ステップの入力" if _paint_on else "ステップの削除", _pattern, _added.duplicate(), _removed.duplicate(), true)
	_pattern = null
