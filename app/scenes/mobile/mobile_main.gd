extends Control
## スマホ用のメイン画面（試作）。モデル・音（ProjectMgr / AudioEngine）は PC 版と同じものを使い、画面だけをタッチ向けに作る。
##
## ┌──┬ ▶ │ − ♩=120 + │ ◀ Pattern 1      ▶ + │ ↶ ↷ ┐
## │≡ │ （画面ごとの道具: ステップは 1-16、ピアノロールはチャンネル・書く／動かす・長さ・拡大）│
## │ス│ Kick   ■□□□ ■□□□ ■□□□ ■□□□                   │
## │ピ│ ...                                            │
##
## 左の列で画面（ステップ / ピアノロール / ソング）を切り替え、≡ でメニュー（新規・開く・保存）。
## ▶ はステップとピアノロールではパターンだけ（PAT）、ソングでは曲全体（SONG）を鳴らす。
## 曲は MobileFiles.songs_dir（user://songs/）に名前で保存する。アプリが裏に回る・閉じるときは自動で保存する。
## 大きさは「横向きで高さがおよそ 400」の論理座標にそろえる（スマホは画面の dpi、PC で開いたときはウィンドウの高さから倍率を決める）。

enum Screen { STEPS, PIANO, SONG }

const BAR_H := 48.0
const SUB_H := 40.0
const ROW_H := 46.0
const NAME_W := 100.0
const LED_W := 24.0 ## ステップの行の左のミュートのランプ
const RAIL_W := 64.0
const LOGICAL_H := 420.0 ## PC で開いたときに、この高さになるよう拡大する（スマホの横向きに近い見た目で確かめるため）
const SAMPLES_ROOT := "res://samples"
const MOBILE_PACKS := ["musescore_general"] ## スマホ版で入れられる音源（オーケストラ・ギター・ベースの SFZ はまだスマホ版で選べないので出さない）
const EXPORT_FORMATS := [["ogg", "OGG"], ["wav", "WAV"], ["mid", "MIDI"]]
const PATTERN_BARS := [1, 2, 3, 4, 8, 16] ## パターンの長さの選択肢（小節）
const SNAPS := [[1, "1/16"], [2, "1/8"], [4, "1/4"], [8, "1/2"], [16, "1 小節"]] ## ピアノロールの長さの単位（ステップ何個分か）

var play_button: Button
var bpm_label: Label
var pattern_label: Button ## パターン名（タップでパターンの一覧から選ぶ）
var pattern_menu_button: Button ## ⋯（パターンのメニュー: 長さ・名前・複製・削除）
var page_button: Button
var rows: VBoxContainer
var piano: MobilePianoRoll
var playlist: MobilePlaylist
var song_draw_button: Button
var song_pan_button: Button
var song_snap_button: Button
var song_delete_button: Button
var song_dup_button: Button
var piano_delete_button: Button
var piano_dup_button: Button
var channel_label: Button ## 選んでいるチャンネル（タップで一覧から選ぶ）
var snap_button: Button
var draw_button: Button
var pan_button: Button
var screen_buttons: Array[Button] = []
var screen := Screen.STEPS
var _screens: Array[Control] = []
var _page := 0
var _snap_index := 0
var _toast: Label
var _toast_tween: Tween
var installer: SoundPackInstaller ## 音源のダウンロード（シートを閉じても続く）
var _rows_key := "" ## 今の行を作ったときのチャンネルの並び（_rows_signature）
var exporting := false ## 書き出し中（二重に始めない）
var _pack_rows := {} ## 開いている「音源の追加」シートの行（pack_id -> {status, progress, label, download, cancel, remove}）


func _ready() -> void:
	var theme := AppTheme.build()
	var cjk := _system_cjk_font()
	if cjk:
		theme.default_font = cjk
	get_tree().root.theme = theme
	get_tree().quit_on_go_back = false # 戻るボタンはシートを閉じる（無ければ保存して終わる）
	_apply_scale()
	_build()
	installer = SoundPackInstaller.new()
	add_child(installer)
	installer.progress.connect(_on_pack_progress)
	installer.finished.connect(_on_pack_finished)
	ProjectMgr.project_replaced.connect(_on_project_replaced)
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(_refresh_pattern)
	ProjectMgr.selected_channel_changed.connect(_refresh_channel)
	AudioEngine.transport_changed.connect(func(_p: bool) -> void: _refresh_transport())
	if OS.has_feature("mobile"):
		open_last() # PC で試しに開いたときは、PC 版の最近の曲を勝手に開かない
	_rebuild_rows()
	_refresh_channel()


## Android の日本語フォント（Noto Sans CJK）。既定のフォント（英字用）のままだと、英数字の隣の全角記号（（）＋ など）を
## 英字用のフォントで描こうとして □ になる（足りない文字を補うフォントが、隣の英数字に合わせて選ばれるため）。無ければ null
static func _system_cjk_font() -> Font:
	if not OS.has_feature("android"):
		return null
	for path in ["/system/fonts/NotoSansCJK-Regular.ttc", "/system/fonts/NotoSansCJKjp-Regular.otf", "/system/fonts/NotoSansJP-Regular.otf"]:
		if FileAccess.file_exists(path):
			var f := FontFile.new()
			if f.load_dynamic_font(path) == OK:
				return f
	return null


## 指で押しやすい大きさにする（1 論理単位 ≒ 1dp）
func _apply_scale() -> void:
	var w := get_window()
	var factor := 1.0
	if OS.has_feature("mobile"):
		factor = DisplayServer.screen_get_dpi() / 160.0
	else:
		factor = w.size.y / LOGICAL_H
	w.content_scale_factor = clampf(factor, 1.0, 4.0)


func _notification(p_what: int) -> void:
	match p_what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST:
			autosave()
		NOTIFICATION_WM_GO_BACK_REQUEST:
			var sheets := find_children("*", "MobileSheet", true, false).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion())
			var editors := find_children("*", "MobileSynthEditor", false, false).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion())
			if not sheets.is_empty():
				sheets[-1].close()
			elif not editors.is_empty():
				editors[-1].close()
			else:
				autosave()
				get_tree().quit()


# ------------------------------------------------------------
# 組み立て
# ------------------------------------------------------------

