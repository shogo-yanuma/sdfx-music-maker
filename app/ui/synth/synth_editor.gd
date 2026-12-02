class_name SynthEditor
extends VBoxContainer
## 選択中のシンセのチャンネルの音色を編集する（下のタブ「シンセ」）。
## 見出し（オシレーター1・フィルターなど）ごとにつまみを並べる。上にプリセットと試聴ボタン。

var _title: Label
var _preset: MenuButton
var _body: Control # シンセの編集画面
var _empty: Control # 選択中のチャンネルがシンセでないときの案内
var _flow: HFlowContainer
var _controls := {} # param name -> ParamControl
var _shown_id := -1


func _ready() -> void:
	add_theme_constant_override("separation", 6)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	_title = Label.new()
	_title.add_theme_color_override("font_color", AppTheme.ACCENT)
	head.add_child(_title)
	_preset = MenuButton.new()
	_preset.text = "プリセット ▼"
	_preset.flat = false
	_preset.focus_mode = Control.FOCUS_NONE
	_preset.tooltip_text = "音色をまるごと入れ替える（元に戻すは Ctrl+Z）"
	var pm := _preset.get_popup()
	var names := SynthCatalog.preset_names()
	for i in names.size():
		pm.add_item(names[i], i)
	_hook_preview(pm)
	pm.id_pressed.connect(func(i: int) -> void:
		var ch := _channel()
		if ch:
			ProjectMgr.apply_synth_preset(ch, SynthCatalog.preset_names()[i])
			AudioEngine.preview_channel(ch, 60, ProjectMgr.project.ppq))
	head.add_child(_preset)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(16, 0)
	head.add_child(spacer)
	var listen := Label.new()
	listen.text = "試聴"
	listen.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	head.add_child(listen)
	for spec in [["C2", [36]], ["C3", [48]], ["C4", [60]], ["C5", [72]], ["和音", [60, 64, 67, 71]]]:
		var b := Button.new()
		b.text = spec[0]
		b.focus_mode = Control.FOCUS_NONE
		var keys: Array = spec[1]
		b.pressed.connect(func() -> void:
			var ch := _channel()
			if ch:
				for k in keys:
					AudioEngine.preview_channel(ch, k, ProjectMgr.project.ppq * 2))
		head.add_child(b)
	_body = head # 見出しの行も「シンセのとき」だけ見せる

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_flow = HFlowContainer.new()
	_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_flow.add_theme_constant_override("h_separation", 8)
	_flow.add_theme_constant_override("v_separation", 8)
	scroll.add_child(_flow)

	_empty = _build_empty()
	add_child(_empty)

	ProjectMgr.project_replaced.connect(_refresh)
	ProjectMgr.selected_channel_changed.connect(_refresh)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_CHANNELS:
			_refresh())
	_refresh()


func _build_empty() -> Control:
	var v := VBoxContainer.new()
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	var l := Label.new()
	l.text = "選択中のチャンネルはシンセではありません。\nシンセの音色は、チャンネルラックでシンセのチャンネルを選ぶとここで編集できます。"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	v.add_child(l)
	var add := MenuButton.new()
	add.text = "＋ シンセのチャンネルを追加 ▼"
	add.flat = false
	add.focus_mode = Control.FOCUS_NONE
	add.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var names := SynthCatalog.preset_names()
	for i in names.size():
		add.get_popup().add_item(names[i], i)
	_hook_preview(add.get_popup())
	add.get_popup().id_pressed.connect(func(i: int) -> void:
		var n: String = SynthCatalog.preset_names()[i]
		ProjectMgr.add_synth_channel(n if n != "初期化" else "Synth", n))
	v.add_child(add)
	return v


## プリセットの一覧（項目の id = プリセットの番号）で、マウスが乗った音色を試聴する
func _hook_preview(p_menu: PopupMenu) -> void:
	UiUtil.on_menu_hover(p_menu, func(i: int) -> void:
		if i >= 0:
			AudioEngine.preview_synth_preset_soon(SynthCatalog.preset_names()[i])
		else:
			AudioEngine.cancel_synth_preview())
	p_menu.popup_hide.connect(AudioEngine.cancel_synth_preview)


func _channel() -> ChannelData:
	var ch := ProjectMgr.selected_channel()
	return ch if ch and ch.is_synth() else null


func _refresh() -> void:
	var ch := _channel()
	_body.visible = ch != null
	_flow.get_parent().visible = ch != null
	_empty.visible = ch == null
	if ch == null:
		_shown_id = -1
		return
	_title.text = "シンセ: %s" % ch.name
	if ch.id != _shown_id or _controls.is_empty():
		_rebuild(ch)
		return
	for k in _controls:
		(_controls[k] as ParamControl).set_value_no_signal(ch.synth.get(k, 0.0))


func _rebuild(p_ch: ChannelData) -> void:
	for c in _flow.get_children():
		_flow.remove_child(c)
		c.queue_free()
	_controls.clear()
	_shown_id = p_ch.id
	for g in SynthCatalog.groups():
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL_HEADER, 4, Vector4(8, 6, 8, 8)))
		var v := VBoxContainer.new()
		panel.add_child(v)
		var t := Label.new()
		t.text = g
		t.add_theme_color_override("font_color", AppTheme.ACCENT)
		v.add_child(t)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		v.add_child(row)
		for pi in SynthCatalog.params():
			if pi.group != g:
				continue
			row.add_child(_make_param(pi))
		_flow.add_child(panel)


func _make_param(p_info: Dictionary) -> Control:
	var pname: String = p_info.name
	var ch := _channel()
	var pc := ParamControl.new(p_info, float(ch.synth.get(pname, p_info.default)))
	pc.previewed.connect(func(v: float) -> void:
		var c := _channel()
		if c:
			ProjectMgr.preview_synth_param(c, pname, v))
	pc.committed.connect(func(v: float, old: float) -> void:
		var c := _channel()
		if c:
			ProjectMgr.set_synth_param(c, pname, v, old))
	pc.context_requested.connect(func() -> void:
		var c := _channel()
		if c:
			AutomationUi.popup_menu(pc, AutomationTarget.synth(c.id, pname)))
	pc.tooltip_text = "右クリック: オートメーションを作る"
	_controls[pname] = pc
	return pc
