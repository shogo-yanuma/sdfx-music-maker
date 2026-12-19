class_name ParamControl
extends VBoxContainer
## パラメータ 1 つ分のつまみ（または選択式のボタン）と、名前・値の表示。
## エフェクトとシンセで共通。p_info はエンジンのカタログの 1 項目（name, label, min, max, default, unit, steps, log, choices）。
## ドラッグ中は previewed(value)、確定したら committed(value, old_value) を出す（選択式は両方を続けて出す）。
## committed の時点では値は反映済み（受け手は Undo の登録だけ行う）。

signal previewed(value: float)
signal committed(value: float, old_value: float)
## 右クリック（「オートメーションを作る」のメニューを出す）
signal context_requested

var info: Dictionary
var _knob: Knob
var _option: OptionButton
var _value_label: Label


func _init(p_info: Dictionary, p_value: float) -> void:
	info = p_info
	custom_minimum_size = Vector2(72, 0)
	add_theme_constant_override("separation", 1)
	var title := Label.new()
	title.text = p_info.label
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 11)
	title.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	add_child(title)

	var choices: PackedStringArray = p_info.get("choices", PackedStringArray())
	if not choices.is_empty():
		_option = OptionButton.new()
		_option.focus_mode = Control.FOCUS_NONE
		_option.add_theme_font_size_override("font_size", 12)
		for i in choices.size():
			_option.add_item(choices[i], i)
		_option.item_selected.connect(func(i: int) -> void:
			var old := _current
			_current = float(info.min) + i
			_update_label()
			previewed.emit(_current)
			committed.emit(_current, old))
		_option.gui_input.connect(_on_widget_input)
		add_child(_option)
	else:
		_knob = Knob.new(p_info.label, 0.0, 1.0, EffectCatalog.value_to_norm(p_info, p_info.default))
		_knob.custom_minimum_size = Vector2(36, 36)
		_knob.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_knob.format_value = func(n: float) -> String:
			return EffectCatalog.format_value(info, EffectCatalog.norm_to_value(info, n))
		_knob.value_changed.connect(func(n: float) -> void:
			_current = EffectCatalog.norm_to_value(info, n)
			_update_label()
			previewed.emit(_current))
		_knob.edit_committed.connect(func(old_n: float, new_n: float) -> void:
			committed.emit(EffectCatalog.norm_to_value(info, new_n), EffectCatalog.norm_to_value(info, old_n)))
		_knob.gui_input.connect(_on_widget_input)
		add_child(_knob)

	_value_label = Label.new()
	_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_value_label.add_theme_font_size_override("font_size", 11)
	add_child(_value_label)
	_value_label.visible = _option == null # 選択式はボタンに値が出ているので重ねて出さない
	set_value_no_signal(p_value)


var _current := 0.0


func set_value_no_signal(p_value: float) -> void:
	_current = p_value
	if _knob:
		_knob.set_value_no_signal(EffectCatalog.value_to_norm(info, p_value))
	elif _option:
		_option.select(clampi(roundi(p_value - float(info.min)), 0, _option.item_count - 1))
	_update_label()


## オートメーションの対象を付ける（付いていれば色が変わり、SONG の再生中は今の値を出す）
func set_automation(p_target: Dictionary) -> void:
	if _knob == null:
		return
	_knob.live_convert = func(v: float) -> float: return EffectCatalog.value_to_norm(info, v)
	_knob.live_changed.connect(func(v: float, live: bool) -> void:
		_value_label.text = EffectCatalog.format_value(info, v if live else _current)
		_value_label.add_theme_color_override("font_color", AppTheme.AUTOMATION) if live else _value_label.remove_theme_color_override("font_color"))
	_knob.automation_key = AutomationTarget.key(p_target)


func get_knob() -> Knob:
	return _knob


func get_option() -> OptionButton:
	return _option


func value_text() -> String:
	return _value_label.text


func _on_widget_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		context_requested.emit()
		accept_event()


func _update_label() -> void:
	_value_label.text = EffectCatalog.format_value(info, _current)
