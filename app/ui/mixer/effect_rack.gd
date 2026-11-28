class_name EffectRack
extends VBoxContainer
## 選択中のミキサートラックに挿したエフェクトの一覧（FL Studio のミキサー右側のスロット）。
## エフェクトごとに有効/無効・並べ替え・削除と、パラメータのつまみを並べる。

var _title: Label
var _routed: Label
var _list: VBoxContainer
var _add: MenuButton
var _structure := [] # 今表示している [トラック番号, エフェクト id...]。変わったら作り直す
var _widgets := {} # effect id -> { param name -> Knob | OptionButton, "_value:" + name -> Label, "_enabled" -> CheckBox }


func _ready() -> void:
	custom_minimum_size = Vector2(380, 0)
	add_theme_constant_override("separation", 6)

	_title = Label.new()
	_title.add_theme_color_override("font_color", AppTheme.ACCENT)
	_title.clip_text = true
	add_child(_title)
	_routed = Label.new()
	_routed.add_theme_font_size_override("font_size", 12)
	_routed.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_routed.clip_text = true
	add_child(_routed)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_list)

	_add = MenuButton.new()
	_add.text = "+ エフェクトを追加"
	_add.flat = false
	_add.focus_mode = Control.FOCUS_NONE
	var pm := _add.get_popup()
	var types := EffectCatalog.types()
	for i in types.size():
		pm.add_item(types[i].label, i)
	pm.id_pressed.connect(func(i: int) -> void:
		ProjectMgr.add_effect(ProjectMgr.selected_mixer_track, EffectCatalog.types()[i].type))
	add_child(_add)

	ProjectMgr.project_replaced.connect(_rebuild)
	ProjectMgr.selected_mixer_track_changed.connect(_rebuild)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_MIXER or k == ProjectMgr.KIND_CHANNELS:
			_refresh())
	_rebuild()


func _track_index() -> int:
	return ProjectMgr.selected_mixer_track


func _current_structure() -> Array:
	var s := [_track_index()]
	for e in ProjectMgr.project.mixer_track(_track_index()).effects:
		s.append(e.id)
	return s


func _refresh() -> void:
	if _current_structure() != _structure:
		_rebuild()
		return
	_update_header()
	for e in ProjectMgr.project.mixer_track(_track_index()).effects:
		var w: Dictionary = _widgets.get(e.id, {})
		if w.is_empty():
			continue
		(w["_enabled"] as CheckBox).set_pressed_no_signal(e.enabled)
		for pi in EffectCatalog.info(e.type).params:
			var v: float = e.params.get(pi.name, pi.default)
			var ctl = w.get(pi.name)
			if ctl is Knob:
				ctl.set_value_no_signal(EffectCatalog.value_to_norm(pi, v))
			elif ctl is OptionButton:
				ctl.select(clampi(roundi(v - float(pi.min)), 0, ctl.item_count - 1))
			(w["_value:" + pi.name] as Label).text = EffectCatalog.format_value(pi, v)


func _update_header() -> void:
	var i := _track_index()
	var t := ProjectMgr.project.mixer_track(i)
	_title.text = "%s  %s" % ["マスター" if i == 0 else "インサート %d" % i, "" if i == 0 else t.display_name(i)]
	var chans := []
	for c in ProjectMgr.project.channels_on_track(i):
		chans.append(c.name)
	if i == 0:
		_routed.text = "全トラックの音がここに集まります（直接送っているチャンネル: %s）" % ("、".join(chans) if not chans.is_empty() else "なし")
	else:
		_routed.text = "送っているチャンネル: %s" % ("、".join(chans) if not chans.is_empty() else "なし（チャンネルラックのトラック番号で割り当て）")
	_add.disabled = t.effects.size() >= ProjectMgr.MAX_EFFECTS


