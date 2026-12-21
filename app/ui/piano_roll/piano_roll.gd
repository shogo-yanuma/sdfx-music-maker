class_name PianoRoll
extends VBoxContainer
## ピアノロールのパネル。ツールバー（編集中のチャンネル・スナップ）＋ PianoRollView ＋ スクロールバー。

const SNAPS := [
	# [表示名, 1 拍に対する割合]（tick は PPQ から計算する）
	["1 小節", 0.0],
	["1 拍", 1.0],
	["1/2 拍", 0.5],
	["1/3 拍（3連）", 1.0 / 3.0],
	["1/4 拍（16分）", 0.25],
	["1/6 拍（3連16分）", 1.0 / 6.0],
	["1/8 拍（32分）", 0.125],
	["なし", -1.0],
]
const DEFAULT_SNAP := 4

var view: PianoRollView
var _channel_pick: OptionButton ## 編集するチャンネル（選ぶと切り替わる）
var _icons := {} # 色 -> 一覧の色の四角
var _snap: OptionButton
var _tool_draw: Button
var _tool_select: Button
var _edit_buttons := {} # 名前 -> Button
var _loop_button: Button
var _arp_button: Button
var _arp_row: HBoxContainer
var _arp_on: CheckBox
var _arp_mode: OptionButton
var _arp_rate: OptionButton
var _arp_gate: HSlider
var _arp_gate_label: Label
var _arp_oct: OptionButton
var _arp_gate_old := -1.0
var _layer_button: Button ## 重ねて鳴らすチャンネルを選ぶ（押すと一覧のメニュー）
var _layer_menu: PopupMenu
var _loop_clear: Button
var _hscroll: HScrollBar
var _vscroll: VScrollBar
var _syncing := false


