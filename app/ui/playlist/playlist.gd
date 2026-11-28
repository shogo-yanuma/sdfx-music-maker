class_name Playlist
extends HBoxContainer
## プレイリストのパネル。左にパターン一覧、右にツールバー＋ PlaylistView ＋ スクロールバー。

enum PatternMenu { RENAME, DUPLICATE, DELETE }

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
var _pattern_menu: PopupMenu
var _menu_pattern: PatternData
var _text_dialog: TextInputDialog
var _snap: OptionButton
var _follow: CheckBox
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
	_hscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(v, view.scroll_y))
	_vscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(view.scroll_x, v))

	_pattern_menu = PopupMenu.new()
	_pattern_menu.add_item("名前の変更...", PatternMenu.RENAME)
	_pattern_menu.add_item("複製", PatternMenu.DUPLICATE)
	_pattern_menu.add_separator()
	_pattern_menu.add_item("削除", PatternMenu.DELETE)
	_pattern_menu.id_pressed.connect(_on_pattern_menu)
	add_child(_pattern_menu)
	_text_dialog = TextInputDialog.new()
	add_child(_text_dialog)

	ProjectMgr.project_replaced.connect(_refresh_patterns)
	ProjectMgr.current_pattern_changed.connect(_refresh_patterns)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_PATTERNS:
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
	_pattern_list = VBoxContainer.new()
	_pattern_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pattern_list.add_theme_constant_override("separation", 3)
	scroll.add_child(_pattern_list)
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

	var hint := Label.new()
	hint.text = "左: 置く/移動（右端で長さ）  右: 削除  Shift+ドラッグ: 複製  ルーラー: クリックで開始位置／ドラッグでループ範囲（右クリックで解除）  SONG で再生"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	hint.clip_text = true
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(hint)
	return bar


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
		b.tooltip_text = "%s（%d 小節）\nクリック: 選択（プレイリストに置くパターン）/ 右クリック: メニュー" % [pat.name, pat.length_bars]
		var selected := pat.id == ProjectMgr.current_pattern_id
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
				_pattern_menu.set_item_disabled(_pattern_menu.get_item_index(PatternMenu.DELETE), ProjectMgr.project.patterns.size() <= 1)
				UiUtil.popup_at_mouse(_pattern_menu, self)
				b.accept_event())
		_pattern_list.add_child(b)


func _on_pattern_menu(p_id: int) -> void:
	var pat := _menu_pattern
	if pat == null:
		return
	match p_id:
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
