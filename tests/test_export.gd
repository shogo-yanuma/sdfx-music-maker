extends SceneTree
## 音声ファイルの書き出し: 曲の描画・OGG と WAV・ファイル名・ソロ・書き出し画面。
## 実行: Godot --headless --path . -s res://tests/test_export.gd
## 書き出し先は tests/out/export。

const OUT := "res://tests/out/export"

var _failed := 0
var pm
var main: Control


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


func _run() -> void:
	TestUtil.isolate_settings()
	_clean(ProjectSettings.globalize_path(OUT))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	await process_frame

	_test_safe_name()
	var frames := _test_render()
	_test_write(frames)
	_test_solo_in_render()
	await _test_dialog()

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _clean(p_dir: String) -> void:
	if not DirAccess.dir_exists_absolute(p_dir):
		return
	for f in DirAccess.get_files_at(p_dir):
		DirAccess.remove_absolute(p_dir.path_join(f))
	for d in DirAccess.get_directories_at(p_dir):
		_clean(p_dir.path_join(d))
		DirAccess.remove_absolute(p_dir.path_join(d))


func _test_safe_name() -> void:
	print("[name] ファイル名")
	_check(AudioExporter.safe_name("Test:Song?") == "TestSong" and AudioExporter.safe_name("  ") == "song" and AudioExporter.safe_name("a/b\\c.") == "abc", "使えない文字を外す")
	_check(AudioExporter.normalize_path("x/a.wav") == "x/a.wav" and AudioExporter.normalize_path("x/a") == "x/a.ogg" and AudioExporter.normalize_path("x/a.mp3") == "x/a.mp3.ogg", "拡張子が ogg / wav でなければ .ogg")


func _test_render() -> PackedVector2Array:
	print("[render] 新規プロジェクトの曲（1 小節）を描画")
	var p: SongProject = pm.project
	var t0 := Time.get_ticks_msec()
	var r := SongRenderer.new(p)
	var steps := 0
	while not r.step():
		steps += 1
	var ms := Time.get_ticks_msec() - t0
	var sec := r.frames.size() / 44100.0
	print("    %d フレーム（%.2f 秒）を %d ms で描画" % [r.frames.size(), sec, ms])
	_check(r.song_frames == 88200, "曲の本体は 1 小節 = 2 秒 (%d)" % r.song_frames)
	_check(r.frames.size() >= r.song_frames and r.frames.size() < r.song_frames + 44100 * 3, "残響の分だけ少し長い (%.2f 秒)" % sec)
	_check(r.engine.peak(r.frames, 0, 2000) > 0.05, "頭からキックが鳴っている")
	_check(r.engine.peak(r.frames, r.frames.size() - 2000, r.frames.size()) < 0.001, "終わりは無音")
	_check(r.engine.peak(r.frames, 0, r.frames.size()) <= 0.97, "マスターのリミッターで音割れしない")
	return r.frames


func _test_write(frames: PackedVector2Array) -> void:
	print("[write] OGG と WAV")
	var dest := ProjectSettings.globalize_path(OUT)
	var r := AudioExporter.write(dest.path_join("song.ogg"), frames, 0.5)
	var ogg := AudioStreamOggVorbis.load_from_file(r.path)
	_check(r.ok and ogg != null and absf(ogg.get_length() - frames.size() / 44100.0) < 0.05, "OGG として読めて長さが合う (%.3f 秒)" % (ogg.get_length() if ogg else -1.0))
	var w := AudioExporter.write(dest.path_join("song.wav"), frames)
	_check(w.ok and FileAccess.get_file_as_bytes(w.path).size() == 44 + frames.size() * 4, "WAV の大きさ")
	var wav := AudioStreamWAV.load_from_file(w.path)
	_check(wav != null and wav.mix_rate == 44100 and wav.stereo, "WAV として読める")
	var hi := AudioExporter.write(dest.path_join("song_hi.ogg"), frames, 0.9)
	_check(FileAccess.get_file_as_bytes(hi.path).size() > FileAccess.get_file_as_bytes(r.path).size(), "音質を上げるとファイルが大きい")
	_check(not AudioExporter.write(dest.path_join("no_such_dir/x.ogg"), frames).ok, "保存先のフォルダが無ければ失敗")


func _test_solo_in_render() -> void:
	print("[solo] ミキサーのソロは書き出しにも効く")
	var p := SongProject.create_default()
	p.mixer_track(4).solo = true # Hat だけ
	_check(SongRenderer.mixer_track_muted(p, 1) and not SongRenderer.mixer_track_muted(p, 4) and not SongRenderer.mixer_track_muted(p, 0), "Kick は黙り、Hat とマスターは鳴る")
	var r := SongRenderer.new(p)
	while not r.step():
		pass
	var full := SongRenderer.new(SongProject.create_default())
	while not full.step():
		pass
	# キックの頭（0〜1000 フレーム）は、ソロの方が小さい（ハットだけ）
	_check(r.engine.peak(r.frames, 0, 1000) < full.engine.peak(full.frames, 0, 1000) * 0.8, "ソロ以外は書き出されない")


func _test_dialog() -> void:
	print("[dialog] 書き出し画面")
	var dlg = main.export_dialog
	main._on_menu(main.MenuId.EXPORT_AUDIO)
	_check(dlg.visible and dlg._path.text.ends_with(".ogg"), "ファイルメニューから開く（曲名.ogg）(%s)" % dlg._path.text)
	var dir := ProjectSettings.globalize_path(OUT.path_join("dialog"))
	DirAccess.make_dir_recursive_absolute(dir)
	dlg._path.text = dir.path_join("a.ogg")
	dlg._sync_format_from_path()
	_check(not dlg.get_ok_button().disabled and dlg._format.selected == 0 and not dlg._quality.disabled, "保存先があれば書き出せる（OGG は音質を選べる）")
	dlg._format.select(1)
	dlg._apply_format_to_path()
	_check(dlg._path.text.ends_with("a.wav") and dlg._quality.disabled, "形式を WAV にすると拡張子も変わり、音質は選べない")
	dlg._path.text = dir.path_join("nope/a.ogg")
	dlg._sync_format_from_path()
	_check(dlg.get_ok_button().disabled, "フォルダが無ければ書き出せない")
	dlg.hide()
	var r: Dictionary = await dlg.run_audio_export(dir.path_join("from_dialog"))
	_check(r.ok and r.path.ends_with("from_dialog.ogg") and FileAccess.file_exists(r.path), "画面から書き出せる（拡張子が無ければ .ogg）")
	_check(dlg._progress_label.text.begins_with("書き出しました"), "結果を表示 (%s)" % dlg._progress_label.text.get_slice("\n", 0))
	_check(DirAccess.get_files_at(dir).size() == 1, "余計なファイル（譜面など）は作らない")
	dlg._progress_dialog.hide()