func _ready() -> void:
	add_theme_constant_override("separation", 4)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	add_child(bar)
	_channel_pick = OptionButton.new()
	_channel_pick.focus_mode = Control.FOCUS_NONE
	_channel_pick.fit_to_longest_item = false
	_channel_pick.clip_text = true
	_channel_pick.custom_minimum_size = Vector2(200, 0)
	_channel_pick.tooltip_text = "編集するチャンネル。選ぶと、そのチャンネルのノートに切り替わる\n♪ … このパターンにノートがあるチャンネル"
	_channel_pick.item_selected.connect(func(i: int) -> void:
		ProjectMgr.select_channel(_channel_pick.get_item_id(i)))
	bar.add_child(_channel_pick)

	var snap_label := Label.new()
	snap_label.text = "スナップ"
	snap_label.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	bar.add_child(snap_label)
	_snap = OptionButton.new()
	_snap.focus_mode = Control.FOCUS_NONE
	for i in SNAPS.size():
		_snap.add_item(SNAPS[i][0], i)
	_snap.select(DEFAULT_SNAP)
	_snap.item_selected.connect(func(_i: int) -> void: _apply_snap())
	bar.add_child(_snap)

	bar.add_child(VSeparator.new())
	var tools := ButtonGroup.new()
	_tool_draw = _make_button("✏ 描く", "描く (P): 空いた所をクリックしてノートを置く。ノートはドラッグで移動、右端で長さ\n空いた所を長押しすると、その場だけ範囲選択になる")
	_tool_select = _make_button("⬚ 選択", "選択 (B): 空いた所をドラッグして範囲選択（Shift で追加）。選んだノートはまとめてドラッグで移動")
	for b in [_tool_draw, _tool_select]:
		b.toggle_mode = true
		b.button_group = tools
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		b.add_theme_color_override("font_hover_pressed_color", AppTheme.ACCENT)
		bar.add_child(b)
	_tool_draw.pressed.connect(func() -> void: view.set_tool(PianoRollView.Tool.DRAW))
	_tool_select.pressed.connect(func() -> void: view.set_tool(PianoRollView.Tool.SELECT))

	bar.add_child(VSeparator.new())
	for spec in [
		["cut", "切り取り", "選択中のノートを切り取る (Ctrl+X)"],
		["copy", "コピー", "選択中のノートをコピー (Ctrl+C)"],
		["paste", "貼り付け", "コピーしたノートを貼り付ける (Ctrl+V)。\nボタンでは続きの位置に、Ctrl+V ではマウスの位置に貼る。\n別のパターン・チャンネルにも貼れる"],
		["duplicate", "複製", "選択中のノートをすぐ後ろに複製 (Ctrl+D)"],
		["delete", "削除", "選択中のノートを削除 (Delete)"],
		["reverse", "↺ 逆再生", "選択中のノートを逆再生に切り替える (R)。サンプル・チョップの断片で、同じ断片を順再生と逆再生で使い分けられる\n（断片がもともと逆再生なら、順方向に戻る）"],
		["all", "全選択", "このチャンネルのノートをすべて選ぶ (Ctrl+A)"],
	]:
		var b := _make_button(spec[1], spec[2])
		_edit_buttons[spec[0]] = b
		bar.add_child(b)

	bar.add_child(VSeparator.new())
	_loop_button = _make_button("⟳ 選択をループ", "選択中のノートがある区間を、PAT の再生で繰り返す（拍の単位）。\n上のルーラーをドラッグしても区間を決められる")
	_loop_clear = _make_button("ループ解除", "区間のループをやめて、パターン全体を繰り返す（ルーラーの右クリックでも）")
	bar.add_child(_loop_button)
	bar.add_child(_loop_clear)

	bar.add_child(VSeparator.new())
	_arp_button = _make_button("♫ アルペジオ", "アルペジエーターの設定を出す / しまう。\nオンにすると、このチャンネルで押さえた和音（ピアノロールのノート・鍵盤の演奏）を、拍の刻みで 1 音ずつ鳴らす")
	_arp_button.toggle_mode = true
	_arp_button.toggled.connect(func(on: bool) -> void: _arp_row.visible = on)
	bar.add_child(_arp_button)
	_layer_button = _make_button("⧉ 重ねる", "このチャンネルに、別のチャンネルの音を重ねる（ピアノにシンセを足す など）。\n" +
		"このチャンネルのノートや鍵盤の演奏で、選んだチャンネルも同じ音を鳴らす。\n" +
		"音量・パン・ミキサーのトラック・アルペジエーターは、重ねたチャンネルのものが使われる（ミュートするとその音だけ消える）")
	_layer_menu = PopupMenu.new()
	_layer_menu.hide_on_checkable_item_selection = false # 続けて何個でも選べる
	_layer_menu.id_pressed.connect(toggle_layer)
	_layer_button.add_child(_layer_menu)
	_layer_button.pressed.connect(func() -> void:
		_fill_layer_menu()
		UiUtil.popup_at_mouse(_layer_menu, _layer_button))
	bar.add_child(_layer_button)

	var hint := Label.new()
	hint.text = "右: 削除  Shift+ドラッグ: 複製  Ctrl+ドラッグ: 範囲選択  ↑↓: 移調  ←→: ずらす  Alt+クリック: 和音を試聴  Ctrl+ホイール: ズーム"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	hint.clip_text = true
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(hint)

	add_child(_build_arp_row())

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 0)
	add_child(body)
	view = PianoRollView.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(view)
	_vscroll = VScrollBar.new()
	body.add_child(_vscroll)
	_hscroll = HScrollBar.new()
	add_child(_hscroll)

	_edit_buttons.cut.pressed.connect(view.cut_selection)
	_edit_buttons.copy.pressed.connect(view.copy_selection)
	_edit_buttons.paste.pressed.connect(func() -> void: view.paste())
	_edit_buttons.duplicate.pressed.connect(view.duplicate_selection)
	_edit_buttons.delete.pressed.connect(view.delete_selection)
	_edit_buttons.reverse.pressed.connect(view.toggle_reverse_selection)
	_edit_buttons.all.pressed.connect(view.select_all)
	_loop_button.pressed.connect(view.loop_selection)
	_loop_clear.pressed.connect(view.clear_loop)
	view.tool_changed.connect(func(_t: int) -> void: _refresh_tools())
	view.selection_changed.connect(_refresh_tools)
	view.view_changed.connect(_sync_scrollbars)
	view.view_changed.connect(func() -> void: _loop_clear.disabled = not view.has_loop())
	_hscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(v, view.scroll_y))
	_vscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(view.scroll_x, v))

	ProjectMgr.selected_channel_changed.connect(_refresh_header)
	ProjectMgr.project_replaced.connect(_refresh_header)
	ProjectMgr.current_pattern_changed.connect(_refresh_header)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_CHANNELS or k == ProjectMgr.KIND_NOTES or k == ProjectMgr.KIND_PATTERNS:
			_refresh_header())
	_apply_snap()
	view.last_length = maxi(view.snap_ticks, ProjectMgr.project.ticks_per_step()) # 以後は最後にさわったノートの長さ
	_refresh_header()
	_refresh_tools()