func _build() -> void:
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.BG))
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	add_child(margin)
	var outer := HBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	margin.add_child(outer)

	# 左の列: メニューと画面の切り替え
	var rail := VBoxContainer.new()
	rail.custom_minimum_size.x = RAIL_W
	rail.add_theme_constant_override("separation", 6)
	outer.add_child(rail)
	var menu := _button("≡", RAIL_W, open_menu)
	rail.add_child(menu)
	var group := ButtonGroup.new()
	for s in [[Screen.STEPS, "ステップ"], [Screen.PIANO, "ピアノ\nロール"], [Screen.SONG, "ソング"]]:
		var b := _button(s[1], RAIL_W, show_screen.bind(s[0]))
		b.custom_minimum_size.y = 64
		b.toggle_mode = true
		b.button_group = group
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		rail.add_child(b)
		screen_buttons.append(b)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 6)
	outer.add_child(root)
	root.add_child(_build_top_bar())
	_screens.append(_build_steps_screen())
	_screens.append(_build_piano_screen())
	_screens.append(_build_song_screen())
	for s in _screens:
		s.size_flags_vertical = Control.SIZE_EXPAND_FILL
		root.add_child(s)

	_toast = Label.new()
	_toast.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toast.position.y -= 16
	_toast.add_theme_stylebox_override("normal", AppTheme.flat(Color(0, 0, 0, 0.8), 6, Vector4(14, 6, 14, 6)))
	_toast.modulate.a = 0.0
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toast)

	show_screen(Screen.STEPS)
	_refresh_selection_buttons()
	_refresh_transport()
	_refresh_tempo()
	_refresh_pattern()


func _build_top_bar() -> Control:
	var bar := HBoxContainer.new()
	bar.custom_minimum_size.y = BAR_H
	bar.add_theme_constant_override("separation", 4)
	play_button = _button("▶", 60, func() -> void: AudioEngine.toggle_play())
	bar.add_child(play_button)
	bar.add_child(VSeparator.new())
	bar.add_child(_button("−", 40, func() -> void: _nudge_bpm(-1)))
	bpm_label = _value_label(64)
	bar.add_child(bpm_label)
	bar.add_child(_button("+", 40, func() -> void: _nudge_bpm(1)))
	bar.add_child(VSeparator.new())
	pattern_label = _button("", 64, open_pattern_picker)
	pattern_label.flat = true
	pattern_label.clip_text = true
	pattern_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pattern_label.add_theme_color_override("font_color", AppTheme.ACCENT)
	pattern_label.tooltip_text = "タップでパターンの一覧から選ぶ"
	bar.add_child(pattern_label)
	pattern_menu_button = _button("⋯", 44, open_pattern_menu)
	pattern_menu_button.tooltip_text = "パターンの長さ・名前・複製・削除"
	bar.add_child(pattern_menu_button)
	bar.add_child(_button("+", 40, _add_pattern))
	bar.add_child(VSeparator.new())
	bar.add_child(_button("↶", 44, func() -> void: _toast_text("元に戻す: " + UndoMgr.undo())))
	bar.add_child(_button("↷", 44, func() -> void: _toast_text("やり直し: " + UndoMgr.redo())))
	return bar


func _build_steps_screen() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	var sub := HBoxContainer.new()
	sub.custom_minimum_size.y = SUB_H
	v.add_child(sub)
	sub.add_theme_constant_override("separation", 4)
	page_button = _button("1-16", 72, _next_page)
	page_button.custom_minimum_size.y = SUB_H
	sub.add_child(page_button)
	sub.add_child(_sub_button("+ チャンネル", 110, open_add_channel))
	sub.add_child(_sub_button("⋯ チャンネル", 110, open_channel_menu))
	sub.add_child(_hint("マスをタップで置く／消す・横になぞると続けて。名前をタップでチャンネルを選んで試聴"))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	rows = VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 6)
	scroll.add_child(rows)
	return v


func _build_piano_screen() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	var sub := HBoxContainer.new()
	sub.custom_minimum_size.y = SUB_H
	sub.add_theme_constant_override("separation", 4)
	v.add_child(sub)
	channel_label = _sub_button("", 170, open_channel_picker)
	channel_label.clip_text = true
	channel_label.add_theme_color_override("font_color", AppTheme.ACCENT)
	channel_label.tooltip_text = "タップでチャンネルの一覧から選ぶ"
	sub.add_child(channel_label)
	sub.add_child(VSeparator.new())
	var pair := _mode_buttons(sub, "✏ 書く", func() -> Control: return piano)
	draw_button = pair[0]
	pan_button = pair[1]
	sub.add_child(VSeparator.new())
	snap_button = _sub_button(SNAPS[0][1], 64, _next_snap)
	snap_button.tooltip_text = "置くノートの長さと、動かす単位"
	sub.add_child(snap_button)
	sub.add_child(_sub_button("−", 40, func() -> void: piano.set_zoom(piano.zoom_x / 1.5, piano.KEY_W)))
	sub.add_child(_sub_button("+", 40, func() -> void: piano.set_zoom(piano.zoom_x * 1.5, piano.KEY_W)))
	sub.add_child(VSeparator.new())
	piano_delete_button = _sub_button("削除", 56, func() -> void: piano.delete_selection())
	piano_dup_button = _sub_button("複製", 56, func() -> void: piano.duplicate_selection())
	sub.add_child(piano_delete_button)
	sub.add_child(piano_dup_button)
	piano = MobilePianoRoll.new()
	piano.size_flags_vertical = Control.SIZE_EXPAND_FILL
	piano.selection_changed.connect(_refresh_selection_buttons)
	v.add_child(piano)
	return v


## ✏ 書く（置く）と ✋ 動かす。押すたびにオン・オフが変わり、どちらか 1 つだけがオンになる。両方オフなら「選択」
func _mode_buttons(p_sub: HBoxContainer, p_draw_text: String, p_view: Callable) -> Array:
	var draw := _sub_button(p_draw_text, 76, func() -> void: pass)
	var pan := _sub_button("✋ 動かす", 84, func() -> void: pass)
	for b in [draw, pan]:
		b.toggle_mode = true
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		b.tooltip_text = "もう一度押すとオフ（選択: タップで選ぶ・囲んで選ぶ・まとめて動かす）"
		p_sub.add_child(b)
	var apply := func() -> void:
		var view: Control = p_view.call()
		view.mode = 0 if draw.button_pressed else (1 if pan.button_pressed else 2) # Mode.DRAW / PAN / SELECT
		_refresh_selection_buttons()
	draw.toggled.connect(func(on: bool) -> void:
		if on:
			pan.set_pressed_no_signal(false)
		apply.call())
	pan.toggled.connect(func(on: bool) -> void:
		if on:
			draw.set_pressed_no_signal(false)
		apply.call())
	draw.set_pressed_no_signal(true)
	return [draw, pan]


