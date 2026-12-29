extends Control
## メイン画面。メニュー・トランスポート・各パネルの配置と、ファイル操作・ショートカットを受け持つ。
##
## ┌ メニュー ─────────────────────────────┐
## ├ トランスポート ───────────────────────┤
## │ブラウザ│ プレイリスト                     │
## │        ├────────────────────────┤
## │        │ [チャンネルラック|ピアノロール|ミキサー] │
## ├ ステータス ──────────────────────────┤

const FILE_FILTER := "*.sfxproj ; SDFX Music Maker プロジェクト"

enum MenuId {
	NEW, OPEN, SAVE, SAVE_AS, EXPORT_AUDIO, IMPORT_MIDI, EXPORT_MIDI, QUIT,
	CLEAR_RECENT,
	UNDO, REDO,
	VIEW_PLAYLIST, VIEW_CHANNEL_RACK, VIEW_PIANO_ROLL, VIEW_MIXER, VIEW_SYNTH, VIEW_AUTOMATION, VIEW_SAMPLE, VIEW_VOICE, VIEW_BROWSER,
	MCP_TOGGLE, MCP_COPY_COMMAND, SOUND_PACKS, RECORD, ABOUT,
}

const TAB_CHANNEL_RACK := 0
const TAB_PIANO_ROLL := 1
const TAB_MIXER := 2
const TAB_SYNTH := 3
const TAB_AUTOMATION := 4
const TAB_SAMPLE := 5
const TAB_VOICE := 6

var _file_menu: PopupMenu
var _recent_menu: PopupMenu
var _edit_menu: PopupMenu
var _view_menu: PopupMenu
var _tools_menu: PopupMenu
var _browser: Control
var _playlist: Control
var _bottom_tabs: TabContainer
var _status: Label
var _file_dialog: FileDialog
var _midi_save_dialog: FileDialog
var _confirm: ConfirmationDialog
var _error_dialog: AcceptDialog
var _after_confirm: Callable # 未保存確認のあとに実行する処理
var _file_dialog_mode := MenuId.OPEN
var export_dialog: ExportDialog
var midi_dialog: MidiImportDialog
var sound_pack_dialog: SoundPackDialog
var about_dialog: AboutDialog
var record_dialog: RecordDialog
var sample_browser: SampleBrowser


func _ready() -> void:
	get_tree().root.theme = AppTheme.build()
	get_tree().auto_accept_quit = false
	_build_layout()
	_build_dialogs()

	get_window().files_dropped.connect(_on_files_dropped)
	ProjectMgr.project_replaced.connect(_update_title)
	ProjectMgr.project_replaced.connect(func() -> void: _hint_missing_packs.call_deferred())
	ProjectMgr.dirty_changed.connect(func(_d: bool) -> void: _update_title())
	UndoMgr.history_changed.connect(_update_edit_menu)
	McpServer.tool_called.connect(func(name: String, ok: bool) -> void:
		set_status("AI（MCP）: %s %s" % [name, "" if ok else "（失敗）"]))
	_update_title()
	_update_edit_menu()
	set_status("Space: 再生/停止   F5: プレイリスト   F6: チャンネルラック   F7: ピアノロール   F9: ミキサー   F10: シンセ   F11: オートメーション   F12: サンプル")
	open_last_project.call_deferred()


# ------------------------------------------------------------
# レイアウト
# ------------------------------------------------------------

