class_name VoiceEditor
extends VBoxContainer
## 歌を 1 音ずつ直す（下のタブ「歌」）。ツールバー ＋ VoiceView ＋ スクロールバー。
## 対象は選択中のサンプルのチャンネル。直した内容は ChannelData.voice_notes に入る（元の WAV は変えない）。

const TIME_SNAPS := [["なし", 0.0], ["1 拍", 1.0], ["1/2 拍", 0.5], ["1/4 拍", 0.25], ["1/8 拍", 0.125]]

var view: VoiceView
var _title: Label
var _key: OptionButton
var _scale: OptionButton
var _snap: CheckBox
var _reset: Button
var _reset_all: Button
var _join: Button
var _fit_key: Button
var _empty: Label
var _hscroll: HScrollBar
var _vscroll: VScrollBar
var _syncing := false


func _ready() -> void:
	add_theme_constant_override("separation", 4)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	add_child(bar)
	_title = Label.new()
	_title.add_theme_color_override("font_color", AppTheme.ACCENT)
	_title.custom_minimum_size = Vector2(110, 0)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	bar.add_child(_title)
	var play := _button("▶ 試聴", "この歌だけを最初から鳴らす（上のルーラーをクリックすると、そこから）")
	bar.add_child(play)
	var stop := _button("■", "試聴を止める")
	bar.add_child(stop)

	bar.add_child(VSeparator.new())
	_key = OptionButton.new()
	_key.focus_mode = Control.FOCUS_NONE
	_key.tooltip_text = "曲のキー（主音）"
	for i in 12:
		_key.add_item(NoteUtil.NAMES[i], i)
	bar.add_child(_key)
	_scale = OptionButton.new()
	_scale.focus_mode = Control.FOCUS_NONE
	_scale.tooltip_text = "使う音。画面では、その音の行が明るくなる"
	_scale.fit_to_longest_item = false
	_scale.clip_text = true
	_scale.custom_minimum_size = Vector2(112, 0)
	for k in ChannelData.TUNE_SCALES:
		_scale.add_item(ChannelData.TUNE_SCALES[k][0])
	bar.add_child(_scale)
	_fit_key = _button("♪ 近い音に合わせる", "選んだ音（選んでいなければ全部）を、左で選んだ音階の一番近い音にぴったり合わせる。\n歌い方の揺れやしゃくりは残る")
	bar.add_child(_fit_key)

	bar.add_child(VSeparator.new())
	_snap = CheckBox.new()
	_snap.text = "半音に合わせる"
	_snap.button_pressed = true
	_snap.focus_mode = Control.FOCUS_NONE
	_snap.tooltip_text = "オン: 上下にドラッグすると、半音ちょうどの高さに止まる（Alt を押している間は自由）\nオフ: 自由な高さに動かせる"
	bar.add_child(_snap)
	var time_label := Label.new()
	time_label.text = "拍に合わせる"
	time_label.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	bar.add_child(time_label)
	var times := OptionButton.new()
	times.focus_mode = Control.FOCUS_NONE
	times.tooltip_text = "左右のドラッグ（タイミング・長さ）を、曲の拍の線に合わせる"
	for s in TIME_SNAPS:
		times.add_item(s[0])
	bar.add_child(times)

	bar.add_child(VSeparator.new())
	_join = _button("つなぐ", "選んだ音を 1 つにまとめる（1 つだけ選んでいれば次の音と）。\n分けるときは、分けたい所をダブルクリック")
	bar.add_child(_join)
	_reset = _button("選んだ音を戻す", "選んだ音を、歌ったときの高さ・長さに戻す (Delete)")
	bar.add_child(_reset)
	_reset_all = _button("全部戻す", "1 音ずつの直しをすべてやめて、録ったままに戻す")
	bar.add_child(_reset_all)
	var fit := _button("全体を表示", "歌っている所全体が見えるように、表示を合わせる")
	bar.add_child(fit)

	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 0)
	add_child(row)
	view = VoiceView.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(view)
	_vscroll = VScrollBar.new()
	row.add_child(_vscroll)
	_hscroll = HScrollBar.new()
	add_child(_hscroll)
	_empty = Label.new() # 画面の上に重ねる案内
	_empty.set_anchors_preset(Control.PRESET_FULL_RECT)
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view.add_child(_empty)
	var hint := Label.new()
	hint.text = "上下: 音程   左右: タイミング   両端: 長さ   クリック: 聴く   ダブルクリック: 分ける   右クリック: メニュー   空きをドラッグ: 範囲選択   Ctrl+ホイール: ズーム"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	hint.clip_text = true
	add_child(hint)

	play.pressed.connect(view.play_all)
	stop.pressed.connect(view.stop_part)
	_key.item_selected.connect(func(_i: int) -> void: _apply_scale())
	_scale.item_selected.connect(func(_i: int) -> void: _apply_scale())
	_fit_key.pressed.connect(func() -> void: view.snap_to_scale(scale_mask()))
	_snap.toggled.connect(func(on: bool) -> void: view.snap_semitone = on)
	times.item_selected.connect(func(i: int) -> void: view.snap_beats = TIME_SNAPS[i][1])
	_join.pressed.connect(view.join_selection)
	_reset.pressed.connect(view.reset_selection)
	_reset_all.pressed.connect(view.reset_all)
	fit.pressed.connect(view.fit)
	view.selection_changed.connect(_refresh)
	view.view_changed.connect(_refresh)
	_hscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(v, view.scroll_y))
	_vscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(view.scroll_x, v))
	_apply_scale()
	_refresh()


func _button(p_text: String, p_tip: String) -> Button:
	var b := Button.new()
	b.text = p_text
	b.tooltip_text = p_tip
	b.focus_mode = Control.FOCUS_NONE
	return b


## 選んでいる音階の音（bit 0 = C … bit 11 = B）
func scale_mask() -> int:
	var mask := 0
	for i in ChannelData.TUNE_SCALES.values()[_scale.selected][1]:
		mask |= 1 << ((_key.selected + int(i)) % 12)
	return mask


func _apply_scale() -> void:
	_key.disabled = ChannelData.TUNE_SCALES.keys()[_scale.selected] == "chromatic" # すべての音ならキーは関係ない
	view.scale_mask = scale_mask()
	view.queue_redraw()


func _refresh() -> void:
	var ch := view.channel()
	var has := ch != null and not view.notes().is_empty()
	_title.text = "歌: %s" % ch.name if ch else "歌"
	if ch == null:
		_empty.text = "選択中のチャンネルはサンプル（WAV）ではありません。\nマイクで録音した声など、歌の WAV のチャンネルを選んでください"
	else:
		_empty.text = "" if has else "歌の音程が見つかりませんでした。\n伴奏の入っていない、1 人の歌声で使えます"
	_fit_key.disabled = not has
	_reset.disabled = view.selection.is_empty()
	_join.disabled = view.selection.is_empty()
	_reset_all.disabled = ch == null or ch.voice_notes.is_empty()
	_syncing = true
	var g := view.grid_rect()
	_hscroll.max_value = view.content_width()
	_hscroll.page = g.size.x
	_hscroll.value = view.scroll_x
	_vscroll.max_value = view.content_height()
	_vscroll.page = g.size.y
	_vscroll.value = view.scroll_y
	_syncing = false