## 削除・複製は選んでいるものがあるときだけ押せる
func _refresh_selection_buttons() -> void:
	if piano_delete_button:
		var none: bool = piano == null or piano.selection.is_empty()
		piano_delete_button.disabled = none
		piano_dup_button.disabled = none
	if song_delete_button:
		var none: bool = playlist == null or playlist.selection.is_empty()
		song_delete_button.disabled = none
		song_dup_button.disabled = none


func _build_song_screen() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	var sub := HBoxContainer.new()
	sub.custom_minimum_size.y = SUB_H
	sub.add_theme_constant_override("separation", 4)
	v.add_child(sub)
	var pair := _mode_buttons(sub, "✏ 置く", func() -> Control: return playlist)
	song_draw_button = pair[0]
	song_pan_button = pair[1]
	sub.add_child(VSeparator.new())
	song_snap_button = _sub_button("1 小節", 64, _next_song_snap)
	sub.add_child(song_snap_button)
	sub.add_child(_sub_button("−", 40, func() -> void: playlist.set_zoom(playlist.zoom_x / 1.5, playlist.HEADER_W)))
	sub.add_child(_sub_button("+", 40, func() -> void: playlist.set_zoom(playlist.zoom_x * 1.5, playlist.HEADER_W)))
	sub.add_child(VSeparator.new())
	song_delete_button = _sub_button("削除", 56, func() -> void: playlist.delete_selection())
	song_dup_button = _sub_button("複製", 56, func() -> void: playlist.duplicate_selection())
	sub.add_child(song_delete_button)
	sub.add_child(song_dup_button)
	sub.add_child(_hint("✏ 置く: 上で選んでいるパターンを置く（タップで消す）。オフ: タップで選ぶ・囲んで選ぶ。帯を触るとそこから再生"))
	playlist = MobilePlaylist.new()
	playlist.size_flags_vertical = Control.SIZE_EXPAND_FILL
	playlist.selection_changed.connect(_refresh_selection_buttons)
	v.add_child(playlist)
	return v


func _next_song_snap() -> void:
	var p := ProjectMgr.project
	var bar := p.ticks_per_bar()
	playlist.snap_ticks = p.ticks_per_beat() if playlist.snap_ticks == bar else bar
	song_snap_button.text = "1 拍" if playlist.snap_ticks != bar else "1 小節"
	playlist.queue_redraw()


func _button(p_text: String, p_w: float, p_action: Callable) -> Button:
	var b := Button.new()
	b.text = p_text
	b.custom_minimum_size = Vector2(p_w, BAR_H)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(p_action)
	return b


func _sub_button(p_text: String, p_w: float, p_action: Callable) -> Button:
	var b := _button(p_text, p_w, p_action)
	b.custom_minimum_size.y = SUB_H
	return b


func _value_label(p_w: float) -> Label:
	var l := Label.new()
	l.custom_minimum_size.x = p_w
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_color_override("font_color", AppTheme.ACCENT)
	return l


func _hint(p_text: String) -> Label:
	var l := Label.new()
	l.text = "  " + p_text
	l.clip_text = true
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	return l


func show_screen(p_screen: Screen) -> void:
	screen = p_screen
	for i in _screens.size():
		_screens[i].visible = i == p_screen
	for i in screen_buttons.size():
		screen_buttons[i].set_pressed_no_signal(i == p_screen) # set_pressed_no_signal はグループのほかのボタンを戻さない
	AudioEngine.set_play_mode(AudioEngine.PlayMode.SONG if p_screen == Screen.SONG else AudioEngine.PlayMode.PATTERN)
	if p_screen == Screen.PIANO:
		piano.center_on_notes.call_deferred()


# ------------------------------------------------------------
# ステップの画面
# ------------------------------------------------------------

func _rebuild_rows() -> void:
	for c in rows.get_children():
		rows.remove_child(c)
		c.queue_free()
	_rows_key = _rows_signature()
	for ch in ProjectMgr.project.channels:
		var row := HBoxContainer.new()
		row.custom_minimum_size.y = ROW_H
		row.add_theme_constant_override("separation", 6)
		var led := Button.new()
		led.name = "Led"
		led.custom_minimum_size = Vector2(LED_W, ROW_H)
		led.focus_mode = Control.FOCUS_NONE
		led.tooltip_text = "タップでミュート"
		led.pressed.connect(func() -> void: ProjectMgr.set_channel_muted(ch, not ch.muted))
		row.add_child(led)
		var name_button := Button.new()
		name_button.name = "Name"
		name_button.text = ch.name
		name_button.custom_minimum_size = Vector2(NAME_W, ROW_H)
		name_button.clip_text = true
		name_button.focus_mode = Control.FOCUS_NONE
		name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_button.pressed.connect(func() -> void:
			ProjectMgr.select_channel(ch.id)
			AudioEngine.preview_channel(ch)) # 触ると音を聞ける
		row.add_child(name_button)
		var steps := MobileStepRow.new(ch)
		steps.name = "Steps"
		steps.page = _page
		row.add_child(steps)
		rows.add_child(row)
	_refresh_page()
	_refresh_channel()
	_refresh_leds()


func _name_box(p_color: Color, p_selected: bool, p_pressed: bool) -> StyleBoxFlat:
	var b := AppTheme.flat(AppTheme.PANEL_HEADER if p_pressed or p_selected else AppTheme.PANEL, 4, Vector4(12, 4, 8, 4))
	b.border_width_left = 5
	b.border_color = p_color
	if p_selected:
		b.border_width_right = 3
		b.border_color = p_color
	return b


func step_rows() -> Array:
	var r := []
	for row in rows.get_children():
		r.append(row.get_node("Steps"))
	return r


func _name_buttons() -> Array:
	return rows.get_children().map(func(row: Node) -> Button: return row.get_node("Name"))


## チャンネルの並び・名前・色（変わったときだけ行を作り直す。音量のドラッグ中などは作り直さない）
func _rows_signature() -> String:
	return "|".join(ProjectMgr.project.channels.map(func(c: ChannelData) -> String: return "%d:%s:%s" % [c.id, c.name, c.color.to_html()]))


