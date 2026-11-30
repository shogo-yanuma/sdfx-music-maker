class_name Knob
extends Control
## FL Studio 風の回転ノブ。上下ドラッグで値を変える（Ctrl で細かく）、ダブルクリックで既定値に戻す。
## ドラッグ中は value_changed、離したときに edit_committed(変更前, 変更後) を出す。
## Undo の登録は edit_committed 側で 1 回だけ行う想定。

signal value_changed(value: float)
signal edit_committed(old_value: float, new_value: float)

const START_ANGLE := deg_to_rad(135.0)
const SWEEP := deg_to_rad(270.0)
const DRAG_PIXELS := 160.0 # 全範囲を動かすのに必要な縦方向のドラッグ量

var min_value := 0.0
var max_value := 1.0
var default_value := 0.0
var bipolar := false ## true なら中央（12 時）から左右に弧を描く（パン用）
var color := AppTheme.ACCENT
var format_value: Callable = func(v: float) -> String: return "%.2f" % v
var title := ""

var value := 0.0:
	set(v):
		value = clampf(v, min_value, max_value)
		tooltip_text = "%s: %s" % [title, format_value.call(value)] if not title.is_empty() else format_value.call(value)
		queue_redraw()

var _dragging := false
var _drag_start_value := 0.0


func _init(p_title := "", p_min := 0.0, p_max := 1.0, p_default := 0.0, p_bipolar := false) -> void:
	title = p_title
	min_value = p_min
	max_value = p_max
	default_value = p_default
	bipolar = p_bipolar
	value = p_default
	custom_minimum_size = Vector2(28, 28)
	mouse_default_cursor_shape = Control.CURSOR_VSIZE
	focus_mode = Control.FOCUS_NONE


func set_value_no_signal(p_value: float) -> void:
	if not _dragging:
		value = p_value


func _ratio(p_value: float) -> float:
	return inverse_lerp(min_value, max_value, p_value)


func _draw() -> void:
	var c := size * 0.5
	var r := minf(size.x, size.y) * 0.5 - 2.0
	draw_circle(c, r, AppTheme.PANEL_DARK)
	draw_arc(c, r - 1.5, START_ANGLE, START_ANGLE + SWEEP, 32, AppTheme.STEP_OFF, 3.0, true)
	var a := START_ANGLE + SWEEP * _ratio(value)
	var from := START_ANGLE + SWEEP * (0.5 if bipolar else 0.0)
	if not is_equal_approx(a, from):
		draw_arc(c, r - 1.5, minf(from, a), maxf(from, a), 24, color, 3.0, true)
	draw_line(c, c + Vector2.from_angle(a) * (r - 4.0), AppTheme.TEXT, 2.0, true)


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb:
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.double_click:
				var old := value
				_dragging = false
				_set_and_emit(default_value)
				edit_committed.emit(old, value)
			elif mb.pressed:
				_dragging = true
				_drag_start_value = value
			elif _dragging:
				_dragging = false
				if not is_equal_approx(_drag_start_value, value):
					edit_committed.emit(_drag_start_value, value)
			accept_event()
		elif mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var old := value
			var step := (max_value - min_value) / 50.0 * (1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0)
			_set_and_emit(value + step)
			if not is_equal_approx(old, value):
				edit_committed.emit(old, value)
			accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _dragging:
		var scale := (max_value - min_value) / DRAG_PIXELS * (0.2 if mm.is_command_or_control_pressed() else 1.0)
		_set_and_emit(value - mm.relative.y * scale)
		accept_event()


func _set_and_emit(p_value: float) -> void:
	var old := value
	value = p_value
	if not is_equal_approx(old, value):
		value_changed.emit(value)
