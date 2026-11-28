extends SceneTree
## SDFX への書き出し: 曲の描画・OGG と WAV・KSH の書式・曲フォルダの作成・譜面を上書きしないこと・書き出し画面。
## 実行: Godot --headless --path . -s res://tests/test_export.gd
## 書き出し先は tests/out/export（本物の SDFX2 のフォルダには書かない）。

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

	_test_ksh_format()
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


func _test_ksh_format() -> void:
	print("[ksh] 書式")
	_check(KshWriter.format_bpm(150.0) == "150" and KshWriter.format_bpm(128.5) == "128.5", "BPM の表記")
	var text := KshWriter.build({"title": "Song", "t": "150", "m": "Song.ogg", "difficulty": "challenge", "level": 7}, 3)
	var lines := text.split("\r\n")
	_check(lines[0] == "title=Song", "1 行目は title")
	_check(text.contains("t=150\r\nm=Song.ogg\r\nmvol=75\r\n"), "t / m / mvol の順")
	_check(text.contains("ver=160\r\n--\r\nbeat=4/4\r\n0000|00|--\r\n--\r\n"), "ヘッダの後に beat と 1 小節目")
	_check(text.count("0000|00|--") == 3, "空の小節が 3 つ")
	_check(not text.replace("\r\n", "").contains("\n"), "改行はすべて CRLF")
	_check(KshWriter.chart_file_name("My:Song?", "extended") == "MySong_ex.ksh", "ファイル名（使えない文字を除く・難易度の記号）")


func _test_safe_name() -> void:
	print("[name]")
	_check(SdfxExporter.safe_name(" a/b\\c ") == "abc", "使えない文字を除く")
	_check(SdfxExporter.safe_name("???", "song") == "song", "何も残らなければ既定の名前")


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
	print("[write] 曲フォルダを作る")
	var p: SongProject = pm.project
	var dest := ProjectSettings.globalize_path(OUT)
	var info := {"title": "Test:Song", "artist": "me", "effect": "chart", "illustrator": "", "difficulty": "challenge",
		"level": 5, "jacket": "", "dest_dir": dest, "quality": 0.5, "wav": true}
	var r := SdfxExporter.write(p, frames, info)
	_check(r.ok, "成功 %s" % r.error)
	_check(r.folder == dest.path_join("TestSong"), "フォルダ名は曲名から (%s)" % r.folder)
	var ogg := AudioStreamOggVorbis.load_from_file(r.ogg)
	_check(ogg != null and absf(ogg.get_length() - frames.size() / 44100.0) < 0.05,
		"OGG として読めて長さが合う (%.3f 秒)" % (ogg.get_length() if ogg else -1.0))
	_check(FileAccess.get_file_as_bytes(r.wav).size() == 44 + frames.size() * 4, "WAV の大きさ")
	var wav := AudioStreamWAV.load_from_file(r.wav)
	_check(wav != null and wav.mix_rate == 44100 and wav.stereo, "WAV として読める")
	var bytes := FileAccess.get_file_as_bytes(r.ksh)
	_check(bytes.size() > 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF, "KSH は BOM 付き UTF-8")
	var text := FileAccess.get_file_as_string(r.ksh)
	_check(r.ksh.get_file() == "TestSong_ch.ksh", "譜面のファイル名 (%s)" % r.ksh.get_file())
	_check(text.contains("title=Test:Song\r\n") and text.contains("artist=me\r\n") and text.contains("level=5\r\n"), "曲名・アーティスト・レベル")
	_check(text.contains("t=120\r\nm=TestSong.ogg\r\n"), "BPM と音源のファイル名")
	_check(text.count("0000|00|--") >= 2, "曲の長さぶんの空の小節 (%d)" % text.count("0000|00|--"))

	# 譜面を編集したつもりで書き換え、もう一度書き出す
	var f := FileAccess.open(r.ksh, FileAccess.WRITE)
	f.store_string("edited")
	f.close()
	var r2 := SdfxExporter.write(p, frames, info)
	_check(r2.ok and r2.kept_chart, "2 回目は譜面を残す")
	_check(FileAccess.get_file_as_string(r.ksh) == "edited", "譜面は書き換わっていない")
	info.difficulty = "light"
	var r3 := SdfxExporter.write(p, frames, info)
	_check(r3.ok and not r3.kept_chart and r3.ksh.get_file() == "TestSong_lt.ksh", "別の難易度は新しく作る")

	info.dest_dir = dest.path_join("no_such_dir")
	_check(not SdfxExporter.write(p, frames, info).ok, "書き出し先が無ければ失敗")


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
	dlg.open()
	_check(dlg.visible, "開く")
	dlg._title.text = ""
	dlg._update_note()
	_check(dlg.get_ok_button().disabled, "曲名が空なら書き出せない")
	dlg._title.text = "Dialog Song"
	dlg._dest.text = ProjectSettings.globalize_path(OUT)
	dlg._update_note()
	_check(not dlg.get_ok_button().disabled, "曲名と書き出し先があれば書き出せる")
	var info: Dictionary = dlg.collect_info()
	dlg.hide()
	pm.set_export_info(info)
	_check(pm.project.export_info.title == "Dialog Song", "設定をプロジェクトに保存")
	var r: Dictionary = await dlg.run_export(info)
	_check(r.ok and FileAccess.file_exists(r.ogg), "画面から書き出せる")
	_check(dlg._progress_label.text.begins_with("書き出しました"), "結果を表示 (%s)" % dlg._progress_label.text.get_slice("\n", 0))
	var path := OUT.path_join("export_info.sfxproj")
	pm.save_project(path)
	var q := SongProject.load_from_file(path)
	_check(q.export_info.get("title") == "Dialog Song" and q.export_info.get("dest_dir") == info.dest_dir, "書き出し設定も保存される")
	_check(SdfxExporter.info_with_defaults(SongProject.new()).quality == SdfxExporter.DEFAULT_QUALITY, "既定値")

	print("[audio] 音声ファイルだけの書き出し")
	var ogg_path := ProjectSettings.globalize_path(OUT.path_join("single/song.ogg"))
	DirAccess.make_dir_recursive_absolute(ogg_path.get_base_dir())
	var ra: Dictionary = await dlg.run_audio_export(ogg_path)
	var stream := AudioStreamOggVorbis.load_from_file(ogg_path)
	_check(ra.ok and stream != null and stream.get_length() > 2.0, "OGG を書き出せる (%.2f 秒)" % (stream.get_length() if stream else -1.0))
	var rw: Dictionary = await dlg.run_audio_export(ogg_path.get_base_dir().path_join("song.wav"))
	var w := AudioStreamWAV.load_from_file(rw.path)
	_check(rw.ok and w != null and w.stereo, "WAV を書き出せる")
	var rn: Dictionary = await dlg.run_audio_export(ogg_path.get_base_dir().path_join("noext"))
	_check(rn.ok and rn.path.ends_with("noext.ogg") and FileAccess.file_exists(rn.path), "拡張子が無ければ .ogg")
	_check(DirAccess.get_files_at(ogg_path.get_base_dir()).size() == 3, "余計なファイル（譜面など）は作らない")