## ミュートのランプ（緑 = 鳴る・暗い = ミュート・黄色 = ソロ）と名前の明るさ
func _refresh_leds() -> void:
	for row in rows.get_children():
		var i := row.get_index()
		if i >= ProjectMgr.project.channels.size():
			continue
		var c: ChannelData = ProjectMgr.project.channels[i]
		var col := AppTheme.SOLO if c.solo else (AppTheme.LED_OFF if c.muted else AppTheme.LED_ON)
		var led: Button = row.get_node("Led")
		for st in ["normal", "hover", "pressed"]:
			led.add_theme_stylebox_override(st, AppTheme.flat(col, 4, Vector4(0, 0, 0, 0)))
		row.get_node("Name").modulate.a = 0.45 if c.muted else 1.0


func _on_project_replaced() -> void:
	_rebuild_rows()
	_refresh_tempo()
	_refresh_pattern()


func _on_project_changed(p_kind: StringName) -> void:
	match p_kind:
		ProjectMgr.KIND_CHANNELS:
			if _rows_signature() != _rows_key:
				_rebuild_rows()
			else:
				_refresh_leds()
		ProjectMgr.KIND_TEMPO:
			_refresh_tempo()
		ProjectMgr.KIND_PATTERNS:
			_refresh_pattern()


func _pages() -> int:
	var pat := ProjectMgr.current_pattern()
	if pat == null:
		return 1
	var steps := pat.length_ticks(ProjectMgr.project) / ProjectMgr.project.ticks_per_step()
	return maxi(1, ceili(steps / float(MobileStepRow.STEPS_PER_PAGE)))


func _next_page() -> void:
	_page = (_page + 1) % _pages()
	_refresh_page()


func _refresh_page() -> void:
	_page = mini(_page, _pages() - 1)
	var n := MobileStepRow.STEPS_PER_PAGE
	page_button.text = "%d-%d" % [_page * n + 1, (_page + 1) * n]
	page_button.disabled = _pages() <= 1
	for s in step_rows():
		s.page = _page


# ------------------------------------------------------------
# 上のバー
# ------------------------------------------------------------

func _refresh_transport() -> void:
	var playing := AudioEngine.is_playing()
	play_button.text = "■" if playing else "▶"
	play_button.add_theme_color_override("font_color", AppTheme.TEXT if playing else AppTheme.PLAY)


func _refresh_tempo() -> void:
	var bpm := ProjectMgr.project.bpm
	bpm_label.text = "♩=" + (str(roundi(bpm)) if is_equal_approx(bpm, roundf(bpm)) else "%.1f" % bpm)


func _nudge_bpm(p_delta: int) -> void:
	ProjectMgr.set_bpm(clampf(roundf(ProjectMgr.project.bpm) + p_delta, 20.0, 999.0))


func _refresh_pattern() -> void:
	var pat := ProjectMgr.current_pattern()
	pattern_label.text = ("%s（%d 小節）▼" % [pat.name, pat.length_bars]) if pat else "-"
	_refresh_page()


## パターンの一覧から選ぶ（ステップ・ピアノロールで編集し、ソングで置くパターン）
func open_pattern_picker() -> MobileSheet:
	var s := _sheet("パターンを選ぶ")
	var cur := ProjectMgr.current_pattern()
	for pat in ProjectMgr.project.patterns:
		var pt: PatternData = pat
		var b := s.add_button("%s%s（%d 小節）" % ["● " if pt == cur else "　 ", pt.name, pt.length_bars], func() -> void: ProjectMgr.select_pattern(pt.id))
		b.add_theme_color_override("font_color", AppTheme.ACCENT if pt == cur else AppTheme.TEXT)
		var box := AppTheme.flat(AppTheme.PANEL_DARK, 4, Vector4(12, 4, 8, 4))
		box.border_width_left = 5
		box.border_color = pt.color
		b.add_theme_stylebox_override("normal", box)
	s.add_button("+ 新しいパターン", _add_pattern)
	return s


func _add_pattern() -> void:
	var pat := ProjectMgr.add_pattern()
	if pat:
		ProjectMgr.select_pattern(pat.id)


## 今のパターンの長さ・名前の変更・複製・削除
func open_pattern_menu() -> MobileSheet:
	var pat := ProjectMgr.current_pattern()
	var s := _sheet("パターン: " + (pat.name if pat else "-"))
	if pat == null:
		return s
	s.add_label("長さ")
	var lengths := HFlowContainer.new()
	lengths.add_theme_constant_override("h_separation", 6)
	lengths.add_theme_constant_override("v_separation", 6)
	for bars in PATTERN_BARS:
		var b := Button.new()
		b.text = "%d 小節" % bars
		b.toggle_mode = true
		b.button_pressed = bars == pat.length_bars
		b.custom_minimum_size = Vector2(72, MobileSheet.ITEM_H)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		b.pressed.connect(func() -> void:
			s.close()
			ProjectMgr.set_pattern_length(pat, bars))
		lengths.add_child(b)
	s.body.add_child(lengths)
	s.add_button("名前の変更...", open_rename_pattern)
	s.add_button("複製", func() -> void:
		var copy := ProjectMgr.duplicate_pattern(pat)
		if copy:
			ProjectMgr.select_pattern(copy.id))
	var remove := func() -> void:
		if not ProjectMgr.delete_pattern(pat):
			_toast_text("このパターンは消せません")
	s.add_button("削除（元に戻せます）", remove, ProjectMgr.project.patterns.size() <= 1)
	return s


func open_rename_pattern() -> MobileSheet:
	var pat := ProjectMgr.current_pattern()
	var s := _sheet("パターンの名前")
	var edit := LineEdit.new()
	edit.name = "NameEdit"
	edit.text = pat.name
	edit.custom_minimum_size.y = MobileSheet.ITEM_H
	edit.select_all_on_focus = true
	s.body.add_child(edit)
	var ok := func() -> void:
		var n := edit.text.strip_edges()
		s.close()
		if not n.is_empty() and n != pat.name:
			ProjectMgr.rename_pattern(pat, n)
	edit.text_submitted.connect(func(_t: String) -> void: ok.call())
	var b := Button.new()
	b.text = "決定"
	b.custom_minimum_size.y = MobileSheet.ITEM_H
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(ok)
	s.body.add_child(b)
	edit.grab_focus.call_deferred()
	return s


# ------------------------------------------------------------
# ピアノロールの画面
# ------------------------------------------------------------

