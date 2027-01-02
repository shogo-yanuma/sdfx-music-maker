class_name MobileSynthEditor
extends Control
## スマホ用のシンセの音作り（全画面）。「⋯ チャンネル → 音を作る」で開く。
##
## ┌ ◀ 戻る │ 音作り: Lead │ プリセット: Supersaw Lead ▼ ┐
## │ かんたん │ オシレーター1 │ 2 │ 3 │ フィルター │ EG │ LFO │ 全体 │（タブ）
## │ 明るさ  ━━━━━●──── 12.0 kHz [−][+]                         │
## │ ...（スライダーを縦に並べてスクロール）                        │
## │ [◀ oct] ▯▮▯▮▯▯▮▯▮▯▮▯ ▯▮▯▮▯▯▮▯▮▯▮▯ [oct ▶]（弾いて確かめる鍵盤） │
##
## つまみを動かしている間は preview_synth_param でその場の音に反映し、離したら set_synth_param で 1 回の Undo にする。
## 「かんたん」は、よく触るつまみをまとめたもの（1 本で複数のつまみを動かすものもある）。

signal closed

## かんたん: [名前, 動かすつまみ（n: 0..1 → {つまみ: 値}）, 今の位置（synth → 0..1）]
const EASY := [
	["明るさ", "cutoff"],
	["クセ", "resonance"],
	["立ち上がり", "amp_attack"],
	["余韻", "amp_release"],
	["厚み", "_thickness"], # ユニゾンの声の数とデチューン
	["揺れ", "lfo_cutoff"],
	["音量", "volume"],
]
const TABS := ["かんたん", "オシレーター1", "オシレーター2", "オシレーター3", "フィルター", "フィルター EG", "アンプ EG", "LFO", "全体"]

var channel: ChannelData
var tab := 0
var preset_button: Button
var title_label: Label
var tab_buttons: Array[Button] = []
var body: VBoxContainer
var keyboard: MobileKeyboard
var _sliders := {} ## つまみの名前 -> MobileSlider（"_thickness" も）
var _choices := {} ## つまみの名前 -> HFlowContainer（選ぶ種類のもの）
var _last_preset := ""


func _init(p_channel: ChannelData) -> void:
	channel = p_channel
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.BG))
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	margin.add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	v.add_child(head)
	head.add_child(_button("◀ 戻る", 90, close))
	title_label = Label.new()
	title_label.text = "音作り: " + channel.name
	title_label.add_theme_color_override("font_color", AppTheme.ACCENT)
	title_label.clip_text = true
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title_label)
	preset_button = _button("プリセット ▼", 200, open_presets)
	preset_button.clip_text = true
	head.add_child(preset_button)

	var tabs_scroll := ScrollContainer.new()
	tabs_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs_scroll.custom_minimum_size.y = 40
	v.add_child(tabs_scroll)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	tabs_scroll.add_child(tabs)
	var group := ButtonGroup.new()
	for i in TABS.size():
		var b := _button(TABS[i], 0, show_tab.bind(i))
		b.custom_minimum_size = Vector2(0, 38)
		b.toggle_mode = true
		b.button_group = group
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		tabs.add_child(b)
		tab_buttons.append(b)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 2)
	scroll.add_child(body)

	var kb_row := HBoxContainer.new()
	kb_row.add_theme_constant_override("separation", 4)
	v.add_child(kb_row)
	keyboard = MobileKeyboard.new()
	keyboard.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	keyboard.custom_minimum_size.y = 84
	kb_row.add_child(_button("◀\noct", 44, func() -> void: keyboard.set_octave_shift(-1)))
	kb_row.add_child(keyboard)
	kb_row.add_child(_button("oct\n▶", 44, func() -> void: keyboard.set_octave_shift(1)))

	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.select_channel(channel.id) # 鍵盤はこのチャンネルを鳴らす
	show_tab(0)


func _exit_tree() -> void:
	if ProjectMgr.project_changed.is_connected(_on_project_changed):
		ProjectMgr.project_changed.disconnect(_on_project_changed)


func close() -> void:
	if is_queued_for_deletion():
		return
	keyboard.release_all()
	closed.emit()
	queue_free()


func _button(p_text: String, p_w: float, p_action: Callable) -> Button:
	var b := Button.new()
	b.text = p_text
	b.custom_minimum_size = Vector2(p_w, 44)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(p_action)
	return b


# ------------------------------------------------------------
# タブ
# ------------------------------------------------------------

func show_tab(p_tab: int) -> void:
	tab = p_tab
	for i in tab_buttons.size():
		tab_buttons[i].set_pressed_no_signal(i == p_tab) # set_pressed_no_signal はグループのほかのボタンを戻さない
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()
	_sliders.clear()
	_choices.clear()
	if p_tab == 0:
		for e in EASY:
			_add_easy(e[0], e[1])
		var hint := Label.new()
		hint.text = "くわしくはタブで。下の鍵盤を弾きながら動かすと分かりやすいです（ダブルタップで初めの値に戻る）"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_font_size_override("font_size", 12)
		hint.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
		body.add_child(hint)
	else:
		for pi in SynthCatalog.params():
			if pi.group == TABS[p_tab]:
				_add_param(pi)
	_refresh_preset()


func _value(p_name: String) -> float:
	return float(channel.synth.get(p_name, SynthCatalog.param_info(p_name).get("default", 0.0)))


