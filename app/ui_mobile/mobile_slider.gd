class_name MobileSlider
extends HBoxContainer
## スマホ用の、指で動かすスライダー（つまみの代わり）。シンセ・エフェクト・ミキサー・チャンネルで共通に使う。
##
##   [名前      ] [━━━━━●──────] [ 80% ] [−] [+]
##
## バーを横にドラッグ（触った所へ飛ぶ）で値を変える。ダブルタップで既定の値に戻す。−/+ で step ずつ動かす。
## 動かしている間は live(value) を出し（その場で音に反映する）、離したら committed(old, new)（1 回の Undo にまとめる）。
##
##   var s := MobileSlider.new("音量", 0.0, 1.25, 0.8, 0.01, func(v: float) -> String: return "%d%%" % roundi(v * 100))
##   s.value = ch.volume
##   s.live.connect(func(v: float) -> void: ProjectMgr.preview_channel_values(ch, {"volume": v}))
##   s.committed.connect(func(old: float, v: float) -> void: ProjectMgr.update_channel(ch, {"volume": v}, "音量", {"volume": old}))

signal live(value: float)
signal committed(old_value: float, new_value: float)

const H := 44.0

var min_value := 0.0
var max_value := 1.0
var default_value := 0.0
var step := 0.01 ## −/+ で動かす量（0 なら範囲の 1/100）。整数の値なら 1
var format: Callable ## 値の表示（無ければ小数 2 桁）
var info: Dictionary = {} ## エンジンのカタログの 1 項目（シンセ・エフェクト）。あれば対数・段階・単位の表示をそれに合わせる
var value := 0.0:
	set(v):
		value = clampf(v, min_value, max_value)
		_refresh()

var name_label: Label
var bar: Control
var value_label: Label
var _drag_from := 0.0 ## ドラッグを始めたときの値（committed の old）
var _dragging := false


func _init(p_label: String, p_min: float, p_max: float, p_default: float, p_step := 0.0, p_format := Callable()) -> void:
	min_value = p_min
	max_value = p_max
	default_value = p_default
	step = p_step if p_step > 0.0 else (p_max - p_min) / 100.0
	format = p_format
	value = p_default
	custom_minimum_size.y = H
	add_theme_constant_override("separation", 6)

	name_label = Label.new()
	name_label.text = p_label
	name_label.custom_minimum_size.x = 92
	name_label.clip_text = true
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(name_label)

	bar = Control.new()
	bar.custom_minimum_size = Vector2(120, H)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bar.draw.connect(_draw_bar)
	bar.gui_input.connect(_on_bar_input)
	add_child(bar)

	value_label = Label.new()
	value_label.custom_minimum_size.x = 64
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value_label.add_theme_color_override("font_color", AppTheme.ACCENT)
	add_child(value_label)

	for d in [-1, 1]:
		var b := Button.new()
		b.text = "−" if d < 0 else "+"
		b.custom_minimum_size = Vector2(40, H)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(nudge.bind(d))
		add_child(b)
	_refresh()


func _refresh() -> void:
	if value_label:
		value_label.text = format.call(value) if format.is_valid() else "%.2f" % value
	if bar:
		bar.queue_redraw()


## カタログの項目（シンセ・エフェクトのパラメータ）から作る。段階のあるもの（声の数・オクターブ）は段階ずつ、ほかは 1% ずつ動かす
static func from_info(p_info: Dictionary, p_value: float) -> MobileSlider:
	var steps := int(p_info.get("steps", 0))
	var st := (float(p_info.max) - float(p_info.min)) / (steps - 1) if steps > 1 else 0.0
	var s := MobileSlider.new(p_info.label, float(p_info.min), float(p_info.max), float(p_info.default), st)
	s.info = p_info
	s.format = func(v: float) -> String: return EffectCatalog.format_value(p_info, v)
	s.value = p_value
	return s


func ratio() -> float:
	if not info.is_empty():
		return EffectCatalog.value_to_norm(info, value)
	return (value - min_value) / maxf(0.000001, max_value - min_value)


func _draw_bar() -> void:
	var y := bar.size.y * 0.5
	var r := Rect2(8, y - 4, bar.size.x - 16, 8)
	bar.draw_rect(r, AppTheme.PANEL_DARK)
	# 0 をまたぐ範囲（パンなど）は真ん中から塗る
	var zero := 0.0 if min_value >= 0.0 else clampf(-min_value / (max_value - min_value), 0.0, 1.0)
	var a := r.position.x + r.size.x * zero
	var b := r.position.x + r.size.x * ratio()
	bar.draw_rect(Rect2(minf(a, b), r.position.y, absf(b - a), r.size.y), AppTheme.ACCENT)
	bar.draw_circle(Vector2(b, y), 11.0, AppTheme.TEXT if not _dragging else AppTheme.ACCENT)


func _value_at(p_x: float) -> float:
	var t := clampf((p_x - 8.0) / maxf(1.0, bar.size.x - 16.0), 0.0, 1.0)
	if not info.is_empty():
		return EffectCatalog.norm_to_value(info, t)
	return _snap(min_value + (max_value - min_value) * t)


## 整数の値（ユニゾンの声の数など）は整数に丸める
func _snap(p_v: float) -> float:
	return roundf(p_v) if step >= 1.0 else p_v


func _on_bar_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed and mb.double_click:
			_dragging = false
			set_and_commit(default_value) # ダブルタップで既定の値
		elif mb.pressed:
			_dragging = true
			_drag_from = value
			value = _value_at(mb.position.x)
			live.emit(value)
		elif _dragging:
			_dragging = false
			if not is_equal_approx(_drag_from, value):
				committed.emit(_drag_from, value)
			bar.queue_redraw()
		bar.accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _dragging:
		value = _value_at(mm.position.x)
		live.emit(value)
		bar.accept_event()


## モデルの値に合わせる（Undo などで変わったとき）。動かしている最中は合わせない
func sync(p_value: float) -> void:
	if not _dragging:
		value = p_value


## パンの表示（L 30 / C / R 30）
static func pan_text(p_v: float) -> String:
	var n := roundi(absf(p_v) * 100)
	return "C" if n == 0 else ("L %d" % n if p_v < 0 else "R %d" % n)


## −/+ で step ずつ動かす
func nudge(p_dir: int) -> void:
	if not info.is_empty() and int(info.get("steps", 0)) <= 1:
		set_and_commit(EffectCatalog.norm_to_value(info, ratio() + 0.01 * p_dir)) # 対数のものも見た目で 1% ずつ
		return
	set_and_commit(_snap(value + step * p_dir))


## 値を決めて、すぐ確定する（ダブルタップ・−/+ から）
func set_and_commit(p_value: float) -> void:
	var old := value
	value = p_value
	if not is_equal_approx(old, value):
		live.emit(value)
		committed.emit(old, value)