func _build_layout() -> void:
	var bg := Panel.new()
	bg.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.BG))
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)

	root.add_child(_build_menu_bar())
	root.add_child(TransportBar.new())

	var hsplit := HSplitContainer.new()
	hsplit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hsplit.split_offset = 0
	root.add_child(hsplit)

	sample_browser = SampleBrowser.new()
	sample_browser.sound_packs_requested.connect(func() -> void: sound_pack_dialog.popup_centered())
	_browser = _wrap_panel(sample_browser)
	_browser.custom_minimum_size = Vector2(220, 0)
	hsplit.add_child(_browser)

	var vsplit := VSplitContainer.new()
	vsplit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hsplit.add_child(vsplit)

	_playlist = _wrap_panel(Playlist.new())
	_playlist.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_playlist.custom_minimum_size = Vector2(0, 160)
	vsplit.add_child(_playlist)

	_bottom_tabs = TabContainer.new()
	_bottom_tabs.custom_minimum_size = Vector2(0, 330)
	_bottom_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vsplit.split_offset = -40 # 下（チャンネルラック）を少し広めに
	_bottom_tabs.focus_mode = Control.FOCUS_NONE
	vsplit.add_child(_bottom_tabs)
	var rack := ChannelRack.new()
	rack.piano_roll_requested.connect(func(ch: ChannelData) -> void:
		ProjectMgr.select_channel(ch.id)
		_show_tab(TAB_PIANO_ROLL))
	_add_tab(rack, "チャンネルラック")
	_add_tab(PianoRoll.new(), "ピアノロール")
	rack.mixer_requested.connect(func(track: int) -> void:
		ProjectMgr.select_mixer_track(track)
		_show_tab(TAB_MIXER))
	_add_tab(Mixer.new(), "ミキサー")
	rack.synth_editor_requested.connect(func(ch: ChannelData) -> void:
		ProjectMgr.select_channel(ch.id)
		_show_tab(TAB_SYNTH))
	_add_tab(SynthEditor.new(), "シンセ")
	_add_tab(AutomationEditor.new(), "オートメーション")
	var sample_editor := SampleEditor.new()
	sample_editor.record_requested.connect(func() -> void: _on_menu(MenuId.RECORD))
	sample_editor.voice_editor_requested.connect(func() -> void: _show_tab(TAB_VOICE))
	sample_editor.vocoder_requested.connect(make_vocoder)
	rack.vocoder_requested.connect(make_vocoder)
	_add_tab(sample_editor, "サンプル")
	_add_tab(VoiceEditor.new(), "歌")
	rack.record_requested.connect(func() -> void: _on_menu(MenuId.RECORD))
	rack.sound_packs_requested.connect(func() -> void: sound_pack_dialog.popup_centered())
	rack.sample_editor_requested.connect(func(ch: ChannelData) -> void:
		ProjectMgr.select_channel(ch.id)
		_show_tab(TAB_SAMPLE))
	ProjectMgr.automation_created.connect(func(_a: AutomationData) -> void:
		_playlist.visible = true
		_show_tab(TAB_AUTOMATION))
	var pl_view = _playlist.find_children("*", "PlaylistView", true, false)[0]
	pl_view.automation_editor_requested.connect(func() -> void: _show_tab(TAB_AUTOMATION))
	pl_view.message.connect(set_status)

	var status_bar := PanelContainer.new()
	status_bar.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL_DARK, 0, Vector4(10, 3, 10, 3)))
	_status = Label.new()
	_status.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_status.add_theme_font_size_override("font_size", 12)
	status_bar.add_child(_status)
	root.add_child(status_bar)


