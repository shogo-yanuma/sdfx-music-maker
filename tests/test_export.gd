extends TestBase
## 音声ファイルの書き出し: 曲の描画・OGG と WAV・KSH（譜面の土台。既にあれば上書きしない）・ファイル名・ソロ・書き出し画面。
## 実行: Godot --headless --path . -s res://tests/test_export.gd
## 書き出し先は tests/out/export。

const OUT := "res://tests/out/export"

var pm
var main: Control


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
	_test_ksh_text()
	await _test_ksh_export()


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


func _test_ksh_text() -> void:
	print("[ksh] 譜面の土台の中身")
	var p := SongProject.new()
	p.title = "ソフラン"
	p.bpm = 120.0
	p.clips.append(ClipData.create(0, 0, 0))
	p.clips[0].length_ticks = p.ticks_per_bar() * 4
	var plain := KshWriter.build(p, "a.ogg")
	var lines := plain.split("\r\n")
	_check(lines[0] == "title=ソフラン" and plain.contains("\r\nt=120\r\n") and plain.contains("\r\nm=a.ogg\r\n"), "ヘッダ（曲名・テンポ・音声）")
	_check(plain.count("0000|00|--") == 4 and plain.contains("--\r\nbeat=4/4\r\n0000|00|--"), "4 小節の空の譜面・拍子")
	_check(not plain.contains("\r\nt=120\r\n0000"), "テンポが一定なら譜面の中に t= は入れない")

	var bar := p.ticks_per_bar()
	p.tempo_changes = [{"tick": bar * 2, "bpm": 240.0}, {"tick": bar * 3 + 96, "bpm": 87.5}]
	var txt := KshWriter.build(p, "a.ogg")
	_check(txt.contains("\r\nt=87.5-240\r\n"), "ヘッダの t= は最小-最大")
	var measures := txt.split("\r\n--\r\n")
	# measures[0] はヘッダ、[1] から小節
	_check(measures[1] == "beat=4/4\r\nt=120\r\n0000|00|--", "1 小節目の頭に最初のテンポ (%s)" % measures[1].c_escape())
	_check(measures[3] == "t=240\r\n0000|00|--", "3 小節目の頭で 240 (%s)" % measures[3].c_escape())
	_check(measures[4] == "0000|00|--\r\nt=87.5\r\n0000|00|--\r\n0000|00|--\r\n0000|00|--", "4 小節目の 2 拍目で 87.5（4 行に分ける）(%s)" % measures[4].c_escape())
	p.tempo_changes = [{"tick": bar * 6 + 2, "bpm": 150.0}]
	var fine := KshWriter.build(p, "a.ogg").split("\r\n--\r\n")
	_check(fine.size() >= 8 and fine[7].split("\r\n").size() == 193 and fine[7].split("\r\n")[1] == "t=150", "曲の後ろの切り替えも小節を足して入れる・192 分割の細かさ")


func _test_ksh_export() -> void:
	print("[ksh] 書き出し: OGG と譜面。譜面が既にあれば OGG だけ")
	var dir := ProjectSettings.globalize_path(OUT.path_join("ksh"))
	DirAccess.make_dir_recursive_absolute(dir)
	var p: SongProject = pm.project
	p.title = "ksh_test"
	pm.set_tempo_changes([{"tick": p.ticks_per_bar(), "bpm": 200.0}])
	var dlg = main.export_dialog
	main._on_menu(main.MenuId.EXPORT_AUDIO)
	dlg._path.text = dir.path_join("song.ogg")
	dlg._format.select(2)
	dlg._apply_format_to_path()
	_check(dlg._path.text.ends_with("song.ksh") and not dlg._quality.disabled, "KSH を選ぶと拡張子 .ksh・OGG の音質を選べる")
	_check(dlg._note.text.contains("song.ogg") and dlg._note.text.contains("譜面の土台"), "保存先の案内に OGG と譜面 (%s)" % dlg._note.text)
	dlg.hide()
	var r: Dictionary = await dlg.run_audio_export(dir.path_join("song.ksh"))
	var ksh := dir.path_join("song.ksh")
	_check(r.ok and r.path == dir.path_join("song.ogg") and FileAccess.file_exists(r.path) and FileAccess.file_exists(ksh) and not r.ksh_kept, "OGG と譜面を書く")
	var bytes := FileAccess.get_file_as_bytes(ksh)
	_check(bytes.size() > 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF, "BOM 付き UTF-8")
	var text := FileAccess.get_file_as_string(ksh)
	_check(text.contains("m=song.ogg") and text.contains("t=200") and text.contains("title=ksh_test"), "譜面が OGG を参照し、テンポの切り替えが入る")
	dlg._progress_dialog.hide()

	# 譜面を作り込んだことにして、曲を直して書き出し直す
	var f := FileAccess.open(ksh, FileAccess.WRITE)
	f.store_string("my chart")
	f.close()
	var ogg_time := FileAccess.get_modified_time(r.path)
	main._on_menu(main.MenuId.EXPORT_AUDIO)
	dlg._path.text = ksh
	dlg._sync_format_from_path()
	_check(dlg._note.text.contains("上書きしません"), "書き出す前に、譜面は上書きしないと知らせる")
	dlg.hide()
	OS.delay_msec(1100) # 更新時刻（秒単位）が変わるように
	var r2: Dictionary = await dlg.run_audio_export(ksh)
	_check(r2.ok and r2.ksh_kept and FileAccess.get_file_as_string(ksh) == "my chart", "既にある譜面は上書きしない")
	_check(FileAccess.get_modified_time(r2.path) > ogg_time, "OGG は書き直す")
	_check(dlg._progress_label.text.contains("⚠") and dlg._progress_label.text.contains("上書きしませんでした"), "結果に警告 (%s)" % dlg._progress_label.text)
	dlg._progress_dialog.hide()
	pm.set_tempo_changes([])
