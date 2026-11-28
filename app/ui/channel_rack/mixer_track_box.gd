class_name MixerTrackBox
extends Control
## チャンネルラックの行にある「送り先のミキサートラック番号」。
## クリックでトラックの一覧（名前つき）を出して選ぶ。上下ドラッグ・ホイールは慣れた人向けの近道。

signal open_mixer_requested

const DRAG_PIXELS_PER_STEP := 8.0
const MENU_OPEN_MIXER := 1000

var channel: ChannelData
var menu: PopupMenu ## クリックで出すトラックの一覧（テストから参照する）
var _dragging := false
var _moved := false
var _drag_start_y := 0.0
var _drag_start_track := 0
var _shown_track := 0 # ドラッグ中は確定前の番号を表示する


func _init(p_channel: ChannelData) -> void:
	channel = p_channel
	custom_minimum_size = Vector2(30, 34)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	focus_mode = Control.FOCUS_NONE


func refresh() -> void:
	_shown_track = channel.mixer_track
	var t := ProjectMgr.project.mixer_track(channel.mixer_track)
	tooltip_text = "ミキサーの送り先: %s %s\nクリック: 一覧から選ぶ（近道: ホイール / 上下ドラッグ）" % [
		"マスター" if channel.mixer_track == 0 else "インサート %d" % channel.mixer_track,
		"" if channel.mixer_track == 0 else "(%s)" % t.display_name(channel.mixer_track)]
	queue_redraw()


func _draw() -> void:
	var t := ProjectMgr.project.mixer_track(_shown_track)
	var r := Rect2(Vector2(0, 4), Vector2(size.x, size.y - 8))
	draw_rect(r, AppTheme.PANEL_DARK)
	if _shown_track > 0:
		draw_rect(Rect2(r.position.x, r.end.y - 3, r.size.x, 3), t.color)
	var text := "M" if _shown_track == 0 else str(_shown_track)
	var col := AppTheme.ACCENT if _dragging and _moved else (AppTheme.TEXT_DIM if _shown_track == 0 else AppTheme.TEXT)
	draw_string(get_theme_default_font(), Vector2(0, size.y * 0.5 + 5), text, HORIZONTAL_ALIGNMENT_CENTER, size.x - 6, 13, col)
	# 一覧が出ることを示す小さな ▼
	var ax := size.x - 7.0
	var ay := size.y * 0.5
	draw_colored_polygon(PackedVector2Array([Vector2(ax - 3, ay - 1), Vector2(ax + 3, ay - 1), Vector2(ax, ay + 3)]), AppTheme.TEXT_DIM)


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb:
		match mb.button_index:
			MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_dragging = true
					_moved = false
					_drag_start_y = mb.position.y
					_drag_start_track = channel.mixer_track
				elif _dragging:
					_dragging = false
					if not _moved:
						open_menu()
					elif _shown_track != channel.mixer_track:
						ProjectMgr.set_channel_mixer_track(channel, _shown_track)
						ProjectMgr.select_mixer_track(_shown_track)
					refresh()
				accept_event()
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					var d := 1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1
					var nt := clampi(channel.mixer_track + d, 0, SongProject.MIXER_TRACKS - 1)
					ProjectMgr.set_channel_mixer_track(channel, nt)
					ProjectMgr.select_mixer_track(nt)
				accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _dragging:
		var steps := roundi((_drag_start_y - mm.position.y) / DRAG_PIXELS_PER_STEP)
		var nt := clampi(_drag_start_track + steps, 0, SongProject.MIXER_TRACKS - 1)
		if nt != _drag_start_track:
			_moved = true
		if nt != _shown_track:
			_shown_track = nt
			queue_redraw()
		accept_event()


## トラックの一覧を出す。各行は「番号  名前」で、今の送り先にチェック。ほかのチャンネルが使っていれば括弧で添える
func open_menu() -> void:
	if menu == null:
		menu = PopupMenu.new()
		menu.id_pressed.connect(_on_menu)
		add_child(menu)
	menu.clear()
	menu.add_item("ミキサーで表示", MENU_OPEN_MIXER)
	menu.add_separator("送り先")
	var p := ProjectMgr.project
	for i in SongProject.MIXER_TRACKS:
		var t := p.mixer_track(i)
		var label := "M   マスター" if i == 0 else "%d   %s" % [i, t.display_name(i)]
		var others := []
		for c in p.channels_on_track(i):
			if c != channel:
				others.append(c.name)
		if not others.is_empty():
			label += "  （%s）" % "、".join(others)
		var img := Image.create(12, 12, false, Image.FORMAT_RGB8)
		img.fill(t.color if i > 0 else AppTheme.TEXT_DIM)
		menu.add_icon_radio_check_item(ImageTexture.create_from_image(img), label, i)
		menu.set_item_checked(menu.get_item_index(i), i == channel.mixer_track)
	UiUtil.popup_at_mouse(menu, self)


func _on_menu(p_id: int) -> void:
	if p_id == MENU_OPEN_MIXER:
		open_mixer_requested.emit()
		return
	ProjectMgr.set_channel_mixer_track(channel, p_id)
	ProjectMgr.select_mixer_track(p_id)
	refresh()