func _build_menu_bar() -> Control:
	var wrap := PanelContainer.new()
	wrap.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL_DARK, 0, Vector4(4, 0, 4, 0)))
	var bar := MenuBar.new()
	bar.flat = true
	# macOS では既定で画面上部のシステムメニューに移るが、Windows と同じくウィンドウ内に出す
	# （最近使ったプロジェクトをメニューを開くたびに作り直しているなど、PopupMenu として動く前提のため）
	bar.prefer_global_menu = false
	wrap.add_child(bar)

	_file_menu = _add_menu(bar, "ファイル")
	_add_item(_file_menu, "新規", MenuId.NEW, KEY_N, true)
	_add_item(_file_menu, "開く...", MenuId.OPEN, KEY_O, true)
	_recent_menu = PopupMenu.new()
	_recent_menu.name = "RecentMenu"
	_recent_menu.id_pressed.connect(_on_recent_menu)
	_file_menu.add_child(_recent_menu)
	_file_menu.add_submenu_node_item("最近使ったプロジェクト", _recent_menu)
	_file_menu.about_to_popup.connect(_rebuild_recent_menu)
	_file_menu.add_separator()
	_add_item(_file_menu, "保存", MenuId.SAVE, KEY_S, true)
	_add_item(_file_menu, "名前を付けて保存...", MenuId.SAVE_AS, KEY_S, true, true)
	_file_menu.add_separator()
	_add_item(_file_menu, "MIDI ファイルを読み込む...", MenuId.IMPORT_MIDI, KEY_I, true)
	_add_item(_file_menu, "音声ファイルに書き出し（OGG / WAV）...", MenuId.EXPORT_AUDIO, KEY_E, true)
	_file_menu.add_item("MIDI ファイルに書き出し...", MenuId.EXPORT_MIDI)
	_file_menu.add_separator()
	_add_item(_file_menu, "終了", MenuId.QUIT, KEY_Q, true)

	_edit_menu = _add_menu(bar, "編集")
	_add_item(_edit_menu, "元に戻す", MenuId.UNDO, KEY_Z, true)
	_add_item(_edit_menu, "やり直し", MenuId.REDO, KEY_Y, true)

	_view_menu = _add_menu(bar, "表示")
	_add_item(_view_menu, "プレイリスト", MenuId.VIEW_PLAYLIST, KEY_F5)
	_add_item(_view_menu, "チャンネルラック", MenuId.VIEW_CHANNEL_RACK, KEY_F6)
	_add_item(_view_menu, "ピアノロール", MenuId.VIEW_PIANO_ROLL, KEY_F7)
	_add_item(_view_menu, "ブラウザ", MenuId.VIEW_BROWSER, KEY_F8)
	_add_item(_view_menu, "ミキサー", MenuId.VIEW_MIXER, KEY_F9)
	_add_item(_view_menu, "シンセ", MenuId.VIEW_SYNTH, KEY_F10)
	_add_item(_view_menu, "オートメーション", MenuId.VIEW_AUTOMATION, KEY_F11)
	_add_item(_view_menu, "サンプル（切り取り・チョップ）", MenuId.VIEW_SAMPLE, KEY_F12)
	_view_menu.add_item("歌（1 音ずつ直す）", MenuId.VIEW_VOICE)

	_tools_menu = _add_menu(bar, "ツール")
	_tools_menu.add_item("マイクで録音...", MenuId.RECORD)
	_tools_menu.add_separator()
	_tools_menu.add_check_item("MCP サーバー（Claude などの AI から操作）", MenuId.MCP_TOGGLE)
	_tools_menu.set_item_tooltip(_tools_menu.get_item_index(MenuId.MCP_TOGGLE), "オンにすると、この PC の AI ツールから曲を編集できるようになります（127.0.0.1 のみ）")
	_tools_menu.add_item("Claude Code への登録コマンドをコピー", MenuId.MCP_COPY_COMMAND)
	_tools_menu.add_separator()
	_tools_menu.add_item("音源の追加（オーケストラ・ギター・ベース）...", MenuId.SOUND_PACKS)
	_tools_menu.about_to_popup.connect(_refresh_tools_menu)

	_add_menu(bar, "ヘルプ").add_item("このアプリについて...", MenuId.ABOUT)
	return wrap


func _add_menu(p_bar: MenuBar, p_title: String) -> PopupMenu:
	var m := PopupMenu.new()
	m.name = p_title
	m.id_pressed.connect(_on_menu)
	p_bar.add_child(m)
	return m


func _add_item(p_menu: PopupMenu, p_label: String, p_id: int, p_key: Key, p_ctrl := false, p_shift := false) -> void:
	p_menu.add_item(p_label, p_id)
	var ev := InputEventKey.new()
	ev.keycode = p_key
	# Ctrl は macOS では Cmd に読み替える（Cmd+S で保存など）
	ev.command_or_control_autoremap = p_ctrl
	ev.shift_pressed = p_shift
	var sc := Shortcut.new()
	sc.events = [ev]
	p_menu.set_item_shortcut(p_menu.get_item_index(p_id), sc, true)


