class_name SynthEditor
extends VBoxContainer
## 選択中のシンセのチャンネルの音色を編集する（下のタブ「シンセ」）。
## 見出し（オシレーター1・フィルターなど）ごとにつまみを並べる。上にプリセットと試聴ボタン。

var _title: Label
var _preset: MenuButton
var _body: Control # シンセの編集画面
var _empty: Control # 選択中のチャンネルがシンセでないときの案内
const OSC_GROUP := "オシレーター"
const TIPS := {
	"pan": "このオシレーターを左右どちらから鳴らすか（ユニゾンの広がりは「全体」のステレオ幅）",
	"phase": "鳴り始めの波の位置。「全体」の位相を「そろえる」にしたときに効く。\n同じ高さで重ねたオシレーターを 180° ずらすと打ち消し合い、少しずらすと音色が変わる",
	"mode": "ふつう: 1・2 と一緒に鳴る\n1・2 を揺らす（AM）: 3 の音は出さず、3 の波で 1・2 の音量を揺らす（深さは 3 の音量）。\n3 を低くするとトレモロ、1・2 に近い高さにすると金属的な響きになる",
	"phase_mode": "ばらばら: 鳴らすたびに波の位置が変わる（ユニゾンが太くなる）\nそろえる: 毎回同じ位置から鳴る（アタックがそろう。オシレーターの「位相」が効く）",
}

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
	var groups := SynthCatalog.groups()
	var osc_groups := Array(groups).filter(func(g: String) -> bool: return g.begins_with(OSC_GROUP))
	if not osc_groups.is_empty():
		_flow.add_child(_build_osc_table(osc_groups))
	for g in groups:
		if osc_groups.has(g):
			continue
		var panel := _panel(g)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		panel.get_child(0).add_child(row)
		for pi in SynthCatalog.params():
			if pi.group == g:
				row.add_child(_make_param(pi))
		_flow.add_child(panel)


func _panel(p_title: String) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL_HEADER, 4, Vector4(8, 6, 8, 8)))
	var v := VBoxContainer.new()
	panel.add_child(v)
	var t := Label.new()
	t.text = p_title
	t.add_theme_color_override("font_color", AppTheme.ACCENT)
	v.add_child(t)
	return panel


## オシレーター 1〜3 を 1 つの表にする（3xOsc のように、同じつまみが縦にそろう）。つまみの名前は 1 段目だけに出す
func _build_osc_table(p_groups: Array) -> Control:
	var panel := _panel("オシレーター")
	var grid := GridContainer.new()
	grid.add_theme_constant_override("h_separation", 2)
	grid.add_theme_constant_override("v_separation", 2)
	var width := 0
	for g in p_groups:
		width = maxi(width, SynthCatalog.params().filter(func(pi: Dictionary) -> bool: return pi.group == g).size())
	grid.columns = width + 1
	panel.get_child(0).add_child(grid)
	for r in p_groups.size():
		var label := Label.new()
		label.text = (p_groups[r] as String).trim_prefix(OSC_GROUP)
		label.add_theme_color_override("font_color", AppTheme.ACCENT)
		label.custom_minimum_size = Vector2(16, 0)
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER if r > 0 else VERTICAL_ALIGNMENT_BOTTOM
		grid.add_child(label)
		var cells := 0
		for pi in SynthCatalog.params():
			if pi.group != p_groups[r]:
				continue
			var pc := _make_param(pi)
			pc.custom_minimum_size.x = 62
			var suffix: String = (pi.name as String).substr(5) # "osc2_pan" → "pan"
			if r > 0 and SynthCatalog.param_info(p_groups[0].replace(OSC_GROUP, "osc") + "_" + suffix).size() > 0:
				pc.get_child(0).visible = false # 1 段目と同じつまみの名前は出さない
			grid.add_child(pc)
			cells += 1
		for i in width - cells:
			grid.add_child(Control.new())
	return panel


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
	pc.set_automation(AutomationTarget.synth(ch.id, pname))
	var tip: String = TIPS.get(pname.trim_prefix("osc1_").trim_prefix("osc2_").trim_prefix("osc3_"), "")
	if not tip.is_empty():
		pc.tooltip_text = tip + "\n" + pc.tooltip_text
	_controls[pname] = pc
	return pc
