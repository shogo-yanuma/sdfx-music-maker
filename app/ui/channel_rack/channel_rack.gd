class_name ChannelRack
extends VBoxContainer
## チャンネルラック。
##   ヘッダ: パターン名・長さ（小節）・パターンメニュー
##   各行 : [ミュート LED][パン][音量][トラック][チャンネル名][選択ランプ][ステップ]
##   下部 : ステップの横スクロール・チャンネル追加ボタン
## 横にスクロールするのはステップだけ（左のチャンネル名などは残す。プレイリストと同じ）。全部の行が同じだけずれる
## ブラウザからのドロップ: チャンネル名の上ならサンプル差し替え、それ以外なら新しいチャンネル。

signal piano_roll_requested(channel: ChannelData)
signal mixer_requested(track: int)
signal synth_editor_requested(channel: ChannelData)
signal record_requested ## 「＋ チャンネルを追加」→「マイクで録音...」
signal sample_editor_requested(channel: ChannelData)
signal vocoder_requested(channel: ChannelData)
signal sound_packs_requested ## GM 音源を入れていないときに「GM 音源 ▶」から

enum ChannelMenu { PIANO_ROLL, SYNTH, SAMPLE_EDIT, VOCODER, MIXER, AUTO_VOLUME, AUTO_PITCH, ROUTE_FREE, PREVIEW, RENAME, SETTINGS, REPLACE_SAMPLE, DUPLICATE, MOVE_UP, MOVE_DOWN, DELETE, COLOR_BASE = 100 }
enum PatternMenu { RENAME, DUPLICATE, DELETE }

var _rows: VBoxContainer
var _pattern_label: Label
var _bars: SpinBox
var _channel_menu: PopupMenu
var _color_menu: PopupMenu
var _pattern_menu: MenuButton
var _settings_dialog: ChannelSettingsDialog
var _text_dialog: TextInputDialog
var _add_dialog: FileDialog
var _replace_dialog: FileDialog
var _menu_channel: ChannelData # 右クリックしたチャンネル
var _row_ids: Array[int] = [] # 今並んでいる行のチャンネル ID（並びが変わったら作り直す）
var _suppress := false
var _hscroll: HScrollBar ## ステップの横スクロール（全部の行で共有）
var _scroll: ScrollContainer ## 縦のスクロール（行の並び）
var _panning := false ## 中ボタンでドラッグして上下左右に動かしている


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	add_child(_build_header())

	var scroll := ScrollContainer.new()
	_scroll = scroll
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED # 横はステップだけを _hscroll で動かす
	add_child(scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 4)
	content.add_child(_rows)
	_hscroll = HScrollBar.new()
	_hscroll.name = "StepScroll"
	_hscroll.step = 1.0
	_hscroll.value_changed.connect(func(_v: float) -> void: _apply_step_scroll())
	content.add_child(_hscroll)
	resized.connect(_update_step_scroll.call_deferred)

	var add := MenuButton.new()
	add.name = "AddChannel"
	add.text = "＋ チャンネルを追加 ▼"
	add.flat = false
	add.tooltip_text = "サンプル（WAV）かシンセのチャンネルを追加（WAV はブラウザやエクスプローラーからドラッグしても追加できます）"
	add.focus_mode = Control.FOCUS_NONE
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var ap := add.get_popup()
	ap.add_item("サンプル（WAV ファイル）を選ぶ...", 0)
	ap.add_item("マイクで録音...", 1)
	GmMenu.attach(ap, "GM 音源（ピアノ・ギター・ドラムセットなど）", add_gm, sound_packs_requested.emit, Callable(), _preview_gm)
	ap.add_separator("シンセ")
	var presets := SynthCatalog.preset_names()
	for i in presets.size():
		ap.add_item("シンセ: %s" % presets[i], 100 + i)
	# 選んでいる間（マウスが乗った項目）のシンセを試聴する
	UiUtil.on_menu_hover(ap, func(id: int) -> void:
		if id >= 100 and id < GmMenu.ID_INSTALL:
			AudioEngine.preview_synth_preset_soon(SynthCatalog.preset_names()[id - 100])
		else:
			AudioEngine.cancel_synth_preview())
	ap.popup_hide.connect(AudioEngine.cancel_synth_preview)
	ap.id_pressed.connect(func(id: int) -> void:
		if id == 0:
			_add_dialog.popup_centered_ratio(0.6)
		elif id == 1:
			record_requested.emit()
		elif id >= 100 and id < GmMenu.ID_INSTALL:
			add_synth(SynthCatalog.preset_names()[id - 100]))
	content.add_child(add)

	_build_menus_and_dialogs()

	ProjectMgr.project_replaced.connect(_rebuild)
	ProjectMgr.current_pattern_changed.connect(_refresh_header)
	ProjectMgr.selected_channel_changed.connect(_refresh_channel_widgets)
	ProjectMgr.project_changed.connect(_on_project_changed)
	_rebuild()


