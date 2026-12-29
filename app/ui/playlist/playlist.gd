class_name Playlist
extends HBoxContainer
## プレイリストのパネル。左にパターン一覧、右にツールバー＋ PlaylistView ＋ スクロールバー。

enum PatternMenu { RENAME, DUPLICATE, DELETE, MOVE_UP, MOVE_DOWN, COLOR_BASE = 100 }
enum AutoMenu { EDIT, RENAME, DELETE }

const SNAPS := [
	# [表示名, 1 拍に対する割合。0 = 1 小節、負 = なし]
	["1 小節", 0.0],
	["1 拍", 1.0],
	["1/2 拍", 0.5],
	["1/4 拍", 0.25],
	["なし", -1.0],
]

var view: PlaylistView
var _pattern_list: VBoxContainer
var _auto_list: VBoxContainer
var _auto_menu: PopupMenu
var _menu_auto: AutomationData
var _pattern_menu: PopupMenu
var _menu_pattern: PatternData
var _drop_marker: ColorRect # パターンをドラッグしているときの落とす位置の線
var _text_dialog: TextInputDialog
var _snap: OptionButton
var _follow: CheckBox
var _select: Button
var _split: Button
var _join: Button
var _hscroll: HScrollBar
var _vscroll: VScrollBar
var _syncing := false


func _ready() -> void:
	add_theme_constant_override("separation", 8)
	add_child(_build_pattern_panel())

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 4)
	add_child(right)
	right.add_child(_build_toolbar())

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 0)
	right.add_child(body)
	view = PlaylistView.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(view)
	_vscroll = VScrollBar.new()
	body.add_child(_vscroll)
	_hscroll = HScrollBar.new()
	right.add_child(_hscroll)

	view.view_changed.connect(_sync_scrollbars)
	_split.toggled.connect(func(on: bool) -> void: view.split_tool = on)
	_select.toggled.connect(func(on: bool) -> void: view.select_tool = on)
	view.select_tool_changed.connect(func(on: bool) -> void: _select.set_pressed_no_signal(on))
	_join.pressed.connect(view.join_selection)
	view.split_tool_changed.connect(func(on: bool) -> void: _split.set_pressed_no_signal(on))
	view.selection_changed.connect(_refresh_join)
	_refresh_join()
	_hscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(v, view.scroll_y))
	_vscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(view.scroll_x, v))

	_pattern_menu = PopupMenu.new()
	_pattern_menu.add_item("名前の変更...", PatternMenu.RENAME)
	_pattern_menu.add_item("複製", PatternMenu.DUPLICATE)
	var colors := PopupMenu.new()
	colors.name = "PatternColors"
	for i in AppTheme.CHANNEL_COLORS.size():
		var img := Image.create(14, 14, false, Image.FORMAT_RGB8)
		img.fill(AppTheme.CHANNEL_COLORS[i])
		colors.add_icon_item(ImageTexture.create_from_image(img), "色 %d" % (i + 1), PatternMenu.COLOR_BASE + i)
	colors.id_pressed.connect(_on_pattern_menu)
	_pattern_menu.add_child(colors)
	_pattern_menu.add_submenu_node_item("色", colors)
	_pattern_menu.add_separator()
	_pattern_menu.add_item("上へ移動", PatternMenu.MOVE_UP)
	_pattern_menu.add_item("下へ移動", PatternMenu.MOVE_DOWN)
	_pattern_menu.add_separator()
	_pattern_menu.add_item("削除", PatternMenu.DELETE)
	_pattern_menu.id_pressed.connect(_on_pattern_menu)
	add_child(_pattern_menu)
	_text_dialog = TextInputDialog.new()
	add_child(_text_dialog)
	_auto_menu = PopupMenu.new()
	_auto_menu.add_item("編集", AutoMenu.EDIT)
	_auto_menu.add_item("名前の変更...", AutoMenu.RENAME)
	_auto_menu.add_separator()
	_auto_menu.add_item("削除", AutoMenu.DELETE)
	_auto_menu.id_pressed.connect(_on_auto_menu)
	add_child(_auto_menu)
	ProjectMgr.playlist_brush_changed.connect(_refresh_patterns)
	ProjectMgr.selected_automation_changed.connect(_refresh_patterns)

	ProjectMgr.project_replaced.connect(_refresh_patterns)
	ProjectMgr.current_pattern_changed.connect(_refresh_patterns)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_PATTERNS or k == ProjectMgr.KIND_AUTOMATION:
			_refresh_patterns())
	_apply_snap()
	_refresh_patterns()