func _wrap_panel(p_content: Control) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.flat(AppTheme.PANEL, 0, Vector4(10, 8, 10, 8)))
	p.add_child(p_content)
	return p


func _add_tab(p_content: Control, p_title: String) -> void:
	var p := _wrap_panel(p_content)
	p.name = p_title
	_bottom_tabs.add_child(p)


func _build_dialogs() -> void:
	export_dialog = ExportDialog.new()
	add_child(export_dialog)
	sound_pack_dialog = SoundPackDialog.new()
	sound_pack_dialog.packs_changed.connect(func() -> void:
		sample_browser.refresh()
		AudioEngine.reload_samples() # 入れた音源を使っているチャンネルを鳴るようにする
		set_status("音源を更新しました。ブラウザに出ています"))
	add_child(sound_pack_dialog)
	about_dialog = AboutDialog.new()
	add_child(about_dialog)
	record_dialog = RecordDialog.new()
	record_dialog.save_requested.connect(save)
	record_dialog.added.connect(func(ch: ChannelData, placed: bool) -> void:
		record_dialog.hide()
		_show_tab(TAB_SAMPLE)
		set_status("録音「%s」を追加しました%s: %s" % [ch.name, "（録った位置に並べました）" if placed else "", ch.sample_path]))
	add_child(record_dialog)
	midi_dialog = MidiImportDialog.new()
	midi_dialog.failed.connect(_show_error)
	midi_dialog.imported.connect(func(plan: Dictionary) -> void:
		set_status("MIDI を読み込みました: チャンネル %d・パターン %d・ノート %d" % [plan.channels.size(), plan.patterns.size(), plan.notes])
		_playlist.visible = true
		_show_tab(TAB_PIANO_ROLL))
	add_child(midi_dialog)
	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.filters = PackedStringArray([FILE_FILTER])
	_file_dialog.file_selected.connect(_on_file_selected)
	_file_dialog.canceled.connect(func() -> void: _after_confirm = Callable())
	add_child(_file_dialog)
	_midi_save_dialog = FileDialog.new()
	_midi_save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_midi_save_dialog.use_native_dialog = true
	_midi_save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_midi_save_dialog.title = "MIDI ファイルに書き出し"
	_midi_save_dialog.filters = PackedStringArray(["*.mid ; MIDI ファイル"])
	_midi_save_dialog.file_selected.connect(export_midi)
	add_child(_midi_save_dialog)

	_confirm = ConfirmationDialog.new()
	_confirm.title = AppInfo.NAME
	_confirm.ok_button_text = "保存する"
	_confirm.cancel_button_text = "キャンセル"
	_confirm.add_button("保存しない", true, "discard")
	_confirm.confirmed.connect(_on_confirm_save)
	_confirm.custom_action.connect(_on_confirm_custom)
	_confirm.canceled.connect(func() -> void: _after_confirm = Callable())
	add_child(_confirm)

	_error_dialog = AcceptDialog.new()
	_error_dialog.title = AppInfo.NAME
	add_child(_error_dialog)


# ------------------------------------------------------------
# メニュー・ショートカット
# ------------------------------------------------------------