# ------------------------------------------------------------
# 組み立て
# ------------------------------------------------------------

func _build_header() -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	_pattern_label = Label.new()
	_pattern_label.add_theme_color_override("font_color", AppTheme.ACCENT)
	h.add_child(_pattern_label)

	_pattern_menu = MenuButton.new()
	_pattern_menu.text = "▾"
	_pattern_menu.tooltip_text = "パターンの操作"
	_pattern_menu.flat = false
	var pm := _pattern_menu.get_popup()
	pm.add_item("名前の変更...", PatternMenu.RENAME)
	pm.add_item("複製", PatternMenu.DUPLICATE)
	pm.add_separator()
	pm.add_item("削除", PatternMenu.DELETE)
	pm.id_pressed.connect(_on_pattern_menu)
	h.add_child(_pattern_menu)

	var bars_label := Label.new()
	bars_label.text = "  長さ"
	bars_label.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	h.add_child(bars_label)
	_bars = SpinBox.new()
	_bars.min_value = 1
	_bars.max_value = 64
	_bars.suffix = "小節"
	_bars.tooltip_text = "パターンの長さ"
	_bars.value_changed.connect(func(v: float) -> void:
		if not _suppress and ProjectMgr.current_pattern():
			ProjectMgr.set_pattern_length(ProjectMgr.current_pattern(), int(v)))
	_bars.get_line_edit().text_submitted.connect(func(_t: String) -> void: _bars.get_line_edit().release_focus())
	h.add_child(_bars)
	var cut := CheckBox.new()
	cut.text = "長さで音を止める"
	cut.focus_mode = Control.FOCUS_NONE
	cut.tooltip_text = "オン: パターンの終わりで、鳴っている音を止める（PAT の繰り返しで前の音が残らない。ノートもパターンの終わりで切る）\nオフ: 最後まで鳴らす（ドラムの余韻などが次の頭に重なる）"
	cut.button_pressed = SequenceCompiler.cut_at_pattern_end()
	cut.toggled.connect(AudioEngine.set_cut_at_pattern_end)
	h.add_child(cut)

	var hint := Label.new()
	hint.text = "   左ドラッグ: 入力   右ドラッグ: 削除   Alt+ホイール: ベロシティ   LED 右クリック: ソロ"
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	hint.add_theme_font_size_override("font_size", 12)
	h.add_child(hint)
	return h