func _build_pattern_panel() -> Control:
	var v := VBoxContainer.new()
	v.custom_minimum_size = Vector2(150, 0)
	var head := HBoxContainer.new()
	v.add_child(head)
	var title := Label.new()
	title.text = "パターン"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	head.add_child(title)
	var add := Button.new()
	add.text = "+"
	add.tooltip_text = "新しいパターンを追加"
	add.focus_mode = Control.FOCUS_NONE
	add.pressed.connect(ProjectMgr.add_pattern)
	head.add_child(add)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var lists := VBoxContainer.new()
	lists.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(lists)
	_pattern_list = VBoxContainer.new()
	_pattern_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pattern_list.add_theme_constant_override("separation", 3)
	lists.add_child(_pattern_list)
	var auto_title := Label.new()
	auto_title.text = "オートメーション"
	auto_title.tooltip_text = "つまみやフェーダーを右クリック →「オートメーションを作る」で増やせます"
	auto_title.mouse_filter = Control.MOUSE_FILTER_PASS
	auto_title.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	lists.add_child(auto_title)
	_auto_list = VBoxContainer.new()
	_auto_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_auto_list.add_theme_constant_override("separation", 3)
	lists.add_child(_auto_list)
	return v


func _build_toolbar() -> Control:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	var title := Label.new()
	title.text = "プレイリスト"
	title.add_theme_color_override("font_color", AppTheme.ACCENT)
	bar.add_child(title)

	var snap_label := Label.new()
	snap_label.text = "  スナップ"
	snap_label.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	bar.add_child(snap_label)
	_snap = OptionButton.new()
	_snap.focus_mode = Control.FOCUS_NONE
	for i in SNAPS.size():
		_snap.add_item(SNAPS[i][0], i)
	_snap.select(0)
	_snap.item_selected.connect(func(_i: int) -> void: _apply_snap())
	bar.add_child(_snap)

	_follow = CheckBox.new()
	_follow.text = "再生位置を追う"
	_follow.button_pressed = true
	_follow.focus_mode = Control.FOCUS_NONE
	_follow.toggled.connect(func(on: bool) -> void: view.follow_playhead = on)
	bar.add_child(_follow)

	bar.add_child(VSeparator.new())
	_select = Button.new()
	_select.text = "⬚ 選択"
	_select.toggle_mode = true
	_select.focus_mode = Control.FOCUS_NONE
	_select.tooltip_text = "選択 (B): オンにすると、空いた所をドラッグして範囲選択（Shift で今の選択に足す）。\n選んだクリップはまとめてドラッグで移動・Delete で削除・結合できる。P か、もう一度押すと置くツールに戻る\n（オフのままでも Ctrl+ドラッグで範囲選択できる）"
	_select.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
	_select.add_theme_color_override("font_hover_pressed_color", AppTheme.ACCENT)
	bar.add_child(_select)
	_split = Button.new()
	_split.text = "✂ 分割"
	_split.toggle_mode = true
	_split.focus_mode = Control.FOCUS_NONE
	_split.tooltip_text = "分割 (C): オンにしてクリップをクリックすると、その位置（スナップに合わせる）で 2 つのパターンに分ける。\n選んだクリップが複数あれば、クリックした位置にかかるものをまとめて分ける。Esc か、もう一度押すと終わる"
	_split.add_theme_color_override("font_pressed_color", AppTheme.ACCENT)
	_split.add_theme_color_override("font_hover_pressed_color", AppTheme.ACCENT)
	bar.add_child(_split)
	_join = Button.new()
	_join.text = "結合"
	_join.focus_mode = Control.FOCUS_NONE
	_join.tooltip_text = "選んだクリップのうち、同じトラックで横に並んだものを 1 つのパターンにまとめる（間の空きは休みになる）。\n⬚ 選択ツールのドラッグ、Ctrl+ドラッグか Ctrl+クリックで選ぶ"
	bar.add_child(_join)

	var hint := Label.new()
	hint.text = "左: 置く/移動（右端で長さ）  右: 削除  Shift+ドラッグ: 複製  Ctrl+ドラッグ: 範囲選択  ルーラー: クリックで開始位置／ドラッグでループ範囲（右クリックで解除）  SONG で再生"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	hint.clip_text = true
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(hint)
	return bar