func _refresh_channel() -> void:
	var ch := ProjectMgr.selected_channel()
	if channel_label:
		channel_label.text = (ch.name + " ▼") if ch else "-"
	var buttons := _name_buttons()
	for i in buttons.size():
		var c: ChannelData = ProjectMgr.project.channels[i] if i < ProjectMgr.project.channels.size() else null
		if c == null:
			continue
		var sel := c == ch
		var b: Button = buttons[i]
		b.add_theme_stylebox_override("normal", _name_box(c.color, sel, false))
		b.add_theme_stylebox_override("hover", _name_box(c.color, sel, false))
		b.add_theme_stylebox_override("pressed", _name_box(c.color, sel, true))
		b.add_theme_color_override("font_color", AppTheme.ACCENT if sel else AppTheme.TEXT)
	if piano and piano.is_visible_in_tree():
		piano.center_on_notes()


## チャンネルの一覧から選ぶ（ピアノロールで編集するチャンネル）。選ぶと音を鳴らす
func open_channel_picker() -> MobileSheet:
	var s := _sheet("チャンネルを選ぶ")
	var sel := ProjectMgr.selected_channel()
	for ch in ProjectMgr.project.channels:
		var c: ChannelData = ch
		var b := s.add_button(("● " if c == sel else "　 ") + c.name, func() -> void:
			ProjectMgr.select_channel(c.id)
			AudioEngine.preview_channel(c))
		b.add_theme_color_override("font_color", AppTheme.ACCENT if c == sel else AppTheme.TEXT)
		var box := AppTheme.flat(AppTheme.PANEL_DARK, 4, Vector4(12, 4, 8, 4))
		box.border_width_left = 5
		box.border_color = c.color
		b.add_theme_stylebox_override("normal", box)
	return s


func _next_snap() -> void:
	_snap_index = (_snap_index + 1) % SNAPS.size()
	var steps: int = SNAPS[_snap_index][0]
	piano.snap_ticks = steps * ProjectMgr.project.ticks_per_step()
	piano.last_length = piano.snap_ticks
	snap_button.text = SNAPS[_snap_index][1]
	piano.queue_redraw()


# ------------------------------------------------------------
# チャンネルの追加・編集
# ------------------------------------------------------------

## チャンネルを追加する: シンセ・GM 音源・同梱サンプルから選ぶ（▶ で試聴してから選べる）
func open_add_channel() -> MobileSheet:
	var s := _sheet("チャンネルを追加")
	s.add_button("シンセ（プリセットから）", open_add_synth)
	s.add_button("GM 音源（ピアノ・ギター・ドラムセットなど）", open_add_gm, not GmCatalog.is_available())
	if not GmCatalog.is_available():
		s.add_button("　↳ GM 音源をダウンロードする（約 40MB）...", open_sound_packs)
	s.add_button("同梱のサンプル（ドラム・効果音など）", open_add_sample.bind(SAMPLES_ROOT))
	return s


func open_add_synth() -> MobileSheet:
	var s := _sheet("シンセ")
	s.add_button("◀ 戻る", open_add_channel)
	for name in SynthCatalog.preset_names():
		s.add_row(name, add_synth.bind(name), AudioEngine.preview_synth_preset.bind(name))
	return s


func add_synth(p_preset: String) -> void:
	var ch := ProjectMgr.add_synth_channel(p_preset if p_preset != "初期化" else "Synth", p_preset)
	AudioEngine.preview_channel(ch, 60, ProjectMgr.project.ppq)
	_toast_text("追加しました: " + ch.name)


func open_add_gm() -> MobileSheet:
	var s := _sheet("GM 音源")
	s.add_button("◀ 戻る", open_add_channel)
	s.add_button("ドラムセット", open_add_gm_drums)
	for f in GmCatalog.FAMILIES.size():
		s.add_button(GmCatalog.FAMILIES[f], open_add_gm_family.bind(f))
	return s


func open_add_gm_family(p_family: int) -> MobileSheet:
	var s := _sheet("GM 音源: " + GmCatalog.FAMILIES[p_family])
	s.add_button("◀ 戻る", open_add_gm)
	for i in 8:
		var program := p_family * 8 + i
		s.add_row(GmCatalog.program_name(program), add_gm.bind(0, program), _preview_gm.bind(0, program))
	return s


func open_add_gm_drums() -> MobileSheet:
	var s := _sheet("GM 音源: ドラムセット")
	s.add_button("◀ 戻る", open_add_gm)
	for kit in GmCatalog.drum_kits():
		s.add_row(kit[1], add_gm.bind(GmCatalog.DRUM_BANK, kit[0]), _preview_gm.bind(GmCatalog.DRUM_BANK, kit[0]))
	return s


func add_gm(p_bank: int, p_program: int) -> void:
	var ch := ProjectMgr.add_gm_channel(p_bank, p_program)
	AudioEngine.preview_channel(ch, GmCatalog.preview_key(p_bank, p_program), ProjectMgr.project.ppq)
	_toast_text("追加しました: " + ch.name)


func _preview_gm(p_bank: int, p_program: int) -> void:
	AudioEngine.preview_gm_soon(p_bank, p_program) # 初めての楽器は読み込みに少しかかる


## 同梱サンプルのフォルダ（res://samples/ の下。オーケストラ・ギター・ベース・GM 音源は除く）
func open_add_sample(p_dir: String) -> MobileSheet:
	var s := _sheet("サンプル: " + (p_dir.trim_prefix(SAMPLES_ROOT).trim_prefix("/") if p_dir != SAMPLES_ROOT else "同梱"))
	s.add_button("◀ 戻る", open_add_channel if p_dir == SAMPLES_ROOT else open_add_sample.bind(p_dir.get_base_dir()))
	var dir := DirAccess.open(p_dir)
	if dir == null:
		s.add_label("開けません: " + p_dir)
		return s
	for d in dir.get_directories():
		var sub := p_dir.path_join(d)
		if d.begins_with(".") or SfzInstrument.is_bundled_instrument_dir(sub) or d == GmCatalog.PACK_ID:
			continue
		s.add_button("📁 " + d, open_add_sample.bind(sub))
	for f in dir.get_files():
		if f.get_extension().to_lower() in ["wav", "flac"]:
			var path := p_dir.path_join(f)
			s.add_row(f.get_basename(), add_sample.bind(path), AudioEngine.preview_file.bind(path))
	return s


func add_sample(p_path: String) -> void:
	var ch := ProjectMgr.add_channel(p_path.get_file().get_basename(), p_path)
	AudioEngine.preview_channel(ch)
	_toast_text("追加しました: " + ch.name)