func _build_menus_and_dialogs() -> void:
	_channel_menu = PopupMenu.new()
	_channel_menu.add_item("ピアノロールで開く", ChannelMenu.PIANO_ROLL)
	_channel_menu.add_item("シンセを編集", ChannelMenu.SYNTH)
	_channel_menu.add_item("サンプルを編集（切り取り・逆再生・チョップ）", ChannelMenu.SAMPLE_EDIT)
	_channel_menu.add_item("この声でシンセに歌わせる（ボコーダー）", ChannelMenu.VOCODER)
	_channel_menu.add_item("ミキサーで表示", ChannelMenu.MIXER)
	_channel_menu.add_item("空いているミキサートラックへ送る (Ctrl+L)", ChannelMenu.ROUTE_FREE)
	_channel_menu.add_item("音量のオートメーションを作る", ChannelMenu.AUTO_VOLUME)
	_channel_menu.add_item("ピッチのオートメーションを作る", ChannelMenu.AUTO_PITCH)
	_channel_menu.add_item("試聴", ChannelMenu.PREVIEW)
	_channel_menu.add_separator()
	_channel_menu.add_item("名前の変更...", ChannelMenu.RENAME)
	_channel_menu.add_item("チャンネル設定...", ChannelMenu.SETTINGS)
	_channel_menu.add_item("サンプルを差し替え...", ChannelMenu.REPLACE_SAMPLE)
	GmMenu.attach(_channel_menu, "GM の楽器に変える", func(bank: int, program: int) -> void:
		if _menu_channel:
			ProjectMgr.set_gm_preset(_menu_channel, bank, program)
			AudioEngine.preview_channel(_menu_channel, GmCatalog.preview_key(bank, program), ProjectMgr.project.ppq),
		sound_packs_requested.emit,
		func() -> Array: return [_menu_channel.sf_bank, _menu_channel.sf_program] if _menu_channel and _menu_channel.is_soundfont() else [],
		_preview_gm)
	_color_menu = PopupMenu.new()
	_color_menu.name = "ColorMenu"
	for i in AppTheme.CHANNEL_COLORS.size():
		var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
		img.fill(AppTheme.CHANNEL_COLORS[i])
		_color_menu.add_icon_item(ImageTexture.create_from_image(img), "色 %d" % (i + 1), ChannelMenu.COLOR_BASE + i)
	_color_menu.id_pressed.connect(_on_channel_menu)
	_channel_menu.add_child(_color_menu)
	_channel_menu.add_submenu_node_item("色", _color_menu)
	_channel_menu.add_separator()
	_channel_menu.add_item("複製", ChannelMenu.DUPLICATE)
	_channel_menu.add_item("上へ移動", ChannelMenu.MOVE_UP)
	_channel_menu.add_item("下へ移動", ChannelMenu.MOVE_DOWN)
	_channel_menu.add_separator()
	_channel_menu.add_item("削除", ChannelMenu.DELETE)
	_channel_menu.id_pressed.connect(_on_channel_menu)
	add_child(_channel_menu)

	_settings_dialog = ChannelSettingsDialog.new()
	add_child(_settings_dialog)
	_text_dialog = TextInputDialog.new()
	add_child(_text_dialog)

	_add_dialog = _make_wav_dialog(true)
	_add_dialog.files_selected.connect(func(paths: PackedStringArray) -> void:
		for p in paths:
			add_channel_from_file(p))
	add_child(_add_dialog)

	_replace_dialog = _make_wav_dialog(false)
	_replace_dialog.file_selected.connect(func(p: String) -> void:
		if _menu_channel:
			replace_sample(_menu_channel, p))
	add_child(_replace_dialog)


func _make_wav_dialog(p_multi: bool) -> FileDialog:
	var d := FileDialog.new()
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.use_native_dialog = true
	d.file_mode = FileDialog.FILE_MODE_OPEN_FILES if p_multi else FileDialog.FILE_MODE_OPEN_FILE
	d.filters = PackedStringArray(["*.wav, *.flac ; WAV / FLAC"])
	return d


func _rebuild() -> void:
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	_row_ids.clear()
	for ch in ProjectMgr.project.channels:
		_rows.add_child(_make_row(ch))
		_row_ids.append(ch.id)
	_refresh_header()
	_update_step_scroll.call_deferred()