## 結合できるのは、同じトラックのパターンのクリップを 2 つ以上選んでいるとき
func _refresh_join() -> void:
	var per_track := {}
	for c in view.selection:
		if not c.is_automation():
			per_track[c.track] = per_track.get(c.track, 0) + 1
	_join.disabled = not per_track.values().any(func(n: int) -> bool: return n >= 2)


func _apply_snap() -> void:
	var ratio: float = SNAPS[_snap.selected][1]
	var p := ProjectMgr.project
	if ratio < 0.0:
		view.snap_ticks = 0
	elif ratio == 0.0:
		view.snap_ticks = p.ticks_per_bar()
	else:
		view.snap_ticks = maxi(1, roundi(p.ticks_per_beat() * ratio))


func _refresh_patterns() -> void:
	for c in _pattern_list.get_children():
		_pattern_list.remove_child(c)
		c.queue_free()
	for pat in ProjectMgr.project.patterns:
		var b := Button.new()
		b.text = pat.name
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = "%s（%d 小節）\nクリック: 選択（プレイリストに置くパターン）/ ドラッグ: 並べ替え / 右クリック: 色・名前などのメニュー" % [pat.name, pat.length_bars]
		var selected := pat.id == ProjectMgr.playlist_brush_id
		var box := AppTheme.flat(AppTheme.PANEL_HEADER.lightened(0.15) if selected else AppTheme.PANEL_HEADER, 3, Vector4(10, 4, 6, 4))
		box.border_width_left = 5
		box.border_color = pat.color
		for s in ["normal", "hover", "pressed"]:
			b.add_theme_stylebox_override(s, box)
		if selected:
			b.add_theme_color_override("font_color", AppTheme.ACCENT)
		b.pressed.connect(ProjectMgr.select_pattern.bind(pat.id))
		b.gui_input.connect(func(e: InputEvent) -> void:
			var mb := e as InputEventMouseButton
			if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
				_menu_pattern = pat
				var idx := ProjectMgr.project.patterns.find(pat)
				_pattern_menu.set_item_disabled(_pattern_menu.get_item_index(PatternMenu.DELETE), ProjectMgr.project.patterns.size() <= 1)
				_pattern_menu.set_item_disabled(_pattern_menu.get_item_index(PatternMenu.MOVE_UP), idx <= 0)
				_pattern_menu.set_item_disabled(_pattern_menu.get_item_index(PatternMenu.MOVE_DOWN), idx >= ProjectMgr.project.patterns.size() - 1)
				UiUtil.popup_at_mouse(_pattern_menu, self)
				b.accept_event())
		b.set_drag_forwarding(_pattern_drag_data.bind(pat, b), _can_drop_pattern.bind(b), _drop_pattern.bind(b))
		_pattern_list.add_child(b)


	_refresh_automations()


func _refresh_automations() -> void:
	for c in _auto_list.get_children():
		_auto_list.remove_child(c)
		c.queue_free()
	var p := ProjectMgr.project
	if p.automations.is_empty():
		var hint := Label.new()
		hint.text = "（なし）\nつまみを右クリック →\n「オートメーションを作る」"
		hint.add_theme_font_size_override("font_size", 11)
		hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
		_auto_list.add_child(hint)
	for a in p.automations:
		var b := Button.new()
		b.text = "〜 " + a.name
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = "%s\n対象: %s\nクリック: 選択して編集（プレイリストに置くもの）/ 右クリック: メニュー" % [a.name, AutomationTarget.label(p, a.target)]
		var selected := a.id == ProjectMgr.playlist_brush_id
		var box := AppTheme.flat(AppTheme.PANEL_HEADER.lightened(0.15) if selected else AppTheme.PANEL_HEADER, 3, Vector4(10, 4, 6, 4))
		box.border_width_left = 5
		box.border_color = a.color
		for s in ["normal", "hover", "pressed"]:
			b.add_theme_stylebox_override(s, box)
		if selected:
			b.add_theme_color_override("font_color", AppTheme.ACCENT)
		b.pressed.connect(func() -> void:
			ProjectMgr.select_automation(a.id)
			view.automation_editor_requested.emit())
		b.gui_input.connect(func(e: InputEvent) -> void:
			var mb := e as InputEventMouseButton
			if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
				_menu_auto = a
				UiUtil.popup_at_mouse(_auto_menu, self)
				b.accept_event())
		_auto_list.add_child(b)


