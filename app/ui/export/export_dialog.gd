class_name ExportDialog
extends ConfirmationDialog
## 「ファイル → SDFX に書き出し」。曲名・難易度などを入力して、曲を描画し、SDFX2 の曲フォルダを作る。
## 描画中は進み具合を出し、終わったら結果（フォルダを開くボタンつき）を出す。

signal export_finished(result: Dictionary)

var _title: LineEdit
var _artist: LineEdit
var _effect: LineEdit
var _illustrator: LineEdit
var _difficulty: OptionButton
var _level: SpinBox
var _jacket: LineEdit
var _dest: LineEdit
var _quality: OptionButton
var _wav: CheckBox
var _note: Label
var _file_dialog: FileDialog
var _file_target: LineEdit

var _progress_dialog: AcceptDialog
var _progress: ProgressBar
var _progress_label: Label
var _open_folder: Button
var _last_folder := ""
var busy := false

const QUALITIES := [["標準（約 160kbps）", 0.5], ["高音質（約 192kbps）", 0.6], ["最高（約 320kbps）", 0.9]]


func _init() -> void:
	title = "SDFX に書き出し"
	ok_button_text = "書き出す"
	cancel_button_text = "キャンセル"
	min_size = Vector2i(640, 0)
	wrap_controls = true


func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	var intro := Label.new()
	intro.text = "曲全体を描画して、SDFX2 の曲フォルダ（OGG ＋ 譜面 .ksh ＋ ジャケット）を作ります。\n譜面が既にあれば上書きしません（音源だけ作り直します）。"
	intro.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	v.add_child(intro)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	v.add_child(grid)
	_title = _row_edit(grid, "曲名")
	_artist = _row_edit(grid, "アーティスト")
	_effect = _row_edit(grid, "譜面の作者")
	_illustrator = _row_edit(grid, "イラスト")

	_label(grid, "難易度 / レベル")
	var dl := HBoxContainer.new()
	_difficulty = OptionButton.new()
	for d in SdfxExporter.DIFFICULTIES:
		_difficulty.add_item(SdfxExporter.DIFFICULTY_LABELS[d])
	dl.add_child(_difficulty)
	_level = SpinBox.new()
	_level.min_value = 1
	_level.max_value = 20
	dl.add_child(_level)
	grid.add_child(dl)

	_jacket = _row_file(grid, "ジャケット画像（任意）", false)
	_dest = _row_file(grid, "書き出し先フォルダ", true)

	_label(grid, "音質")
	var ql := HBoxContainer.new()
	_quality = OptionButton.new()
	for q in QUALITIES:
		_quality.add_item(q[0])
	ql.add_child(_quality)
	_wav = CheckBox.new()
	_wav.text = "WAV も保存する"
	ql.add_child(_wav)
	grid.add_child(ql)

	_note = Label.new()
	_note.add_theme_font_size_override("font_size", 12)
	_note.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(600, 0) # 幅が無いと折り返しの計算で縦に伸びる
	v.add_child(_note)
	_title.text_changed.connect(func(_t: String) -> void: _update_note())
	_dest.text_changed.connect(func(_t: String) -> void: _update_note())

	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.file_selected.connect(func(p: String) -> void:
		_file_target.text = p
		_update_note())
	_file_dialog.dir_selected.connect(func(p: String) -> void:
		_file_target.text = p
		_update_note())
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
		var info := collect_info()
		ProjectMgr.set_export_info(info)
		run_export(info))


func _label(p_grid: GridContainer, p_text: String) -> void:
	var l := Label.new()
	l.text = p_text
	p_grid.add_child(l)


func _row_edit(p_grid: GridContainer, p_text: String) -> LineEdit:
	_label(p_grid, p_text)
	var e := LineEdit.new()
	e.custom_minimum_size = Vector2(420, 0)
	p_grid.add_child(e)
	return e


func _row_file(p_grid: GridContainer, p_text: String, p_dir: bool) -> LineEdit:
	_label(p_grid, p_text)
	var h := HBoxContainer.new()
	var e := LineEdit.new()
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(e)
	var b := Button.new()
	b.text = "選ぶ..."
	b.pressed.connect(func() -> void:
		_file_target = e
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR if p_dir else FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.filters = PackedStringArray() if p_dir else PackedStringArray(["*.jpg, *.jpeg, *.png ; 画像"])
		_file_dialog.popup_centered_ratio(0.6))
	h.add_child(b)
	p_grid.add_child(h)
	return e


## プロジェクトの設定（無ければ既定値）でフォームを埋めて開く
func open() -> void:
	var info := SdfxExporter.info_with_defaults(ProjectMgr.project)
	_title.text = info.title
	_artist.text = info.artist
	_effect.text = info.effect
	_illustrator.text = info.illustrator
	_difficulty.select(maxi(0, SdfxExporter.DIFFICULTIES.find(info.difficulty)))
	_level.value = int(info.level)
	_jacket.text = info.jacket
	_dest.text = info.dest_dir
	var qi := 1
	for i in QUALITIES.size():
		if is_equal_approx(QUALITIES[i][1], float(info.quality)):
			qi = i
	_quality.select(qi)
	_wav.button_pressed = bool(info.wav)
	_update_note()
	size = Vector2i(min_size.x, 0) # 中身に合わせた高さにする
	popup_centered()