func _make_row(p_ch: ChannelData) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.set_meta("channel", p_ch)

	var led := Button.new()
	led.name = "Led"
	led.toggle_mode = true
	led.focus_mode = Control.FOCUS_NONE
	led.custom_minimum_size = Vector2(16, 34)
	led.tooltip_text = "クリック: ミュート / 右クリック: ソロ"
	led.toggled.connect(func(on: bool) -> void: ProjectMgr.set_channel_muted(p_ch, not on))
	led.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			ProjectMgr.set_channel_solo(p_ch, not p_ch.solo)
			led.accept_event())
	row.add_child(led)

	var pan := Knob.new("パン", -1.0, 1.0, 0.0, true)
	pan.name = "Pan"
	pan.format_value = func(v: float) -> String:
		return "C" if absf(v) < 0.005 else ("L%d" % roundi(-v * 100) if v < 0 else "R%d" % roundi(v * 100))
	_connect_knob(pan, p_ch, "pan", "パン")
	row.add_child(pan)

	var vol := Knob.new("音量", 0.0, 1.25, 0.8)
	vol.name = "Volume"
	vol.format_value = func(v: float) -> String: return "%d%%" % roundi(v * 100)
	_connect_knob(vol, p_ch, "volume", "音量")
	vol.automation_key = AutomationTarget.key(AutomationTarget.channel_volume(p_ch.id))
	row.add_child(vol)

	var track_box := MixerTrackBox.new(p_ch)
	track_box.name = "Track"
	track_box.open_mixer_requested.connect(func() -> void: mixer_requested.emit(p_ch.mixer_track))
	row.add_child(track_box)

	var name_button := Button.new()
	name_button.name = "Name"
	name_button.focus_mode = Control.FOCUS_NONE
	name_button.custom_minimum_size = Vector2(130, 34)
	name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_button.clip_text = true
	name_button.pressed.connect(func() -> void:
		ProjectMgr.select_channel(p_ch.id)
		AudioEngine.preview_channel(p_ch))
	name_button.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			_open_channel_menu(p_ch)
			name_button.accept_event())
	# チャンネル名へのドロップはサンプル差し替え
	name_button.set_drag_forwarding(Callable(),
		func(_at: Vector2, data: Variant) -> bool: return not SampleBrowser.drag_path(data).is_empty(),
		func(_at: Vector2, data: Variant) -> void: replace_sample(p_ch, SampleBrowser.drag_path(data)))
	row.add_child(name_button)

	var lamp := Button.new()
	lamp.name = "Lamp"
	lamp.focus_mode = Control.FOCUS_NONE
	lamp.custom_minimum_size = Vector2(10, 34)
	lamp.tooltip_text = "選択（ピアノロールで編集するチャンネル）"
	lamp.pressed.connect(ProjectMgr.select_channel.bind(p_ch.id))
	row.add_child(lamp)

	# ステップは切り抜きの中に置き、_hscroll の分だけ左へずらす
	var clip := Control.new()
	clip.name = "Steps"
	clip.clip_contents = true
	clip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clip.mouse_filter = Control.MOUSE_FILTER_PASS
	var steps := StepRow.new(p_ch)
	clip.add_child(steps)
	steps.minimum_size_changed.connect(func() -> void:
		steps.size = steps.get_combined_minimum_size()
		clip.custom_minimum_size = Vector2(0, steps.size.y)
		_update_step_scroll.call_deferred())
	clip.resized.connect(_update_step_scroll.call_deferred)
	clip.gui_input.connect(func(e: InputEvent) -> void:
		# Shift+ホイール（横ホイール）で横にスクロール
		var mb := e as InputEventMouseButton
		if mb and mb.pressed and _hscroll.visible:
			var d := 0.0
			if mb.shift_pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				d = -1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
			elif mb.button_index in [MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
				d = -1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_LEFT else 1.0
			if d != 0.0:
				_hscroll.value += d * 64.0
				clip.accept_event())
	row.add_child(clip)

	_apply_channel_widgets(row, p_ch)
	return row


## 中ボタンのドラッグで上下左右に動かす（横はステップだけ。どの部品の上から始めてもよい）
func _input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_MIDDLE:
		if mb.pressed and is_visible_in_tree() and _scroll.get_global_rect().has_point(mb.position):
			_panning = true
			get_viewport().set_input_as_handled()
		elif not mb.pressed and _panning:
			_panning = false
			get_viewport().set_input_as_handled()
		return
	var mm := event as InputEventMouseMotion
	if mm and _panning:
		pan_by(mm.relative)
		get_viewport().set_input_as_handled()


## 画面をつかんで動かした量（マウスと同じ向きに中身が動く）
func pan_by(p_delta: Vector2) -> void:
	if _hscroll.visible:
		_hscroll.value -= p_delta.x
	_scroll.scroll_vertical -= int(roundf(p_delta.y))


## ステップの横スクロールの範囲（一番長い行と、見えている幅）。全部見えていればスクロールバーを隠す
func _update_step_scroll() -> void:
	var content_w := 0.0
	var view_w := 0.0
	for row in _rows.get_children():
		var clip := row.get_node_or_null("Steps") as Control
		if clip == null or clip.get_child_count() == 0:
			continue
		content_w = maxf(content_w, (clip.get_child(0) as Control).get_combined_minimum_size().x)
		view_w = clip.size.x
	_hscroll.max_value = content_w
	_hscroll.page = maxf(1.0, view_w)
	_hscroll.visible = content_w > view_w + 0.5
	if not _hscroll.visible:
		_hscroll.value = 0.0
	_apply_step_scroll()


func _apply_step_scroll() -> void:
	var x := -roundf(_hscroll.value) if _hscroll.visible else 0.0
	for row in _rows.get_children():
		var clip := row.get_node_or_null("Steps") as Control
		if clip and clip.get_child_count() > 0:
			var steps := clip.get_child(0) as Control
			steps.position = Vector2(x, 0)
			steps.size = steps.get_combined_minimum_size()


## ドラッグ中はその場で音に反映し、離したときに 1 回の Undo として確定する
func _connect_knob(p_knob: Knob, p_ch: ChannelData, p_prop: String, p_label: String) -> void:
	p_knob.value_changed.connect(func(v: float) -> void:
		ProjectMgr.preview_channel_values(p_ch, {p_prop: v}))
	p_knob.edit_committed.connect(func(old: float, new: float) -> void:
		ProjectMgr.update_channel(p_ch, {p_prop: new}, p_label, {p_prop: old}))


# ------------------------------------------------------------
# 表示の更新
# ------------------------------------------------------------

func _on_project_changed(p_kind: StringName) -> void:
	match p_kind:
		ProjectMgr.KIND_CHANNELS:
			var ids: Array[int] = []
			for ch in ProjectMgr.project.channels:
				ids.append(ch.id)
			if ids != _row_ids:
				_rebuild()
			else:
				_refresh_channel_widgets()
		ProjectMgr.KIND_PATTERNS:
			_refresh_header()
		ProjectMgr.KIND_MIXER:
			_refresh_channel_widgets() # トラック名・色


func _refresh_header() -> void:
	var pat := ProjectMgr.current_pattern()
	_pattern_label.text = pat.name if pat else "-"
	_suppress = true
	_bars.value = pat.length_bars if pat else 1
	_suppress = false
	_pattern_menu.get_popup().set_item_disabled(
		_pattern_menu.get_popup().get_item_index(PatternMenu.DELETE), ProjectMgr.project.patterns.size() <= 1)


func _refresh_channel_widgets() -> void:
	for row in _rows.get_children():
		if row.has_meta("channel"):
			_apply_channel_widgets(row, row.get_meta("channel"))


func _apply_channel_widgets(p_row: Control, p_ch: ChannelData) -> void:
	var any_solo := ProjectMgr.project.channels.any(func(c: ChannelData) -> bool: return c.solo)
	var audible := p_ch.solo if any_solo else not p_ch.muted

	var led: Button = p_row.get_node("Led")
	led.set_pressed_no_signal(not p_ch.muted)
	var on_color := AppTheme.SOLO if p_ch.solo else AppTheme.LED_ON
	_set_button_boxes(led, AppTheme.flat(AppTheme.LED_OFF, 3), AppTheme.flat(on_color, 3))

	(p_row.get_node("Pan") as Knob).set_value_no_signal(p_ch.pan)
	(p_row.get_node("Volume") as Knob).set_value_no_signal(p_ch.volume)
	p_row.get_node("Track").refresh()

	var selected := p_ch.id == ProjectMgr.selected_channel_id
	var name_button: Button = p_row.get_node("Name")
	name_button.text = ("♪ " if p_ch.is_synth() else "") + p_ch.name
	var source := "シンセ（音色は「シンセ」タブで編集）" if p_ch.is_synth() else p_ch.sample_path
	name_button.tooltip_text = "%s\n%s\nクリック: 選択して試聴 / 右クリック: メニュー\nブラウザからドロップ: サンプル差し替え" % [p_ch.name, source]
	var nb := AppTheme.flat(AppTheme.PANEL_HEADER.lightened(0.12) if selected else AppTheme.PANEL_HEADER, 3, Vector4(10, 4, 8, 4))
	nb.border_width_left = 4
	nb.border_color = p_ch.color
	for s in ["normal", "hover", "pressed"]:
		name_button.add_theme_stylebox_override(s, nb)
	name_button.modulate = Color.WHITE if audible else Color(1, 1, 1, 0.45)

	var lamp: Button = p_row.get_node("Lamp")
	var lamp_box := AppTheme.flat(AppTheme.SELECTED if selected else AppTheme.LED_OFF, 2)
	_set_button_boxes(lamp, lamp_box, lamp_box)


func _set_button_boxes(p_button: Button, p_off: StyleBox, p_on: StyleBox) -> void:
	for s in ["normal", "hover", "focus"]:
		p_button.add_theme_stylebox_override(s, p_off)
	for s in ["pressed", "hover_pressed"]:
		p_button.add_theme_stylebox_override(s, p_on)


# ------------------------------------------------------------
# 操作
# ------------------------------------------------------------

func add_channel_from_file(p_path: String) -> void:
	if SampleBrowser.is_sample_file(p_path):
		ProjectMgr.add_channel(SampleBrowser.display_name(p_path), p_path)


## サンプルを差し替える。チャンネル名がサンプル名のままなら、名前も新しいサンプルに合わせる
func replace_sample(p_ch: ChannelData, p_path: String) -> void:
	if not SampleBrowser.is_sample_file(p_path):
		return
	var new_name := ""
	if p_ch.name == SampleBrowser.display_name(p_ch.sample_path) or p_ch.name == p_ch.sample_path.get_file().get_basename():
		new_name = SampleBrowser.display_name(p_path)
	ProjectMgr.replace_sample(p_ch, p_path, new_name)
	AudioEngine.preview_channel(p_ch)


func _open_channel_menu(p_ch: ChannelData) -> void:
	_menu_channel = p_ch
	var index := ProjectMgr.project.channels.find(p_ch)
	_channel_menu.set_item_disabled(_channel_menu.get_item_index(ChannelMenu.MOVE_UP), index <= 0)
	_channel_menu.set_item_disabled(_channel_menu.get_item_index(ChannelMenu.SYNTH), not p_ch.is_synth())
	_channel_menu.set_item_disabled(_channel_menu.get_item_index(ChannelMenu.SAMPLE_EDIT), not p_ch.has_sample_file())
	_channel_menu.set_item_disabled(_channel_menu.get_item_index(ChannelMenu.VOCODER), not p_ch.has_sample_file())
	_channel_menu.set_item_disabled(_channel_menu.get_item_index(ChannelMenu.MOVE_DOWN), index >= ProjectMgr.project.channels.size() - 1)
	UiUtil.popup_at_mouse(_channel_menu, self)


func _on_channel_menu(p_id: int) -> void:
	var ch := _menu_channel
	if ch == null:
		return
	if p_id >= ChannelMenu.COLOR_BASE:
		ProjectMgr.update_channel(ch, {"color": AppTheme.CHANNEL_COLORS[p_id - ChannelMenu.COLOR_BASE]}, "色の変更")
		return
	match p_id:
		ChannelMenu.PIANO_ROLL:
			piano_roll_requested.emit(ch)
		ChannelMenu.SYNTH:
			synth_editor_requested.emit(ch)
		ChannelMenu.SAMPLE_EDIT:
			sample_editor_requested.emit(ch)
		ChannelMenu.VOCODER:
			vocoder_requested.emit(ch)
		ChannelMenu.MIXER:
			mixer_requested.emit(ch.mixer_track)
		ChannelMenu.ROUTE_FREE:
			_route_to_free_track(ch)
		ChannelMenu.AUTO_VOLUME:
			AutomationUi.create(AutomationTarget.channel_volume(ch.id))
		ChannelMenu.AUTO_PITCH:
			AutomationUi.create(AutomationTarget.channel_pitch(ch.id))
		ChannelMenu.PREVIEW:
			AudioEngine.preview_channel(ch)
		ChannelMenu.RENAME:
			_text_dialog.ask("チャンネル名の変更", ch.name, func(t: String) -> void:
				ProjectMgr.update_channel(ch, {"name": t}, "名前の変更"))
		ChannelMenu.SETTINGS:
			if ch.is_synth():
				synth_editor_requested.emit(ch)
			else:
				_settings_dialog.open(ch)
		ChannelMenu.REPLACE_SAMPLE:
			_replace_dialog.popup_centered_ratio(0.6)
		ChannelMenu.DUPLICATE:
			ProjectMgr.duplicate_channel(ch)
		ChannelMenu.MOVE_UP:
			ProjectMgr.move_channel(ch, -1)
		ChannelMenu.MOVE_DOWN:
			ProjectMgr.move_channel(ch, 1)
		ChannelMenu.DELETE:
			ProjectMgr.remove_channel(ch)


func _on_pattern_menu(p_id: int) -> void:
	var pat := ProjectMgr.current_pattern()
	if pat == null:
		return
	match p_id:
		PatternMenu.RENAME:
			_text_dialog.ask("パターン名の変更", pat.name, func(t: String) -> void: ProjectMgr.rename_pattern(pat, t))
		PatternMenu.DUPLICATE:
			ProjectMgr.duplicate_pattern(pat)
		PatternMenu.DELETE:
			ProjectMgr.delete_pattern(pat)


# ------------------------------------------------------------
# ドロップ（チャンネル名以外の場所 → 新しいチャンネル）
# ------------------------------------------------------------

func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return not SampleBrowser.drag_path(data).is_empty()


func _drop_data(_at: Vector2, data: Variant) -> void:
	add_channel_from_file(SampleBrowser.drag_path(data))


func _route_to_free_track(p_ch: ChannelData) -> void:
	if ProjectMgr.route_channel_to_free_track(p_ch) < 0:
		var d := AcceptDialog.new()
		d.title = "ミキサー"
		d.dialog_text = "空いているミキサートラックがありません。"
		add_child(d)
		d.confirmed.connect(d.queue_free)
		d.canceled.connect(d.queue_free)
		d.popup_centered()


## Ctrl+L: 選択中のチャンネルを空いているミキサートラックへ送る（FL Studio と同じ）
func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.is_command_or_control_pressed() and key.keycode == KEY_L and is_visible_in_tree():
		var ch := ProjectMgr.selected_channel()
		if ch:
			_route_to_free_track(ch)
			get_viewport().set_input_as_handled()


## GM 音源のメニューで、マウスが乗った楽器を試聴する（bank < 0 は外れた）
func _preview_gm(p_bank: int, p_program: int) -> void:
	if p_bank < 0:
		AudioEngine.cancel_gm_preview()
	else:
		AudioEngine.preview_gm_soon(p_bank, p_program)


## GM 音源のチャンネルを追加して 1 拍鳴らす
func add_gm(p_bank: int, p_program: int) -> void:
	var ch: ChannelData = ProjectMgr.add_gm_channel(p_bank, p_program)
	AudioEngine.preview_channel(ch, GmCatalog.preview_key(p_bank, p_program), ProjectMgr.project.ppq)


## シンセのチャンネルを追加して、シンセの編集画面を開く
func add_synth(p_preset: String) -> void:
	var ch: ChannelData = ProjectMgr.add_synth_channel(p_preset if p_preset != "初期化" else "Synth", p_preset)
	synth_editor_requested.emit(ch)
	AudioEngine.preview_channel(ch, 60, ProjectMgr.project.ppq)