## アルペジエーターの設定の行（「♫ アルペジオ」で出す）
func _build_arp_row() -> Control:
	_arp_row = HBoxContainer.new()
	_arp_row.add_theme_constant_override("separation", 8)
	_arp_row.visible = false
	_arp_on = CheckBox.new()
	_arp_on.text = "アルペジエーター"
	_arp_on.focus_mode = Control.FOCUS_NONE
	_arp_on.tooltip_text = "オン: このチャンネルで押さえた和音を 1 音ずつ鳴らす（ノートは書き換えない。鍵盤で弾いても効く）"
	_arp_on.toggled.connect(func(on: bool) -> void: _set_arp({"arp_on": on}, "アルペジエーター" if on else "アルペジエーターをやめる"))
	_arp_row.add_child(_arp_on)
	_arp_mode = _arp_option("並び", ChannelData.ARP_MODES, "鳴らす順番。「和音で刻む」は、押さえた音を全部まとめて刻む", "arp_mode")
	var rates := ChannelData.ARP_RATES.map(func(r: Array) -> String: return r[0])
	_arp_rate = _arp_option("速さ", rates, "1 音ずつ進む間隔（曲のテンポに合わせる）", "arp_rate")
	var gl := Label.new()
	gl.text = "長さ"
	gl.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_arp_row.add_child(gl)
	_arp_gate = HSlider.new()
	_arp_gate.min_value = 0.05
	_arp_gate.max_value = 1.0
	_arp_gate.step = 0.05
	_arp_gate.custom_minimum_size = Vector2(110, 0)
	_arp_gate.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_arp_gate.focus_mode = Control.FOCUS_NONE
	_arp_gate.tooltip_text = "1 音の長さ（短いとスタッカート、100% で次の音までつながる）"
	_arp_gate.value_changed.connect(func(v: float) -> void:
		_arp_gate_label.text = "%d%%" % roundi(v * 100.0)
		var ch := ProjectMgr.selected_channel()
		if ch == null:
			return
		if _arp_gate_old >= 0.0: # ドラッグ中は反映だけして、離したときに 1 回の Undo にする
			ProjectMgr.preview_channel_values(ch, {"arp_gate": v})
		else: # クリックやホイールで動かした
			ProjectMgr.update_channel(ch, {"arp_gate": v}, "アルペジオの長さ"))
	_arp_gate.drag_started.connect(func() -> void:
		var ch := ProjectMgr.selected_channel()
		_arp_gate_old = ch.arp_gate if ch else -1.0)
	_arp_gate.drag_ended.connect(func(_changed: bool) -> void:
		var ch := ProjectMgr.selected_channel()
		if ch and _arp_gate_old >= 0.0:
			ProjectMgr.update_channel(ch, {"arp_gate": _arp_gate.value}, "アルペジオの長さ", {"arp_gate": _arp_gate_old})
		_arp_gate_old = -1.0)
	_arp_row.add_child(_arp_gate)
	_arp_gate_label = Label.new()
	_arp_gate_label.custom_minimum_size = Vector2(40, 0)
	_arp_row.add_child(_arp_gate_label)
	_arp_oct = _arp_option("オクターブ", ["1", "2", "3", "4"], "押さえた音を何オクターブ上まで広げて鳴らすか", "arp_octaves", 1)
	return _arp_row


func _arp_option(p_label: String, p_items: Array, p_tip: String, p_key: String, p_base := 0) -> OptionButton:
	var l := Label.new()
	l.text = p_label
	l.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_arp_row.add_child(l)
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.tooltip_text = p_tip
	for it in p_items:
		o.add_item(it)
	o.item_selected.connect(func(i: int) -> void: _set_arp({p_key: i + p_base}, "アルペジオの" + p_label))
	_arp_row.add_child(o)
	return o


func _set_arp(p_values: Dictionary, p_name: String) -> void:
	var ch := ProjectMgr.selected_channel()
	if ch:
		ProjectMgr.update_channel(ch, p_values, p_name)


func _refresh_arp() -> void:
	var ch := ProjectMgr.selected_channel()
	_arp_button.add_theme_color_override("font_color", AppTheme.ACCENT if ch and ch.arp_on else AppTheme.TEXT)
	_arp_button.text = "♫ アルペジオ: オン" if ch and ch.arp_on else "♫ アルペジオ"
	for c in [_arp_on, _arp_mode, _arp_rate, _arp_gate, _arp_oct]:
		c.set("disabled", ch == null)
	if ch == null:
		return
	_arp_on.set_pressed_no_signal(ch.arp_on)
	_arp_mode.select(ch.arp_mode)
	_arp_rate.select(ch.arp_rate)
	_arp_gate.set_value_no_signal(ch.arp_gate)
	_arp_gate_label.text = "%d%%" % roundi(ch.arp_gate * 100.0)
	_arp_oct.select(ch.arp_octaves - 1)
	for c in [_arp_mode, _arp_rate, _arp_oct]:
		c.disabled = not ch.arp_on
	_arp_gate.editable = ch.arp_on


