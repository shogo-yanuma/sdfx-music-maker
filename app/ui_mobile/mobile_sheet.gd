class_name MobileSheet
extends Control
## スマホ用の「シート」（画面の上に重ねる小さなパネル）。メニュー・ファイルの一覧・名前の入力・確認に使う。
## 暗くした背景をタップするか ✕ で閉じる。PopupMenu より項目を大きくでき、指で押しやすい。
##
##   var s := MobileSheet.new("メニュー")
##   s.add_button("保存", func() -> void: ...)   # 押すとシートを閉じてから呼ぶ
##   add_child(s)

signal closed

const WIDTH := 440.0
const ITEM_H := 48.0

var body: VBoxContainer
var title_label: Label


func _init(p_title: String) -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			close())
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = WIDTH
	panel.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL, 8, Vector4(14, 10, 14, 14)))
	center.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	panel.add_child(v)

	var head := HBoxContainer.new()
	v.add_child(head)
	title_label = Label.new()
	title_label.text = p_title
	title_label.add_theme_color_override("font_color", AppTheme.ACCENT)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.clip_text = true
	head.add_child(title_label)
	var x := Button.new()
	x.text = "✕"
	x.custom_minimum_size = Vector2(ITEM_H, 40)
	x.focus_mode = Control.FOCUS_NONE
	x.pressed.connect(close)
	head.add_child(x)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 0
	v.add_child(scroll)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 6)
	scroll.add_child(body)
	# 中身が多いときは画面に収まる高さでスクロールさせる
	body.resized.connect(func() -> void:
		var limit := maxf(120.0, get_viewport_rect().size.y - 140.0)
		scroll.custom_minimum_size.y = minf(body.get_combined_minimum_size().y, limit))


## 押すとシートを閉じてから p_action を呼ぶボタン
func add_button(p_text: String, p_action: Callable, p_disabled := false) -> Button:
	var b := Button.new()
	b.text = p_text
	b.custom_minimum_size.y = ITEM_H
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.disabled = p_disabled
	b.pressed.connect(func() -> void:
		close()
		p_action.call())
	body.add_child(b)
	return b


## 選ぶボタン（押すと閉じてから p_pick）と、その右の ▶ 試聴ボタン（閉じずに p_preview）の 1 行
func add_row(p_text: String, p_pick: Callable, p_preview: Callable) -> Button:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var b := Button.new()
	b.text = p_text
	b.custom_minimum_size.y = ITEM_H
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.pressed.connect(func() -> void:
		close()
		p_pick.call())
	row.add_child(b)
	var pv := Button.new()
	pv.text = "▶"
	pv.tooltip_text = "試聴"
	pv.custom_minimum_size = Vector2(ITEM_H + 8, ITEM_H)
	pv.focus_mode = Control.FOCUS_NONE
	pv.add_theme_color_override("font_color", AppTheme.PLAY)
	pv.pressed.connect(p_preview)
	row.add_child(pv)
	body.add_child(row)
	return b


func add_label(p_text: String) -> Label:
	var l := Label.new()
	l.text = p_text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	body.add_child(l)
	return l


func close() -> void:
	if is_queued_for_deletion():
		return
	closed.emit()
	queue_free()


## ボタンを探す（テスト用）
func find_button(p_text: String) -> Button:
	for c in body.find_children("*", "Button", true, false):
		if (c as Button).text == p_text:
			return c
	return null