func _rebuild() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_widgets.clear()
	_structure = _current_structure()
	_update_header()
	var t := ProjectMgr.project.mixer_track(_track_index())
	if t.effects.is_empty():
		var hint := Label.new()
		hint.text = "エフェクトはまだありません。\n下の「+ エフェクトを追加」から挿せます（上から順にかかります）。"
		hint.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
		_list.add_child(hint)
	for slot in t.effects.size():
		_list.add_child(_make_slot(t.effects[slot], slot, t.effects.size()))
	_refresh()


func _make_slot(p_effect: EffectData, p_slot: int, p_count: int) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL_HEADER, 4, Vector4(8, 6, 8, 8)))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	panel.add_child(v)
	var w := {}
	_widgets[p_effect.id] = w

	var head := HBoxContainer.new()
	v.add_child(head)
	var en := CheckBox.new()
	en.focus_mode = Control.FOCUS_NONE
	en.tooltip_text = "有効 / 無効（無効にすると素通し）"
	en.toggled.connect(func(on: bool) -> void: ProjectMgr.set_effect_enabled(p_effect, on))
	head.add_child(en)
	w["_enabled"] = en
	var name_label := Label.new()
	name_label.text = "%d. %s" % [p_slot + 1, EffectCatalog.label(p_effect.type)]
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	var track := _track_index()
	for spec in [["▲", -1, "上へ（先にかける）", p_slot > 0], ["▼", 1, "下へ（後でかける）", p_slot < p_count - 1]]:
		var b := Button.new()
		b.text = spec[0]
		b.tooltip_text = spec[2]
		b.disabled = not spec[3]
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(ProjectMgr.move_effect.bind(track, p_effect, spec[1]))
		head.add_child(b)
	var del := Button.new()
	del.text = "×"
	del.tooltip_text = "外す"
	del.focus_mode = Control.FOCUS_NONE
	del.pressed.connect(ProjectMgr.remove_effect.bind(track, p_effect))
	head.add_child(del)

	var grid := HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	v.add_child(grid)
	for pi in EffectCatalog.info(p_effect.type).params:
		grid.add_child(_make_param(p_effect, pi, w))
	return panel


func _make_param(p_effect: EffectData, p_info: Dictionary, r_widgets: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(76, 0)
	box.add_theme_constant_override("separation", 1)
	var title := Label.new()
	title.text = p_info.label
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 11)
	title.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	box.add_child(title)
	var value_label := Label.new()
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value_label.add_theme_font_size_override("font_size", 11)
	var pname: String = p_info.name

	var choices: PackedStringArray = p_info.get("choices", PackedStringArray())
	if not choices.is_empty():
		var ob := OptionButton.new()
		ob.focus_mode = Control.FOCUS_NONE
		ob.add_theme_font_size_override("font_size", 12)
		for i in choices.size():
			ob.add_item(choices[i], i)
		ob.item_selected.connect(func(i: int) -> void:
			ProjectMgr.set_effect_param(p_effect, pname, float(p_info.min) + i))
		box.add_child(ob)
		r_widgets[pname] = ob
	else:
		var k := Knob.new(p_info.label, 0.0, 1.0, EffectCatalog.value_to_norm(p_info, p_info.default))
		k.custom_minimum_size = Vector2(36, 36)
		k.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		k.format_value = func(n: float) -> String:
			return EffectCatalog.format_value(p_info, EffectCatalog.norm_to_value(p_info, n))
		k.value_changed.connect(func(n: float) -> void:
			var val := EffectCatalog.norm_to_value(p_info, n)
			value_label.text = EffectCatalog.format_value(p_info, val)
			ProjectMgr.preview_effect_param(p_effect, pname, val))
		k.edit_committed.connect(func(old_n: float, new_n: float) -> void:
			ProjectMgr.set_effect_param(p_effect, pname,
				EffectCatalog.norm_to_value(p_info, new_n), EffectCatalog.norm_to_value(p_info, old_n)))
		box.add_child(k)
		r_widgets[pname] = k
	box.add_child(value_label)
	r_widgets["_value:" + pname] = value_label
	return box