## 選んでいるチャンネルの名前の変更・並べ替え・複製・削除
func open_channel_menu() -> MobileSheet:
	var ch := ProjectMgr.selected_channel()
	var s := _sheet("チャンネル: " + (ch.name if ch else "-"))
	if ch == null:
		s.add_label("チャンネルがありません")
		return s
	var vol := MobileSlider.new("音量", 0.0, 1.25, 0.8, 0.05, func(v: float) -> String: return "%d%%" % roundi(v * 100))
	vol.name = "Volume"
	vol.value = ch.volume
	vol.live.connect(func(v: float) -> void: ProjectMgr.preview_channel_values(ch, {"volume": v}))
	vol.committed.connect(func(old: float, v: float) -> void: ProjectMgr.update_channel(ch, {"volume": v}, "音量 (%s)" % ch.name, {"volume": old}))
	s.body.add_child(vol)
	var pan := MobileSlider.new("パン", -1.0, 1.0, 0.0, 0.05, MobileSlider.pan_text)
	pan.name = "Pan"
	pan.value = ch.pan
	pan.live.connect(func(v: float) -> void: ProjectMgr.preview_channel_values(ch, {"pan": v}))
	pan.committed.connect(func(old: float, v: float) -> void: ProjectMgr.update_channel(ch, {"pan": v}, "パン (%s)" % ch.name, {"pan": old}))
	s.body.add_child(pan)
	var toggles := HBoxContainer.new()
	toggles.add_theme_constant_override("separation", 6)
	for t in [["ミュート", "muted"], ["ソロ", "solo"]]:
		var b := Button.new()
		b.name = "Toggle_" + t[1]
		b.text = t[0]
		b.toggle_mode = true
		b.button_pressed = ch.get(t[1])
		b.custom_minimum_size = Vector2(110, MobileSheet.ITEM_H)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		var key: String = t[1]
		b.toggled.connect(func(on: bool) -> void:
			if key == "muted":
				ProjectMgr.set_channel_muted(ch, on)
			else:
				ProjectMgr.set_channel_solo(ch, on))
		toggles.add_child(b)
	s.body.add_child(toggles)
	# Undo・やり直しなどで値が変わったら、スライダーとボタンも合わせる（シートを閉じたら外す）
	var sync := func(p_kind: StringName) -> void:
		if p_kind != ProjectMgr.KIND_CHANNELS:
			return
		vol.sync(ch.volume)
		pan.sync(ch.pan)
		for key in ["muted", "solo"]:
			(toggles.get_node("Toggle_" + key) as Button).set_pressed_no_signal(ch.get(key))
	ProjectMgr.project_changed.connect(sync)
	s.tree_exiting.connect(func() -> void: ProjectMgr.project_changed.disconnect(sync))
	if ch.is_synth():
		s.add_button("音を作る（シンセ）...", open_synth_editor)
	s.add_button("名前の変更...", open_rename_channel)
	s.add_button("上へ移動", func() -> void: ProjectMgr.move_channel(ch, -1), ProjectMgr.project.channels.find(ch) == 0)
	s.add_button("下へ移動", func() -> void: ProjectMgr.move_channel(ch, 1), ProjectMgr.project.channels.find(ch) == ProjectMgr.project.channels.size() - 1)
	s.add_button("複製", func() -> void: ProjectMgr.duplicate_channel(ch))
	s.add_button("削除（ノートも消えます・元に戻せます）", func() -> void:
		ProjectMgr.remove_channel(ch)
		_toast_text("削除しました: " + ch.name))
	return s


## 選んでいるシンセのチャンネルの音作り（全画面）
func open_synth_editor() -> MobileSynthEditor:
	var ch := ProjectMgr.selected_channel()
	if ch == null or not ch.is_synth():
		return null
	var e := MobileSynthEditor.new(ch) # 再生は止めない（ループを聴きながら音を作れる）
	add_child(e)
	return e


func open_rename_channel() -> MobileSheet:
	var ch := ProjectMgr.selected_channel()
	var s := _sheet("名前の変更")
	var edit := LineEdit.new()
	edit.name = "NameEdit"
	edit.text = ch.name
	edit.custom_minimum_size.y = MobileSheet.ITEM_H
	edit.select_all_on_focus = true
	s.body.add_child(edit)
	var ok := func() -> void:
		var n := edit.text.strip_edges()
		s.close()
		if not n.is_empty() and n != ch.name:
			ProjectMgr.update_channel(ch, {"name": n}, "名前の変更 (%s)" % ch.name)
	edit.text_submitted.connect(func(_t: String) -> void: ok.call())
	var b := Button.new()
	b.text = "決定"
	b.custom_minimum_size.y = MobileSheet.ITEM_H
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(ok)
	s.body.add_child(b)
	edit.grab_focus.call_deferred()
	return s


# ------------------------------------------------------------
# 書き出し
# ------------------------------------------------------------

## 曲（ソングの並び）を OGG / WAV / MIDI に書き出す。書いたファイルは「ほかのアプリで開く・共有」で渡せる
func open_export() -> MobileSheet:
	var s := _sheet("書き出し")
	s.add_label("ソングの並び（曲全体）を書き出します。")
	var formats := HBoxContainer.new()
	formats.add_theme_constant_override("separation", 6)
	var group := ButtonGroup.new()
	for f in EXPORT_FORMATS:
		var b := Button.new()
		b.name = "Format_" + f[0]
		b.text = f[1]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = f[0] == "ogg"
		b.custom_minimum_size = Vector2(96, MobileSheet.ITEM_H)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
		b.set_meta("format", f[0])
		formats.add_child(b)
	s.body.add_child(formats)
	var edit := LineEdit.new()
	edit.name = "NameEdit"
	edit.text = _song_name() if not ProjectMgr.file_path.is_empty() else ProjectMgr.project.title
	edit.custom_minimum_size.y = MobileSheet.ITEM_H
	s.body.add_child(edit)
	var status := s.add_label("")
	status.name = "Status"
	var progress := ProgressBar.new()
	progress.name = "Progress"
	progress.max_value = 1.0
	progress.step = 0.0
	progress.show_percentage = false
	progress.custom_minimum_size.y = 14
	progress.visible = false
	s.body.add_child(progress)
	var go := _sheet_button("書き出す", func() -> void: pass)
	go.name = "ExportButton"
	s.body.add_child(go)
	go.pressed.connect(func() -> void:
		var fmt: String = group.get_pressed_button().get_meta("format")
		go.disabled = true
		progress.visible = fmt != "mid"
		var r: Dictionary = await export_song(fmt, edit.text, func(ratio: float) -> void:
			if is_instance_valid(progress):
				progress.value = ratio
				status.text = "書き出し中... %d%%" % int(ratio * 100))
		if not is_instance_valid(s):
			return
		go.disabled = false
		progress.visible = false
		status.text = ("書き出しました: %s" % r.path.get_file()) if r.ok else r.error
		if r.ok:
			_refresh_export_list(s))
	var list_title := Label.new()
	list_title.text = "書き出したファイル（タップでほかのアプリで開く・共有）"
	list_title.add_theme_color_override("font_color", AppTheme.ACCENT)
	s.body.add_child(list_title)
	var list := VBoxContainer.new()
	list.name = "ExportList"
	list.add_theme_constant_override("separation", 6)
	s.body.add_child(list)
	_refresh_export_list(s)
	return s