func _on_menu(p_id: int) -> void:
	match p_id:
		MenuId.NEW:
			_confirm_discard(ProjectMgr.new_project)
		MenuId.OPEN:
			_confirm_discard(_show_file_dialog.bind(MenuId.OPEN))
		MenuId.SAVE:
			save()
		MenuId.SAVE_AS:
			_show_file_dialog(MenuId.SAVE_AS)
		MenuId.MCP_TOGGLE:
			McpServer.set_enabled(not McpServer.is_running())
			if McpServer.is_running():
				set_status("MCP サーバーを起動しました: %s（ツール →「登録コマンドをコピー」で Claude Code に登録できます）" % McpServer.url())
			elif not McpServer.error.is_empty():
				_show_error(McpServer.error)
			else:
				set_status("MCP サーバーを止めました")
		MenuId.MCP_COPY_COMMAND:
			DisplayServer.clipboard_set(McpServer.claude_command())
			set_status("コピーしました: %s" % McpServer.claude_command())
		MenuId.SOUND_PACKS:
			sound_pack_dialog.popup_centered()
		MenuId.RECORD:
			record_dialog.popup_centered()
		MenuId.ABOUT:
			about_dialog.popup_centered()
		MenuId.IMPORT_MIDI:
			midi_dialog.pick_file()
		MenuId.EXPORT_MIDI:
			if not ProjectMgr.file_path.is_empty():
				_midi_save_dialog.current_dir = ProjectMgr.file_path.get_base_dir()
			_midi_save_dialog.current_file = ProjectMgr.display_name().get_basename() + ".mid"
			_midi_save_dialog.popup_centered_ratio(0.6)
		MenuId.EXPORT_AUDIO:
			if not export_dialog.busy:
				export_dialog.open_audio_export()
		MenuId.QUIT:
			_confirm_discard(get_tree().quit)
		MenuId.UNDO:
			var name := UndoMgr.undo()
			set_status("元に戻す: " + name if not name.is_empty() else "元に戻せる操作はありません")
		MenuId.REDO:
			var name := UndoMgr.redo()
			set_status("やり直し: " + name if not name.is_empty() else "やり直せる操作はありません")
		MenuId.VIEW_PLAYLIST:
			_playlist.visible = not _playlist.visible
		MenuId.VIEW_BROWSER:
			_browser.visible = not _browser.visible
		MenuId.VIEW_CHANNEL_RACK:
			_show_tab(TAB_CHANNEL_RACK)
		MenuId.VIEW_PIANO_ROLL:
			_show_tab(TAB_PIANO_ROLL)
		MenuId.VIEW_MIXER:
			_show_tab(TAB_MIXER)
		MenuId.VIEW_SYNTH:
			_show_tab(TAB_SYNTH)
		MenuId.VIEW_AUTOMATION:
			_show_tab(TAB_AUTOMATION)
		MenuId.VIEW_SAMPLE:
			_show_tab(TAB_SAMPLE)
		MenuId.VIEW_VOICE:
			_show_tab(TAB_VOICE)


const RECENT_ID_BASE := 1000


## ファイルメニューを開くたびに作り直す（他の操作で一覧が変わっていても最新になる）
func _rebuild_recent_menu() -> void:
	_recent_menu.clear()
	var list := AppSettings.recent_projects()
	for i in list.size():
		# 同じファイル名が並んでも区別できるよう、フォルダ名も添える
		var path := list[i]
		_recent_menu.add_item("%d  %s   (%s)" % [i + 1, path.get_file(), path.get_base_dir().get_file()], RECENT_ID_BASE + i)
		_recent_menu.set_item_tooltip(i, path)
	if list.is_empty():
		_recent_menu.add_item("（まだありません）", -1)
		_recent_menu.set_item_disabled(0, true)
	else:
		_recent_menu.add_separator()
		_recent_menu.add_item("履歴を消去", MenuId.CLEAR_RECENT)


func _on_recent_menu(p_id: int) -> void:
	if p_id == MenuId.CLEAR_RECENT:
		AppSettings.clear_recent_projects()
		set_status("最近使ったプロジェクトの履歴を消去しました")
		return
	var list := AppSettings.recent_projects()
	var index := p_id - RECENT_ID_BASE
	if index >= 0 and index < list.size():
		open_recent(list[index])


