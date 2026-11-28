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
var _channel_label: Label
var _swatch: ColorRect
var _snap: OptionButton
var _hscroll: HScrollBar
var _vscroll: VScrollBar
var _syncing := false


func _ready() -> void:
	add_theme_constant_override("separation", 4)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	add_child(bar)
	_swatch = ColorRect.new()
	_swatch.custom_minimum_size = Vector2(6, 22)
	bar.add_child(_swatch)
	_channel_label = Label.new()
	_channel_label.add_theme_color_override("font_color", AppTheme.TEXT)
	_channel_label.custom_minimum_size = Vector2(180, 0)
	bar.add_child(_channel_label)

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

	var hint := Label.new()
	hint.text = "左: 置く/移動（右端で長さ）  右: 削除  Shift+ドラッグ: 複製  Alt+クリック: 和音を試聴  Ctrl+ドラッグ: 範囲選択  ↑↓: 移調  Ctrl+ホイール: ズーム"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	hint.clip_text = true
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(hint)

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

	view.view_changed.connect(_sync_scrollbars)
	_hscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(v, view.scroll_y))
	_vscroll.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			view.set_scroll(view.scroll_x, v))

	ProjectMgr.selected_channel_changed.connect(_refresh_header)
	ProjectMgr.project_replaced.connect(_refresh_header)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_CHANNELS:
			_refresh_header())
	_apply_snap()
	_refresh_header()


func _apply_snap() -> void:
	var ratio: float = SNAPS[_snap.selected][1]
	var p := ProjectMgr.project
	if ratio < 0.0:
		view.snap_ticks = 0
	elif ratio == 0.0:
		view.snap_ticks = p.ticks_per_bar()
	else:
		view.snap_ticks = maxi(1, roundi(p.ticks_per_beat() * ratio))
	view.last_length = maxi(view.snap_ticks, p.ticks_per_step())


func _refresh_header() -> void:
	var ch := ProjectMgr.selected_channel()
	_channel_label.text = ch.name if ch else "（チャンネル未選択）"
	_swatch.color = ch.color if ch else AppTheme.PANEL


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