func _add_param(p_info: Dictionary) -> void:
	var pname: String = p_info.name
	var choices: PackedStringArray = p_info.get("choices", PackedStringArray())
	if not choices.is_empty():
		_add_choice(p_info, choices)
		return
	var s := MobileSlider.from_info(p_info, _value(pname))
	s.name = pname
	s.live.connect(func(v: float) -> void: ProjectMgr.preview_synth_param(channel, pname, v))
	s.committed.connect(func(old: float, v: float) -> void:
		ProjectMgr.set_synth_param(channel, pname, v, old)
		_refresh_preset()) # その場で反映済みの変更は通知が来ないので、ここで表示を直す
	body.add_child(s)
	_sliders[pname] = s


## 選ぶ種類のもの（波形・フィルターの種類など）はボタンを並べる
func _add_choice(p_info: Dictionary, p_choices: PackedStringArray) -> void:
	var pname: String = p_info.name
	var row := HBoxContainer.new()
	row.name = pname
	row.add_theme_constant_override("separation", 6)
	var l := Label.new()
	l.text = p_info.label
	l.custom_minimum_size.x = 92
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	row.add_child(flow)
	var group := ButtonGroup.new()
	for i in p_choices.size():
		var b := Button.new()
		b.text = p_choices[i]
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(56, 40)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		var v := float(p_info.min) + i
		b.pressed.connect(func() -> void: ProjectMgr.set_synth_param(channel, pname, v))
		flow.add_child(b)
	body.add_child(row)
	_choices[pname] = flow
	_sync_choice(pname)


func _sync_choice(p_name: String) -> void:
	var flow: HFlowContainer = _choices[p_name]
	var i := roundi(_value(p_name) - float(SynthCatalog.param_info(p_name).min))
	for j in flow.get_child_count():
		(flow.get_child(j) as Button).set_pressed_no_signal(j == i)


# ------------------------------------------------------------
# かんたん
# ------------------------------------------------------------

func _add_easy(p_label: String, p_param: String) -> void:
	if p_param == "_thickness":
		var s := MobileSlider.new(p_label, 0.0, 1.0, 0.0, 0.0, func(n: float) -> String: return "%d 声" % _thick_unison(n))
		s.name = "_thickness"
		s.value = thickness()
		s.live.connect(func(n: float) -> void:
			for k in _thick_values(n):
				ProjectMgr.preview_synth_param(channel, k, _thick_values(n)[k]))
		s.committed.connect(func(old: float, n: float) -> void:
			var before := channel.synth.duplicate()
			var after := channel.synth.duplicate()
			var o := _thick_values(old)
			for k in o:
				before[k] = o[k]
			var nw := _thick_values(n)
			for k in nw:
				after[k] = nw[k]
			ProjectMgr.update_channel(channel, {"synth": after}, "厚み (%s)" % channel.name, {"synth": before})
			_refresh_preset())
		body.add_child(s)
		_sliders["_thickness"] = s
		return
	var pi := SynthCatalog.param_info(p_param).duplicate()
	pi.label = p_label
	if p_param == "lfo_cutoff":
		pi.min = 0.0 # 揺れ: 周波数を上へ揺らす量だけにする（マイナスは「くわしく」で）
	_add_param(pi)


## 厚み 0..1 → 1 声（デチューンなし）〜 7 声（デチューン強め）。オシレーター 1 と 2 にかける
func _thick_values(p_n: float) -> Dictionary:
	var u := float(_thick_unison(p_n))
	var d := lerpf(0.1, 0.45, p_n)
	return {"osc1_unison": u, "osc1_detune": d, "osc2_unison": u, "osc2_detune": d}


func _thick_unison(p_n: float) -> int:
	return 1 + roundi(clampf(p_n, 0.0, 1.0) * 6.0)


## 今の厚み（オシレーター 1 の声の数から）
func thickness() -> float:
	return clampf((_value("osc1_unison") - 1.0) / 6.0, 0.0, 1.0)


# ------------------------------------------------------------
# プリセット
# ------------------------------------------------------------

func open_presets() -> MobileSheet:
	var s := MobileSheet.new("プリセット（▶ で試聴・名前で決める）")
	add_child(s)
	for name in SynthCatalog.preset_names():
		s.add_row(("● " if name == _last_preset else "") + name, apply_preset.bind(name), AudioEngine.preview_synth_preset.bind(name))
	return s


func apply_preset(p_name: String) -> void:
	ProjectMgr.apply_synth_preset(channel, p_name)
	_last_preset = p_name
	AudioEngine.preview_channel(channel, 60, ProjectMgr.project.ppq)


func _refresh_preset() -> void:
	# 今の音色と同じプリセットがあれば、その名前を出す（つまみを動かしたら「カスタム」）
	var cur := ""
	for name in SynthCatalog.preset_names():
		if SynthCatalog.preset_params(name) == SynthCatalog.sanitize(channel.synth):
			cur = name
			break
	preset_button.text = "プリセット: %s ▼" % (cur if cur != "" else "カスタム")


# ------------------------------------------------------------

## Undo・プリセットなどで音色が変わったら、表示を合わせる
func _on_project_changed(p_kind: StringName) -> void:
	if p_kind != ProjectMgr.KIND_CHANNELS:
		return
	if not ProjectMgr.project.channels.has(channel):
		close() # チャンネルが消えた
		return
	for k in _sliders:
		var s: MobileSlider = _sliders[k]
		s.sync(thickness() if k == "_thickness" else _value(k))
	for k in _choices:
		_sync_choice(k)
	_refresh_preset()
