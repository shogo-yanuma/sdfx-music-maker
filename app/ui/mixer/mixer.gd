class_name Mixer
extends HBoxContainer
## ミキサーのパネル。左にトラック（マスター＋インサート 1〜32）を横に並べ、右に選択中トラックのエフェクト。

enum StripMenu { RENAME, ROUTE_SELECTED_CHANNEL, CLEAR_EFFECTS, COPY_EFFECTS, PASTE_EFFECTS, AUTO_VOLUME, AUTO_PAN, COLOR_BASE = 100 }

var strips: Array = [] # MixerStrip（autoload に依存する UI クラスなので型は付けない）
var effect_rack: EffectRack
var _menu: PopupMenu
var _menu_index := 0
var _text_dialog: TextInputDialog


func _ready() -> void:
	add_theme_constant_override("separation", 8)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 0)
	scroll.add_child(row)
	for i in SongProject.MIXER_TRACKS:
		var s := MixerStrip.new(i)
		s.rename_requested.connect(_rename)
		s.menu_requested.connect(_open_menu)
		row.add_child(s)
		strips.append(s)
		if i == 0:
			var gap := Control.new()
			gap.custom_minimum_size = Vector2(8, 0)
			row.add_child(gap)

	effect_rack = EffectRack.new()
	effect_rack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(effect_rack)

	_menu = PopupMenu.new()
	_menu.add_item("名前の変更...", StripMenu.RENAME)
	_menu.add_item("選択中のチャンネルをこのトラックへ送る", StripMenu.ROUTE_SELECTED_CHANNEL)
	_menu.add_item("エフェクトをすべてコピー", StripMenu.COPY_EFFECTS)
	_menu.add_item("エフェクトを貼り付け", StripMenu.PASTE_EFFECTS)
	_menu.add_item("エフェクトをすべて外す", StripMenu.CLEAR_EFFECTS)
	_menu.add_separator()
	_menu.add_item("音量のオートメーションを作る", StripMenu.AUTO_VOLUME)
	_menu.add_item("パンのオートメーションを作る", StripMenu.AUTO_PAN)
	var colors := PopupMenu.new()
	colors.name = "Colors"
	for i in AppTheme.CHANNEL_COLORS.size():
		var img := Image.create(14, 14, false, Image.FORMAT_RGB8)
		img.fill(AppTheme.CHANNEL_COLORS[i])
		colors.add_icon_item(ImageTexture.create_from_image(img), "色 %d" % (i + 1), StripMenu.COLOR_BASE + i)
	colors.id_pressed.connect(_on_menu)
	_menu.add_child(colors)
	_menu.add_submenu_node_item("色", colors)
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	_text_dialog = TextInputDialog.new()
	add_child(_text_dialog)

	ProjectMgr.project_replaced.connect(_refresh_strips)
	ProjectMgr.selected_mixer_track_changed.connect(_refresh_strips)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_MIXER or k == ProjectMgr.KIND_CHANNELS:
			_refresh_strips())


func _refresh_strips() -> void:
	for s in strips:
		s.refresh()


func _rename(p_index: int) -> void:
	var t := ProjectMgr.project.mixer_track(p_index)
	_text_dialog.ask("トラック名の変更", t.display_name(p_index), func(n: String) -> void:
		ProjectMgr.rename_mixer_track(p_index, n))


func _open_menu(p_index: int) -> void:
	_menu_index = p_index
	var ch := ProjectMgr.selected_channel()
	var route_i := _menu.get_item_index(StripMenu.ROUTE_SELECTED_CHANNEL)
	_menu.set_item_text(route_i, "選択中のチャンネル（%s）をこのトラックへ送る" % ch.name if ch else "選択中のチャンネルをこのトラックへ送る")
	_menu.set_item_disabled(route_i, ch == null or ch.mixer_track == p_index)
	var fx := ProjectMgr.project.mixer_track(p_index).effects
	_menu.set_item_disabled(_menu.get_item_index(StripMenu.CLEAR_EFFECTS), fx.is_empty())
	_menu.set_item_disabled(_menu.get_item_index(StripMenu.COPY_EFFECTS), fx.is_empty())
	var clip := ProjectMgr.effect_clipboard
	var paste_i := _menu.get_item_index(StripMenu.PASTE_EFFECTS)
	_menu.set_item_disabled(paste_i, clip.is_empty() or fx.size() >= ProjectMgr.MAX_EFFECTS)
	_menu.set_item_text(paste_i, "エフェクトを貼り付け" + ("" if clip.is_empty() else "（%d 個）" % clip.size()))
	_menu.set_item_disabled(_menu.get_item_index(StripMenu.RENAME), p_index == 0)
	UiUtil.popup_at_mouse(_menu, self)


func _on_menu(p_id: int) -> void:
	var i := _menu_index
	if p_id >= StripMenu.COLOR_BASE:
		ProjectMgr.update_mixer_track(i, {"color": AppTheme.CHANNEL_COLORS[p_id - StripMenu.COLOR_BASE]}, "色の変更")
		return
	match p_id:
		StripMenu.RENAME:
			_rename(i)
		StripMenu.ROUTE_SELECTED_CHANNEL:
			var ch := ProjectMgr.selected_channel()
			if ch:
				ProjectMgr.set_channel_mixer_track(ch, i)
		StripMenu.AUTO_VOLUME:
			AutomationUi.create(AutomationTarget.mixer_volume(i))
		StripMenu.AUTO_PAN:
			AutomationUi.create(AutomationTarget.mixer_pan(i))
		StripMenu.COPY_EFFECTS:
			ProjectMgr.copy_effects(ProjectMgr.project.mixer_track(i).effects)
		StripMenu.PASTE_EFFECTS:
			ProjectMgr.paste_effects(i)
			ProjectMgr.select_mixer_track(i)
		StripMenu.CLEAR_EFFECTS:
			var t := ProjectMgr.project.mixer_track(i)
			for e in t.effects.duplicate():
				ProjectMgr.remove_effect(i, e)