func _refresh_export_list(p_sheet: MobileSheet) -> void:
	var list: VBoxContainer = p_sheet.body.get_node("ExportList")
	for c in list.get_children():
		c.queue_free()
	var files := MobileFiles.exports()
	if files.is_empty():
		var l := Label.new()
		l.text = "まだありません"
		l.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
		list.add_child(l)
	for i in mini(files.size(), 10):
		var f := files[i]
		var date := Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(f), true).substr(0, 16)
		list.add_child(_sheet_button("%s   %s" % [f.get_file(), date], share_file.bind(f)))


## 曲を書き出す。p_progress(0..1) で進み具合を知らせる。{ok, path, error}
func export_song(p_format: String, p_name: String, p_progress := Callable()) -> Dictionary:
	if exporting:
		return {"ok": false, "path": "", "error": "書き出し中です"}
	var p := ProjectMgr.project
	if not p.clips.any(func(c: ClipData) -> bool: return not c.is_automation()):
		return {"ok": false, "path": "", "error": "ソングにパターンを並べてから書き出してください"}
	var name := p_name.strip_edges() if not p_name.strip_edges().is_empty() else p.title
	var path := MobileFiles.export_path(name, p_format)
	if p_format == "mid":
		var m := MidiWriter.write(p, path)
		return {"ok": m.ok, "path": m.path, "error": m.get("error", "")}
	exporting = true
	AudioEngine.stop()
	var renderer := SongRenderer.new(p)
	while not renderer.step():
		if p_progress.is_valid():
			p_progress.call(renderer.progress())
		await get_tree().process_frame
	var r := AudioExporter.write(path, renderer.frames, AudioExporter.DEFAULT_QUALITY, p)
	exporting = false
	if r.ok:
		_toast_text("書き出しました: " + path.get_file())
	return {"ok": r.ok, "path": r.path, "error": r.error}


## ほかのアプリで開く（Android は共有のしくみで音楽プレーヤーやファイル・ドライブなどに渡せる）
func share_file(p_path: String) -> void:
	var err := OS.shell_open(ProjectSettings.globalize_path(p_path))
	if err != OK:
		_toast_text("開けませんでした（%s）" % error_string(err))


# ------------------------------------------------------------
# 音源の追加（ダウンロード）
# ------------------------------------------------------------

## 音源をダウンロードして入れる・消す。ダウンロードはシートを閉じても続き、もう一度開くと進み具合が見える
func open_sound_packs() -> MobileSheet:
	var s := _sheet("音源の追加")
	s.add_label("インターネットから音源をダウンロードして、チャンネルの追加で選べるようにします。大きいので Wi-Fi での接続がおすすめです。")
	_pack_rows = {}
	for id in MOBILE_PACKS:
		var pk := SoundPacks.pack(id)
		var name := Label.new()
		name.text = pk.name
		name.add_theme_color_override("font_color", AppTheme.ACCENT)
		s.body.add_child(name)
		s.add_label("%s\n%s ・ ライセンス: %s" % [pk.description, pk.size, String(pk.license).replace("ヘルプ → このアプリについて", "≡ → このアプリについて")])
		var status := s.add_label("")
		var progress := ProgressBar.new()
		progress.max_value = 1.0
		progress.step = 0.0
		progress.custom_minimum_size.y = 14
		progress.show_percentage = false
		s.body.add_child(progress)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		s.body.add_child(row)
		var download := _sheet_button("ダウンロードして入れる", func() -> void: start_pack(id))
		var cancel := _sheet_button("中止", installer.cancel)
		var remove := _sheet_button("消す", _confirm_remove_pack.bind(id))
		for b in [download, cancel, remove]:
			row.add_child(b)
		_pack_rows[id] = {"status": status, "progress": progress, "download": download, "cancel": cancel, "remove": remove}
	var rows := _pack_rows
	s.closed.connect(func() -> void:
		if is_same(_pack_rows, rows): # 閉じたのがいま開いているシートなら、行を忘れる（進み具合を書き込まない）
			_pack_rows = {})
	_refresh_packs()
	return s


func _sheet_button(p_text: String, p_action: Callable) -> Button:
	var b := Button.new()
	b.text = p_text
	b.custom_minimum_size.y = MobileSheet.ITEM_H
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(p_action)
	return b


func start_pack(p_id: String) -> bool:
	if not installer.install(p_id):
		return false
	_on_pack_progress(p_id, 0.0, "ダウンロードを始めています...")
	return true


func _confirm_remove_pack(p_id: String) -> void:
	var c := _sheet("%s を消しますか？" % SoundPacks.pack(p_id).name)
	c.add_label("この音源を使っている曲では、その楽器が鳴らなくなります（もう一度ダウンロードすれば戻ります）。")
	c.add_button("消す", func() -> void:
		SoundPacks.uninstall(p_id)
		SfzInstrument.clear_cache()
		AudioEngine.reload_samples()
		_toast_text("消しました: " + SoundPacks.pack(p_id).name)
		_refresh_packs())
	c.add_button("やめる", func() -> void: pass)


func _refresh_packs() -> void:
	for id in _pack_rows:
		var r: Dictionary = _pack_rows[id]
		var st := SoundPacks.status(id)
		var busy: bool = installer.pack_id == id
		if not busy:
			r.status.text = {"dev": "開発用に置いてあります", "installed": "入っています"}.get(st, "まだ入っていません")
			r.progress.visible = false
		r.download.visible = st == "none" and not busy
		r.download.disabled = installer.is_busy()
		r.cancel.visible = busy
		r.remove.visible = st == "installed" and not busy


func _on_pack_progress(p_id: String, p_ratio: float, p_text: String) -> void:
	var r: Dictionary = _pack_rows.get(p_id, {})
	if r.is_empty():
		return
	r.progress.visible = true
	r.progress.indeterminate = p_ratio < 0.0
	if p_ratio >= 0.0:
		r.progress.value = p_ratio
	r.status.text = p_text
	_refresh_packs()


