class_name ExportDialog
extends ConfirmationDialog
## 「ファイル → 音声ファイルに書き出し」。保存先・形式（OGG / WAV / KSH）・音質を選び、曲全体を描画して保存する。
## KSH は OGG と、それを参照する譜面の土台（.ksh）。譜面が既にあれば上書きせず、OGG だけ書き直して知らせる。
## 描画中は進み具合を出し、終わったら結果（フォルダを開くボタンつき）を出す。
## 保存先のフォルダと音質は PC ごとの設定（AppSettings の "export"）に残す。

signal export_finished(result: Dictionary)

var _path: LineEdit
var _format: OptionButton
var _quality: OptionButton
var _tempo_list: CheckBox ## テンポの切り替え表（.txt）も書き出す
var _note: Label
var _file_dialog: FileDialog

var _progress_dialog: AcceptDialog
var _progress: ProgressBar
var _progress_label: Label
var _open_folder: Button
var _last_folder := ""
var busy := false


func _init() -> void:
	title = "音声ファイルに書き出し"
	ok_button_text = "書き出す"
	cancel_button_text = "キャンセル"
	min_size = Vector2i(600, 0)
	wrap_controls = true


func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	var intro := Label.new()
	intro.text = "曲全体（プレイリストの最後のクリップまで＋残響）を描画して、1 つの音声ファイルに保存します。"
	intro.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size = Vector2(560, 0)
	v.add_child(intro)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	v.add_child(grid)

	grid.add_child(_label("保存先"))
	var ph := HBoxContainer.new()
	_path = LineEdit.new()
	_path.custom_minimum_size = Vector2(400, 0)
	_path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path.text_changed.connect(func(_t: String) -> void: _sync_format_from_path())
	ph.add_child(_path)
	var pick := Button.new()
	pick.text = "選ぶ..."
	pick.pressed.connect(func() -> void:
		_file_dialog.current_path = _path.text
		_file_dialog.popup_centered_ratio(0.6))
	ph.add_child(pick)
	grid.add_child(ph)

	grid.add_child(_label("形式"))
	_format = OptionButton.new()
	_format.add_item("OGG Vorbis（小さい・ゲームやネット向け）")
	_format.add_item("WAV 16bit（無圧縮・編集向け）")
	_format.add_item("KSH（OGG ＋ 譜面の土台。K-Shoot MANIA 形式・テンポの切り替え入り）")
	_format.item_selected.connect(func(_i: int) -> void: _apply_format_to_path())
	grid.add_child(_format)

	grid.add_child(_label("音質（OGG）"))
	_quality = OptionButton.new()
	for q in AudioExporter.QUALITIES:
		_quality.add_item(q[0])
	grid.add_child(_quality)

	grid.add_child(_label("テンポ"))
	_tempo_list = CheckBox.new()
	_tempo_list.text = "テンポの切り替え表も書き出す（%s）" % TempoReport.SUFFIX
	_tempo_list.tooltip_text = "BPM が変わる位置（小節:拍）と時刻（秒）の一覧を、音声ファイルの隣にテキストで保存します。譜面づくりなどに"
	_tempo_list.toggled.connect(func(_on: bool) -> void: _update_note())
	grid.add_child(_tempo_list)

	_note = Label.new()
	_note.add_theme_font_size_override("font_size", 12)
	_note.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(560, 0) # 幅が無いと折り返しの計算で縦に伸びる
	v.add_child(_note)

	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_file_dialog.filters = PackedStringArray(["*.ogg ; OGG Vorbis", "*.wav ; WAV（16bit）", "*.ksh ; KSH（OGG ＋ 譜面の土台）"])
	_file_dialog.file_selected.connect(func(p: String) -> void:
		_path.text = p
		_sync_format_from_path())
	add_child(_file_dialog)

	_progress_dialog = AcceptDialog.new()
	_progress_dialog.title = "書き出し"
	_progress_dialog.min_size = Vector2i(460, 0)
	var pv := VBoxContainer.new()
	_progress_label = Label.new()
	_progress_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_progress_label.custom_minimum_size = Vector2(440, 0)
	pv.add_child(_progress_label)
	_progress = ProgressBar.new()
	_progress.max_value = 1.0
	_progress.step = 0.001
	pv.add_child(_progress)
	_progress_dialog.add_child(pv)
	_open_folder = _progress_dialog.add_button("フォルダを開く", false, "open_folder")
	_progress_dialog.custom_action.connect(func(a: StringName) -> void:
		if a == &"open_folder" and not _last_folder.is_empty():
			OS.shell_open(_last_folder))
	add_child(_progress_dialog)

	confirmed.connect(func() -> void:
		var path := AudioExporter.normalize_path(_path.text.strip_edges())
		AppSettings.set_value("export", "audio_dir", path.get_base_dir())
		AppSettings.set_value("export", "quality", quality())
		if not _tempo_list.disabled:
			AppSettings.set_value("export", "tempo_list", _tempo_list.button_pressed)
		run_audio_export(path))


func _label(p_text: String) -> Label:
	var l := Label.new()
	l.text = p_text
	return l