func collect_info() -> Dictionary:
	return {
		"title": _title.text.strip_edges(), "artist": _artist.text.strip_edges(),
		"effect": _effect.text.strip_edges(), "illustrator": _illustrator.text.strip_edges(),
		"difficulty": SdfxExporter.DIFFICULTIES[_difficulty.selected], "level": int(_level.value),
		"jacket": _jacket.text.strip_edges(), "dest_dir": _dest.text.strip_edges(),
		"quality": QUALITIES[_quality.selected][1], "wav": _wav.button_pressed,
	}


func _update_note() -> void:
	var info := collect_info()
	var problems := []
	if info.title.is_empty():
		problems.append("曲名を入れてください。")
	if info.dest_dir.is_empty():
		problems.append("書き出し先フォルダを選んでください（SDFX2 のユーザー曲フォルダが見つかりませんでした）。")
	elif not DirAccess.dir_exists_absolute(info.dest_dir):
		problems.append("書き出し先フォルダがありません。")
	get_ok_button().disabled = not problems.is_empty()
	if not problems.is_empty():
		_note.text = " ".join(problems)
		return
	var folder: String = str(info.dest_dir).path_join(SdfxExporter.safe_name(info.title))
	var exists := DirAccess.dir_exists_absolute(folder)
	_note.text = "作成先: %s%s" % [folder, "\n（フォルダが既にあります。音源は上書きし、譜面は残します）" if exists else ""]


## 描画して書き出す。テストからも呼ぶ
func run_export(p_info: Dictionary) -> Dictionary:
	var started := Time.get_ticks_msec()
	var renderer: SongRenderer = await _render_with_progress()
	_progress_label.text = "OGG にエンコードしています..."
	_progress.value = 0.92
	await get_tree().process_frame
	var r := SdfxExporter.write(ProjectMgr.project, renderer.frames, p_info)
	_progress.visible = false
	_progress_dialog.get_ok_button().disabled = false
	if r.ok:
		_last_folder = r.folder
		_open_folder.visible = true
		var sec := renderer.frames.size() / float(SongRenderer.RATE)
		var lines := ["書き出しました（曲の長さ %d:%02d、%.1f 秒かかりました）。" % [int(sec) / 60, int(sec) % 60, (Time.get_ticks_msec() - started) / 1000.0],
			"", r.folder, "・" + r.ogg.get_file()]
		if not r.wav.is_empty():
			lines.append("・" + r.wav.get_file())
		lines.append("・%s%s" % [r.ksh.get_file(), "（既にあったので変更していません）" if r.kept_chart else "（空の譜面）"])
		_progress_label.text = "\n".join(lines)
	else:
		_progress_label.text = "書き出せませんでした。\n" + r.error
	busy = false
	export_finished.emit(r)
	return r


## 進み具合を出しながら曲全体を描画する
func _render_with_progress() -> SongRenderer:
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
	return renderer


# ------------------------------------------------------------
# 音声ファイルだけの書き出し（OGG / WAV）
# ------------------------------------------------------------

## 保存先を選ぶダイアログを開く。拡張子で形式が決まる（.ogg / .wav）
func open_audio_export() -> void:
	var fd := FileDialog.new()
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	fd.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	fd.title = "音声ファイルに書き出し"
	fd.filters = PackedStringArray(["*.ogg ; OGG Vorbis", "*.wav ; WAV（16bit）"])
	fd.current_file = SdfxExporter.safe_name(ProjectMgr.project.title) + ".ogg"
	var last: String = AppSettings.get_value("export", "audio_dir", "")
	if not last.is_empty() and DirAccess.dir_exists_absolute(last):
		fd.current_dir = last
	fd.file_selected.connect(func(p: String) -> void:
		AppSettings.set_value("export", "audio_dir", p.get_base_dir())
		run_audio_export(p)
		fd.queue_free())
	fd.canceled.connect(fd.queue_free)
	add_child(fd)
	fd.popup_centered_ratio(0.6)


## 曲全体を描画して 1 つの音声ファイルに保存する。拡張子が無ければ .ogg を付ける
func run_audio_export(p_path: String) -> Dictionary:
	var path := p_path
	var ext := path.get_extension().to_lower()
	if ext != "ogg" and ext != "wav":
		path += ".ogg"
		ext = "ogg"
	var started := Time.get_ticks_msec()
	var renderer: SongRenderer = await _render_with_progress()
	_progress_label.text = "%s にエンコードしています..." % ext.to_upper()
	_progress.value = 0.92
	await get_tree().process_frame
	var enc := SfxEngineStream.new()
	var quality := float(SdfxExporter.info_with_defaults(ProjectMgr.project).quality)
	var bytes := enc.encode_ogg(renderer.frames, SongRenderer.RATE, quality) if ext == "ogg" else enc.encode_wav16(renderer.frames, SongRenderer.RATE)
	var r := {"ok": false, "error": "", "path": path, "folder": path.get_base_dir()}
	if bytes.is_empty():
		r.error = "エンコードに失敗しました"
	else:
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			r.error = "保存できませんでした（%s）: %s" % [error_string(FileAccess.get_open_error()), path]
		else:
			f.store_buffer(bytes)
			f.close()
			r.ok = true
	_progress.visible = false
	_progress_dialog.get_ok_button().disabled = false
	if r.ok:
		_last_folder = r.folder
		_open_folder.visible = true
		var sec := renderer.frames.size() / float(SongRenderer.RATE)
		_progress_label.text = "書き出しました（曲の長さ %d:%02d、%.1f 秒かかりました）。\n%s" % [
			int(sec) / 60, int(sec) % 60, (Time.get_ticks_msec() - started) / 1000.0, path]
	else:
		_progress_label.text = "書き出せませんでした。\n" + r.error
	busy = false
	export_finished.emit(r)
	return r