## 重ねるチャンネルの一覧（今のチャンネル以外。チェックが付いているものを重ねる）
func _fill_layer_menu() -> void:
	_layer_menu.clear()
	var ch := ProjectMgr.selected_channel()
	if ch == null:
		return
	for c in ProjectMgr.project.channels:
		if c == ch:
			continue
		_layer_menu.add_icon_check_item(_icon(c.color), c.name + ("（ミュート中）" if c.muted else ""), c.id)
		_layer_menu.set_item_checked(_layer_menu.item_count - 1, ch.layers.has(c.id))
	if _layer_menu.item_count == 0:
		_layer_menu.add_item("（重ねられるチャンネルがありません）")
		_layer_menu.set_item_disabled(0, true)


## 選んでいるチャンネルに、p_id のチャンネルを重ねる / 外す
func toggle_layer(p_id: int) -> void:
	var ch := ProjectMgr.selected_channel()
	var other := ProjectMgr.project.find_channel(p_id)
	if ch == null or other == null or other == ch:
		return
	var layers := ch.layers.duplicate() # Undo の履歴と同じ配列を書き換えない
	if layers.has(p_id):
		layers.erase(p_id)
		ProjectMgr.update_channel(ch, {"layers": layers}, "重ねるのをやめる: " + other.name)
	else:
		layers.append(p_id)
		ProjectMgr.update_channel(ch, {"layers": layers}, "重ねる: " + other.name)
	if _layer_menu.visible:
		_fill_layer_menu()


func _refresh_layers() -> void:
	var ch := ProjectMgr.selected_channel()
	var names := []
	if ch:
		for c in ProjectMgr.project.layer_channels(ch):
			names.append(c.name)
	_layer_button.disabled = ch == null
	if names.size() > 2:
		names = [names[0], "ほか %d" % (names.size() - 1)]
	_layer_button.text = "⧉ 重ねる: " + " + ".join(names) if not names.is_empty() else "⧉ 重ねる"
	_layer_button.add_theme_color_override("font_color", AppTheme.ACCENT if not names.is_empty() else AppTheme.TEXT)


func _refresh_tools() -> void:
	_tool_draw.set_pressed_no_signal(view.tool == PianoRollView.Tool.DRAW)
	_tool_select.set_pressed_no_signal(view.tool == PianoRollView.Tool.SELECT)
	var has_sel := not view.selection.is_empty()
	for k in ["cut", "copy", "duplicate", "delete", "reverse"]:
		_edit_buttons[k].disabled = not has_sel
	_loop_button.disabled = not has_sel
	_loop_clear.disabled = not view.has_loop()
	_edit_buttons.paste.disabled = PianoRollView.clipboard.is_empty()


func _make_button(p_text: String, p_tooltip: String) -> Button:
	var b := Button.new()
	b.text = p_text
	b.tooltip_text = p_tooltip
	b.focus_mode = Control.FOCUS_NONE # ピアノロールのキー操作（Delete など）を奪わない
	return b


func _apply_snap() -> void:
	var ratio: float = SNAPS[_snap.selected][1]
	var p := ProjectMgr.project
	if ratio < 0.0:
		view.snap_ticks = 0
	elif ratio == 0.0:
		view.snap_ticks = p.ticks_per_bar()
	else:
		view.snap_ticks = maxi(1, roundi(p.ticks_per_beat() * ratio))


func _refresh_header() -> void:
	_refresh_arp()
	_refresh_layers()
	# チャンネルの一覧（色・名前と、今のパターンにノートがあれば ♪）
	var used := {}
	var pat := ProjectMgr.current_pattern()
	if pat:
		for n in pat.notes:
			used[n.channel_id] = true
	_channel_pick.clear()
	var sel := ProjectMgr.selected_channel()
	for c in ProjectMgr.project.channels:
		_channel_pick.add_icon_item(_icon(c.color), ("♪ " if used.has(c.id) else "    ") + c.name, c.id)
		if c == sel:
			_channel_pick.select(_channel_pick.item_count - 1)
	if sel == null:
		_channel_pick.select(-1)
		_channel_pick.text = "（チャンネル未選択）"


func _icon(p_color: Color) -> Texture2D:
	if not _icons.has(p_color):
		var img := Image.create(12, 12, false, Image.FORMAT_RGB8)
		img.fill(p_color)
		_icons[p_color] = ImageTexture.create_from_image(img)
	return _icons[p_color]


func _sync_scrollbars() -> void:
	_syncing = true
	var g := view.grid_rect()
	_hscroll.max_value = view.content_width()
	_hscroll.page = g.size.x
	_hscroll.value = view.scroll_x
	_vscroll.max_value = view.content_height()
	_vscroll.page = g.size.y
	_vscroll.value = view.scroll_y
	_syncing = false