## 前回のフォルダ・音質と曲名で埋めて開く
func open_audio_export() -> void:
	var dir: String = AppSettings.get_value("export", "audio_dir", "")
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		dir = OS.get_system_dir(OS.SYSTEM_DIR_MUSIC)
	var name := AudioExporter.safe_name(ProjectMgr.project.title)
	_path.text = dir.path_join(name + "." + _format_ext())
	var q := float(AppSettings.get_value("export", "quality", AudioExporter.DEFAULT_QUALITY))
	var qi := 1
	for i in AudioExporter.QUALITIES.size():
		if is_equal_approx(AudioExporter.QUALITIES[i][1], q):
			qi = i
	_quality.select(qi)
	# テンポが一定の曲では出さない（切り替えがある曲だけ、前回の選び方。初めてならオン）
	var has_changes := not ProjectMgr.project.tempo_changes.is_empty()
	_tempo_list.disabled = not has_changes
	_tempo_list.button_pressed = has_changes and bool(AppSettings.get_value("export", "tempo_list", true))
	_tempo_list.text = "テンポの切り替え表も書き出す（%s）" % TempoReport.SUFFIX if has_changes else "テンポの切り替え表（この曲はテンポが一定です）"
	_sync_format_from_path()
	size = Vector2i(min_size.x, 0) # 中身に合わせた高さにする
	popup_centered()


func quality() -> float:
	return AudioExporter.QUALITIES[_quality.selected][1]


func _sync_format_from_path() -> void:
	var ext := _path.text.get_extension().to_lower()
	if ext in AudioExporter.FORMATS:
		_format.select(AudioExporter.FORMATS.find(ext))
	_quality.disabled = _format_ext() == "wav"
	_update_note()


func _format_ext() -> String:
	return AudioExporter.FORMATS[maxi(0, _format.selected)]


## 形式を選び直したら拡張子も合わせる
func _apply_format_to_path() -> void:
	var ext := _format_ext()
	var p := _path.text.strip_edges()
	if p.get_extension().to_lower() in AudioExporter.FORMATS:
		p = p.get_basename()
	_path.text = p + "." + ext
	_sync_format_from_path()


func _update_note() -> void:
	var path := _path.text.strip_edges()
	var problem := ""
	if path.is_empty() or path.get_file().get_basename().is_empty():
		problem = "保存先のファイル名を入れてください。"
	elif not DirAccess.dir_exists_absolute(path.get_base_dir()):
		problem = "保存先のフォルダがありません。"
	get_ok_button().disabled = not problem.is_empty()
	if not problem.is_empty():
		_note.text = problem
		return
	var full := AudioExporter.audio_path_for(path)
	_note.text = "保存先: %s%s" % [full, "\n（同じ名前のファイルがあるので上書きします）" if FileAccess.file_exists(full) else ""]
	_note.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	if AudioExporter.normalize_path(path).get_extension().to_lower() == "ksh":
		var ksh := full.get_basename() + ".ksh"
		if FileAccess.file_exists(ksh):
			_note.text += "\n⚠ 譜面 %s は既にあるので上書きしません（OGG だけ書き直します）" % ksh.get_file()
			_note.add_theme_color_override("font_color", AppTheme.ACCENT)
		else:
			_note.text += "\n譜面の土台: %s" % ksh
	if wants_tempo_list():
		_note.text += "\nテンポの切り替え表: %s" % TempoReport.path_for(full)


func wants_tempo_list() -> bool:
	return _tempo_list.button_pressed and not _tempo_list.disabled


## 曲全体を描画して 1 つの音声ファイルに保存する。拡張子が無ければ .ogg。テストからも呼ぶ
func run_audio_export(p_path: String, p_quality := -1.0) -> Dictionary:
	var started := Time.get_ticks_msec()
	busy = true
	_open_folder.visible = false
	_progress.visible = true
	_progress.value = 0.0
	_progress_label.text = "曲を描画しています..."
	_progress_dialog.get_ok_button().disabled = true
	_progress_dialog.popup_centered()
	var renderer := SongRenderer.new(ProjectMgr.project)
	while not renderer.step():
		_progress.value = renderer.progress() * 0.9
		await get_tree().process_frame
	var path := AudioExporter.normalize_path(p_path)
	_progress_label.text = "%s にエンコードしています..." % AudioExporter.audio_path_for(path).get_extension().to_upper()
	_progress.value = 0.92
	await get_tree().process_frame
	var r := AudioExporter.write(path, renderer.frames, p_quality if p_quality >= 0.0 else quality(), ProjectMgr.project)
	var tempo_msg := ""
	if r.ok and wants_tempo_list():
		var t := TempoReport.write(ProjectMgr.project, r.path)
		r["tempo_list"] = t.path if t.ok else ""
		tempo_msg = "\nテンポの切り替え表: %s" % t.path if t.ok else "\n" + t.error
	_progress.visible = false
	_progress_dialog.get_ok_button().disabled = false
	if r.ok:
		_last_folder = r.folder
		_open_folder.visible = true
		var sec := renderer.frames.size() / float(SongRenderer.RATE)
		var ksh_msg := ""
		if r.has("ksh"):
			ksh_msg = "\n⚠ " + r.warning if r.ksh_kept else "\n譜面の土台: %s" % r.ksh
		_progress_label.text = "書き出しました（曲の長さ %d:%02d、%.1f 秒かかりました）。\n%s" % [
			int(sec) / 60, int(sec) % 60, (Time.get_ticks_msec() - started) / 1000.0, r.path] + ksh_msg + tempo_msg
	else:
		_progress_label.text = "書き出せませんでした。\n" + r.error
	busy = false
	export_finished.emit(r)
	return r