func _on_pack_finished(p_id: String, p_ok: bool, p_message: String) -> void:
	if p_ok:
		AudioEngine.reload_samples() # 入れた音源を使っているチャンネルを鳴るようにする
	_toast_text(("入れました: " + SoundPacks.pack(p_id).name) if p_ok else p_message)
	var r: Dictionary = _pack_rows.get(p_id, {})
	if not r.is_empty():
		r.status.text = "入っています" if p_ok else p_message
	_refresh_packs()


# ------------------------------------------------------------
# メニュー・ファイル
# ------------------------------------------------------------

func _song_name() -> String:
	return ProjectMgr.file_path.get_file().get_basename() if not ProjectMgr.file_path.is_empty() else "（まだ保存していない曲）"


func open_menu() -> MobileSheet:
	var s := _sheet(_song_name() + ("  ●" if ProjectMgr.is_dirty() else ""))
	s.add_button("新規", _guard.bind(_new_song))
	s.add_button("開く...", _guard.bind(open_list))
	s.add_button("保存", save)
	s.add_button("名前を付けて保存...", open_save_as)
	s.add_button("書き出し（OGG・WAV・MIDI）...", open_export)
	s.add_button("音源の追加（GM 音源）...", open_sound_packs)
	s.add_button("このアプリについて（バージョン・ライセンス）", open_about)
	return s


## バージョンとライセンス（PC 版の「ヘルプ → このアプリについて」と同じ内容）
func open_about() -> MobileSheet:
	var s := _sheet("このアプリについて")
	var name := Label.new()
	name.text = "%s  バージョン %s（Godot %s）" % [AppInfo.NAME, AppInfo.version(), Engine.get_version_info().string]
	name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	s.body.add_child(name)
	s.add_label(AppInfo.HOME)
	var text := TextEdit.new()
	text.name = "LicenseText"
	text.editable = false
	text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	text.custom_minimum_size.y = maxf(160.0, get_viewport_rect().size.y - 200.0)
	text.add_theme_font_size_override("font_size", 11)
	text.text = AboutDialog.build_license_text()
	s.body.add_child(text)
	return s


func _sheet(p_title: String) -> MobileSheet:
	var s := MobileSheet.new(p_title)
	add_child(s)
	return s


## 保存していない変更があれば、保存するか確かめてから p_next を呼ぶ（保存先があれば黙って上書きする）
func _guard(p_next: Callable) -> void:
	if not ProjectMgr.is_dirty():
		p_next.call()
		return
	if not ProjectMgr.file_path.is_empty():
		save()
		p_next.call()
		return
	var s := _sheet("保存していない変更があります")
	s.add_button("保存してから続ける", func() -> void: open_save_as(p_next))
	s.add_button("保存しないで続ける", p_next)


func _new_song() -> void:
	ProjectMgr.new_project()
	_toast_text("新しい曲")


## 保存した曲の一覧
func open_list() -> MobileSheet:
	var s := _sheet("曲を開く")
	var files := MobileFiles.list()
	if files.is_empty():
		s.add_label("まだ保存した曲はありません")
	for f in files:
		var date := Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(f), true).substr(0, 16)
		s.add_button("%s   %s" % [f.get_file().get_basename(), date], open_song.bind(f))
	return s


func open_song(p_path: String) -> void:
	var err := ProjectMgr.open_project(p_path)
	_toast_text(err if not err.is_empty() else "開きました: " + p_path.get_file().get_basename())


func save() -> void:
	if ProjectMgr.file_path.is_empty():
		open_save_as()
		return
	_save_to(ProjectMgr.file_path)


## 名前を入れて保存する。p_after は保存できたあとに呼ぶ
func open_save_as(p_after := Callable()) -> MobileSheet:
	var s := _sheet("名前を付けて保存")
	var edit := LineEdit.new()
	edit.name = "NameEdit"
	edit.text = ProjectMgr.file_path.get_file().get_basename() if not ProjectMgr.file_path.is_empty() else MobileFiles.unused_name()
	edit.custom_minimum_size.y = MobileSheet.ITEM_H
	edit.select_all_on_focus = true
	s.body.add_child(edit)
	var ok := func() -> void:
		var path := MobileFiles.path_for(edit.text)
		s.close()
		if FileAccess.file_exists(path) and path != ProjectMgr.file_path:
			var c := _sheet("「%s」はもうあります" % path.get_file().get_basename())
			c.add_button("上書きする", func() -> void:
				if _save_to(path) and p_after.is_valid():
					p_after.call())
			c.add_button("やめる", func() -> void: pass)
			return
		if _save_to(path) and p_after.is_valid():
			p_after.call()
	edit.text_submitted.connect(func(_t: String) -> void: ok.call())
	var b := Button.new()
	b.text = "保存"
	b.custom_minimum_size.y = MobileSheet.ITEM_H
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(ok)
	s.body.add_child(b)
	edit.grab_focus.call_deferred()
	return s


func _save_to(p_path: String) -> bool:
	var err := ProjectMgr.save_project(p_path)
	if err != OK:
		_toast_text("保存できませんでした: " + error_string(err))
		return false
	_toast_text("保存しました: " + p_path.get_file().get_basename())
	return true


## 裏に回る・閉じるときに保存する（まだ名前が無ければ「曲 N」で保存する）
func autosave() -> void:
	if not ProjectMgr.is_dirty():
		return
	var path := ProjectMgr.file_path
	if path.is_empty():
		path = MobileFiles.path_for(MobileFiles.unused_name())
	ProjectMgr.save_project(path)


## 前回の曲を開く
func open_last() -> void:
	var recent := AppSettings.recent_projects()
	if not recent.is_empty() and FileAccess.file_exists(recent[0]):
		if ProjectMgr.open_project(recent[0]).is_empty():
			_toast_text.call_deferred("前回の曲を開きました: " + recent[0].get_file().get_basename())


func _toast_text(p_text: String) -> void:
	if p_text.strip_edges().ends_with(":"):
		p_text = p_text.trim_suffix(": ") + "（ありません）"
	_toast.text = p_text
	_toast.reset_size()
	_toast.position = Vector2((size.x - _toast.size.x) * 0.5, size.y - _toast.size.y - 16)
	if _toast_tween:
		_toast_tween.kill()
	_toast.modulate.a = 1.0
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.8)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.4)