## 最近使ったプロジェクトを開く。ファイルが無くなっていたら一覧から外す
## 起動直後: 前回開いていた（最後に開いた・保存した）プロジェクトを開く。
## 無くなっていたり読めなかったりしたら新規のまま。開いたファイルのパスを返す（開かなければ空）
func open_last_project() -> String:
	var recent := AppSettings.recent_projects()
	if recent.is_empty():
		return ""
	var path := recent[0]
	if not FileAccess.file_exists(path):
		set_status("前回のプロジェクトが見つからないので、新規で始めました: " + path)
		return ""
	var err := ProjectMgr.open_project(path)
	if not err.is_empty():
		ProjectMgr.new_project()
		set_status("前回のプロジェクトを開けなかったので、新規で始めました（%s）" % err)
		return ""
	set_status("前回のプロジェクトを開きました: " + path)
	return path


func open_recent(p_path: String) -> void:
	if not FileAccess.file_exists(p_path):
		AppSettings.remove_recent_project(p_path)
		_show_error("ファイルが見つかりません。一覧から外しました。
%s" % p_path)
		return
	_confirm_discard(func() -> void:
		var err := ProjectMgr.open_project(p_path)
		if err.is_empty():
			set_status("開きました: " + p_path)
		else:
			_show_error(err))


func _show_tab(p_index: int) -> void:
	_bottom_tabs.visible = true
	_bottom_tabs.current_tab = p_index


## 声のチャンネルからボコーダーを作り、和音を変えられるようピアノロールを開く
func make_vocoder(p_voice: ChannelData) -> void:
	if VocoderSetup.build(p_voice) == null:
		set_status("ミキサーに空いているトラックが無いので、ボコーダーを作れませんでした（声とシンセで 2 つ使います）")
		return
	_show_tab(TAB_PIANO_ROLL)
	if ProjectMgr.current_pattern().notes_for_channel(p_voice.id).is_empty():
		set_status("ボコーダーを作りました。声（%s）のノートをこのパターンに置くと、その間だけシンセが歌います" % p_voice.name)
		return
	set_status("ボコーダーを作りました。▶ で聴けます。ピアノロールの和音を変えると、その高さで歌います。声質などのつまみはミキサー（F9）に")


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	# Ctrl+Shift+Z（macOS は Cmd+Shift+Z）もやり直しとして受け付ける
	if key.keycode == KEY_Z and key.is_command_or_control_pressed() and key.shift_pressed:
		_on_menu(MenuId.REDO)
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_SPACE and not key.is_command_or_control_pressed():
		AudioEngine.toggle_play()
		get_viewport().set_input_as_handled()


## 開いた曲が、まだ入れていない追加音源を使っていたら案内する（その楽器は鳴らないため）
func _hint_missing_packs() -> void:
	var names := missing_packs_for(ProjectMgr.project)
	if not names.is_empty():
		set_status("この曲は「%s」の音源を使っています。ツール → 音源の追加 で入れると鳴ります" % "」「".join(names))


## 曲が使っていて、まだ入っていない追加音源の名前
static func missing_packs_for(p_project: SongProject) -> PackedStringArray:
	var out := PackedStringArray()
	for p in SoundPacks.PACKS:
		if SoundPacks.is_available(p.id):
			continue
		var prefix: String = SoundPacks.RES_ROOT + p.id + "/"
		if p_project.channels.any(func(c: ChannelData) -> bool: return c.sample_path.begins_with(prefix)):
			out.append(p.name)
	return out


func _refresh_tools_menu() -> void:
	var i := _tools_menu.get_item_index(MenuId.MCP_TOGGLE)
	_tools_menu.set_item_checked(i, McpServer.is_running())
	_tools_menu.set_item_text(i, "MCP サーバー（Claude などの AI から操作）" + ("  — %s" % McpServer.url() if McpServer.is_running() else ""))


func _update_edit_menu() -> void:
	_edit_menu.set_item_disabled(_edit_menu.get_item_index(MenuId.UNDO), not UndoMgr.has_undo())
	_edit_menu.set_item_disabled(_edit_menu.get_item_index(MenuId.REDO), not UndoMgr.has_redo())


func set_status(p_text: String) -> void:
	_status.text = p_text


func _update_title() -> void:
	var t := "%s%s - %s" % [ProjectMgr.display_name(), " *" if ProjectMgr.is_dirty() else "", AppInfo.full_name()]
	get_window().title = t


# ------------------------------------------------------------
# ファイル操作
# ------------------------------------------------------------

## 保存できたら true。保存先が未定ならダイアログを出して false を返す
func save() -> bool:
	if ProjectMgr.file_path.is_empty():
		_show_file_dialog(MenuId.SAVE_AS)
		return false
	var err := ProjectMgr.save_project()
	if err != OK:
		_show_error("保存できませんでした: %s" % error_string(err))
		return false
	set_status("保存しました: " + ProjectMgr.file_path)
	return true


func _show_file_dialog(p_mode: MenuId) -> void:
	_file_dialog_mode = p_mode
	if p_mode == MenuId.OPEN:
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.title = "プロジェクトを開く"
	else:
		_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		_file_dialog.title = "名前を付けて保存"
		_file_dialog.current_file = ProjectMgr.display_name()
	_file_dialog.popup_centered_ratio(0.6)


func _on_file_selected(p_path: String) -> void:
	if _file_dialog_mode == MenuId.OPEN:
		var err := ProjectMgr.open_project(p_path)
		if not err.is_empty():
			_show_error(err)
		else:
			set_status("開きました: " + p_path)
	else:
		var path := p_path if p_path.get_extension() == "sfxproj" else p_path + ".sfxproj"
		var err := ProjectMgr.save_project(path)
		if err != OK:
			_show_error("保存できませんでした: %s" % error_string(err))
		else:
			set_status("保存しました: " + path)
			if _after_confirm.is_valid():
				var next := _after_confirm
				_after_confirm = Callable()
				next.call()


## 曲（SONG の並び）を MIDI ファイルに書き出す
func export_midi(p_path: String) -> void:
	var r := MidiWriter.write(ProjectMgr.project, p_path)
	if not r.ok:
		_show_error("MIDI ファイルに書き出せませんでした: " + r.error)
		return
	set_status("MIDI ファイルに書き出しました: %s（トラック %d・ノート %d）" % [r.path, r.tracks, r.notes])


func _show_error(p_text: String) -> void:
	_error_dialog.dialog_text = p_text
	_error_dialog.popup_centered()


## 未保存の変更があれば確認してから p_then を実行する
func _confirm_discard(p_then: Callable) -> void:
	if not ProjectMgr.is_dirty():
		p_then.call()
		return
	_after_confirm = p_then
	_confirm.dialog_text = "%s への変更を保存しますか？" % ProjectMgr.display_name()
	_confirm.popup_centered()


func _on_confirm_save() -> void:
	# 保存先が決まっていない場合は、ファイルダイアログで保存できた後に続きを実行する
	if save() and _after_confirm.is_valid():
		var next := _after_confirm
		_after_confirm = Callable()
		next.call()


func _on_confirm_custom(p_action: StringName) -> void:
	if p_action == &"discard":
		_confirm.hide()
		var next := _after_confirm
		_after_confirm = Callable()
		if next.is_valid():
			next.call()


## エクスプローラーからのドロップ。.sfxproj なら開き、WAV ならチャンネルとして追加する
func _on_files_dropped(p_files: PackedStringArray) -> void:
	for f in p_files:
		if f.get_extension().to_lower() == "sfxproj":
			_confirm_discard(func() -> void:
				var err := ProjectMgr.open_project(f)
				if not err.is_empty():
					_show_error(err))
			return
	for f in p_files:
		if MidiImportDialog.is_midi_file(f):
			midi_dialog.open_path(f)
			return
	var added := 0
	for f in p_files:
		if SampleBrowser.is_sample_file(f):
			ProjectMgr.add_channel(SampleBrowser.display_name(f), f)
			added += 1
	if added > 0:
		_show_tab(TAB_CHANNEL_RACK)
		set_status("%d 個のサンプルをチャンネルに追加しました" % added)
	else:
		set_status("対応していないファイルです（WAV・.mid・.sfxproj に対応）")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_confirm_discard(get_tree().quit)