func _on_auto_menu(p_id: int) -> void:
	var a := _menu_auto
	if a == null:
		return
	match p_id:
		AutoMenu.EDIT:
			ProjectMgr.select_automation(a.id)
			view.automation_editor_requested.emit()
		AutoMenu.RENAME:
			_text_dialog.ask("オートメーション名の変更", a.name, func(t: String) -> void: ProjectMgr.rename_automation(a, t))
		AutoMenu.DELETE:
			ProjectMgr.delete_automation(a)


# ---- パターンのドラッグで並べ替え ----

func _pattern_drag_data(_pos: Vector2, p_pattern: PatternData, p_button: Button) -> Variant:
	var preview := Label.new()
	preview.text = "  " + p_pattern.name
	preview.add_theme_color_override("font_color", AppTheme.ACCENT)
	p_button.set_drag_preview(preview)
	return {"type": "pattern_order", "pattern": p_pattern}


## 落とす位置（一覧の何番目に入れるか）。ボタンの上半分なら前、下半分なら後ろ
func _drop_index(p_pos: Vector2, p_button: Button) -> int:
	var i := ProjectMgr.project.patterns.find(_button_pattern(p_button))
	return i + (1 if p_pos.y > p_button.size.y * 0.5 else 0)


func _button_pattern(p_button: Button) -> PatternData:
	var i := _pattern_list.get_children().filter(func(c: Node) -> bool: return c is Button).find(p_button)
	return ProjectMgr.project.patterns[i] if i >= 0 and i < ProjectMgr.project.patterns.size() else null


func _can_drop_pattern(p_pos: Vector2, p_data: Variant, p_button: Button) -> bool:
	if not (p_data is Dictionary and p_data.get("type") == "pattern_order"):
		return false
	_show_drop_marker(_drop_index(p_pos, p_button))
	return true


func _drop_pattern(p_pos: Vector2, p_data: Variant, p_button: Button) -> void:
	_hide_drop_marker()
	var pat: PatternData = p_data.pattern
	var to := _drop_index(p_pos, p_button)
	if ProjectMgr.project.patterns.find(pat) < to:
		to -= 1 # 自分を抜いた後の位置
	ProjectMgr.move_pattern(pat, to)


func _show_drop_marker(p_index: int) -> void:
	if _drop_marker == null:
		_drop_marker = ColorRect.new()
		_drop_marker.color = AppTheme.ACCENT
		_drop_marker.custom_minimum_size = Vector2(0, 3)
		_drop_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _drop_marker.get_parent() != _pattern_list:
		_pattern_list.add_child(_drop_marker)
	# 線を除いたボタンの並びで p_index の位置へ
	var buttons := _pattern_list.get_children().filter(func(c: Node) -> bool: return c is Button)
	var target: int = (buttons[p_index] as Node).get_index() if p_index < buttons.size() else _pattern_list.get_child_count()
	if _drop_marker.get_index() < target:
		target -= 1
	_pattern_list.move_child(_drop_marker, clampi(target, 0, _pattern_list.get_child_count() - 1))


func _hide_drop_marker() -> void:
	if _drop_marker and _drop_marker.get_parent():
		_drop_marker.get_parent().remove_child(_drop_marker)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		_hide_drop_marker()


func _on_pattern_menu(p_id: int) -> void:
	var pat := _menu_pattern
	if pat == null:
		return
	if p_id >= PatternMenu.COLOR_BASE:
		ProjectMgr.set_pattern_color(pat, AppTheme.CHANNEL_COLORS[p_id - PatternMenu.COLOR_BASE])
		return
	match p_id:
		PatternMenu.MOVE_UP:
			ProjectMgr.move_pattern(pat, ProjectMgr.project.patterns.find(pat) - 1)
		PatternMenu.MOVE_DOWN:
			ProjectMgr.move_pattern(pat, ProjectMgr.project.patterns.find(pat) + 1)
		PatternMenu.RENAME:
			_text_dialog.ask("パターン名の変更", pat.name, func(t: String) -> void: ProjectMgr.rename_pattern(pat, t))
		PatternMenu.DUPLICATE:
			ProjectMgr.duplicate_pattern(pat)
		PatternMenu.DELETE:
			ProjectMgr.delete_pattern(pat)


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
