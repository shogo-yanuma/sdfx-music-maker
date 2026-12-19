class_name EffectRack
extends VBoxContainer
## 選択中のミキサートラックに挿したエフェクトの一覧（FL Studio のミキサー右側のスロット）。
## エフェクトごとに有効/無効・並べ替え・削除と、パラメータのつまみを並べる。

## トラックを選ぶパラメータ（一覧に、番号だけでなくトラックの名前も出す）
const TRACK_PARAMS := {"compressor": "sidechain", "vocoder": "voice"}
const TIPS := {
	"vocoder": {
		"voice": "言葉を担当する声のトラック。そのトラックのエフェクトや音量を通る前の音を使う",
		"bands": "少ないほどレトロなロボット声、多いほど言葉がはっきりする",
		"formant": "上げると子どものような声、下げると太く大きな人の声（音程は変わらない）",
		"response": "短いほど言葉がはっきりし、長いほどなめらかに溶ける",
		"consonant": "「さ」「た」などの子音を足して、言葉を聞き取りやすくする",
		"gate": "声がこの大きさより小さい間は鳴らさない（マイクの雑音よけ）。言葉の終わりが切れるときは下げる",
		"dry": "元の声をそのまま混ぜる量",
	},
}

var _title: Label
var _routed: Label
var _list: VBoxContainer
var _add: MenuButton
var _copy_all: Button
var _paste: Button
var _structure := [] # 今表示している [トラック番号, エフェクト id...]。変わったら作り直す
var _widgets := {} # effect id -> { param name -> ParamControl, "_enabled" -> CheckBox }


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
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 6)
	add_child(bottom)
	_add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(_add)
	_copy_all = Button.new()
	_copy_all.text = "すべてコピー"
	_copy_all.tooltip_text = "このトラックのエフェクトを、並び順と設定ごとすべてコピー"
	_copy_all.focus_mode = Control.FOCUS_NONE
	_copy_all.pressed.connect(func() -> void:
		ProjectMgr.copy_effects(ProjectMgr.project.mixer_track(_track_index()).effects))
	bottom.add_child(_copy_all)
	_paste = Button.new()
	_paste.focus_mode = Control.FOCUS_NONE
	_paste.pressed.connect(func() -> void: ProjectMgr.paste_effects(_track_index()))
	bottom.add_child(_paste)
	ProjectMgr.effect_clipboard_changed.connect(_update_header)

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
			(w[pi.name] as ParamControl).set_value_no_signal(e.params.get(pi.name, pi.default))
		if TRACK_PARAMS.has(e.type):
			_refresh_track_names(w[TRACK_PARAMS[e.type]])
		if e.type == "vocoder":
			_refresh_vocoder(e, w)


## 選択肢のトラック番号に、使っているトラックなら名前を添える
func _refresh_track_names(p_control: ParamControl) -> void:
	var opt := p_control.get_option()
	for i in opt.item_count:
		var track := i + int(p_control.info.min)
		if track > 0:
			opt.set_item_text(i, _track_name(track))


func _track_name(p_track: int) -> String:
	var t := ProjectMgr.project.mixer_track(p_track)
	if not t.has_default_name(p_track):
		return "%d %s" % [p_track, t.name]
	var chans := ProjectMgr.project.channels_on_track(p_track)
	return "%d %s" % [p_track, chans[0].name] if not chans.is_empty() else str(p_track)


## ボコーダーの下の案内と「元の声を消す」
func _refresh_vocoder(p_effect: EffectData, p_widgets: Dictionary) -> void:
	var track := roundi(float(p_effect.params.get("voice", 0.0)))
	var hint: Label = p_widgets["_hint"]
	var button: Button = p_widgets["_mute"]
	button.visible = track > 0
	if track <= 0:
		hint.text = "「声のトラック」で、声のチャンネルを送っているトラックを選んでください"
		return
	var muted := ProjectMgr.project.mixer_track(track).muted
	button.text = "元の声も鳴らす" if muted else "元の声を消す"
	if ProjectMgr.project.channels_on_track(track).is_empty():
		hint.text = "トラック %d に送っているチャンネルがありません" % track
	else:
		hint.text = "声が鳴っている間だけ、シンセが歌います" if muted else "今は、元の声も一緒に鳴っています"


func _make_vocoder_hint(p_effect: EffectData, r_widgets: Dictionary) -> Control:
	var row := HBoxContainer.new()
	var hint := Label.new()
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(hint)
	var mute := Button.new()
	mute.focus_mode = Control.FOCUS_NONE
	mute.tooltip_text = "声のトラックのミュートを切り替える（ミュートしても、ボコーダーには届く）"
	mute.pressed.connect(func() -> void:
		var track := roundi(float(p_effect.params.get("voice", 0.0)))
		if track > 0:
			ProjectMgr.set_mixer_muted(track, not ProjectMgr.project.mixer_track(track).muted))
	row.add_child(mute)
	r_widgets["_hint"] = hint
	r_widgets["_mute"] = mute
	return row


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
	_copy_all.disabled = t.effects.is_empty()
	var clip := ProjectMgr.effect_clipboard
	_paste.text = "貼り付け" if clip.is_empty() else ("貼り付け（%s）" % (EffectCatalog.label(clip[0].type) if clip.size() == 1 else "%d 個" % clip.size()))
	_paste.disabled = clip.is_empty() or t.effects.size() >= ProjectMgr.MAX_EFFECTS
	_paste.tooltip_text = "コピーしたエフェクトを、このトラックの最後に設定ごと貼る" if not clip.is_empty() else "エフェクトの ⧉ か「すべてコピー」でコピーすると貼れます"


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
	var copy := Button.new()
	copy.text = "⧉"
	copy.tooltip_text = "このエフェクトを設定ごとコピー（ほかのトラックで「貼り付け」）"
	copy.focus_mode = Control.FOCUS_NONE
	copy.pressed.connect(func() -> void: ProjectMgr.copy_effects([p_effect]))
	head.add_child(copy)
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
	if p_effect.type == "vocoder":
		v.add_child(_make_vocoder_hint(p_effect, w))
	return panel


func _make_param(p_effect: EffectData, p_info: Dictionary, r_widgets: Dictionary) -> Control:
	var pname: String = p_info.name
	var pc := ParamControl.new(p_info, float(p_effect.params.get(pname, p_info.default)))
	pc.previewed.connect(func(v: float) -> void: ProjectMgr.preview_effect_param(p_effect, pname, v))
	pc.committed.connect(func(v: float, old: float) -> void:
		ProjectMgr.set_effect_param(p_effect, pname, v, old)
		if TRACK_PARAMS.get(p_effect.type, "") == pname:
			_refresh()) # 選んだトラックに合わせて案内を変える
	pc.context_requested.connect(func() -> void: AutomationUi.popup_menu(pc, AutomationTarget.effect(p_effect.id, pname)))
	pc.set_automation(AutomationTarget.effect(p_effect.id, pname))
	pc.tooltip_text = "右クリック: オートメーションを作る"
	var tip: String = TIPS.get(p_effect.type, {}).get(pname, "")
	if not tip.is_empty():
		pc.tooltip_text = tip + "\n" + pc.tooltip_text
	if TRACK_PARAMS.get(p_effect.type, "") == pname: # 長い名前でも、つまみの並びを崩さない
		pc.get_option().fit_to_longest_item = false
		pc.get_option().clip_text = true
		pc.get_option().custom_minimum_size = Vector2(120, 0)
	r_widgets[pname] = pc
	return pc
