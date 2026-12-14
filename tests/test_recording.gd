extends SceneTree
## マイクの録音: 曲との位置合わせ・無音の切り取り・音量・実際のレートの補正（VoiceRecorder）、
## 録音の画面（偽のマイクで）・保存先・チャンネルへの追加・パターン／プレイリストへの配置・Undo。
## 本物のマイクは使わない。
## 実行: Godot --headless --path . -s res://tests/test_recording.gd

const RATE := 44100.0

var _failed := 0
var pm
var um
var engine
var main: Control
var dlg
var mic
var _dir := ""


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
	_test_recorder()
	_test_one_sided()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	engine.set_metronome(false)
	_dir = ProjectSettings.globalize_path("res://tests/out/recording")
	DirAccess.make_dir_recursive_absolute(_dir)
	_clean(_dir.path_join("録音"))
	await process_frame
	await _test_dialog()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _clean(p_dir: String) -> void:
	for f in DirAccess.get_files_at(p_dir) if DirAccess.dir_exists_absolute(p_dir) else PackedStringArray():
		DirAccess.remove_absolute(p_dir.path_join(f))


func _tone(p_seconds: float, p_from: float, p_to: float, p_amp: float) -> PackedVector2Array:
	var f := PackedVector2Array()
	f.resize(int(p_seconds * RATE))
	for i in f.size():
		var t := i / RATE
		var v := p_amp * sin(TAU * 440.0 * t) if t >= p_from and t < p_to else 0.0
		f[i] = Vector2(v, v)
	return f


## 録音を始めて p_delay 秒後に曲の頭が聞こえる状況を、画面の更新・マイクの届き方のばらつきつきで再現する
func _simulate(p_frames: PackedVector2Array, p_delay: float, p_declared := RATE) -> VoiceRecorder:
	var r := VoiceRecorder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	r.begin(p_declared)
	var now := 100.0
	var sent := 0
	var tick := 0
	while sent < p_frames.size():
		now += rng.randf_range(0.004, 0.03)
		var arrived := mini(p_frames.size(), int((now - 100.0) / 0.01) * 441) # 10ms ごとにまとめて届く
		var song := now - 100.0 - p_delay + rng.randf_range(-0.004, 0.004)
		if tick < 4:
			song = 55.0 # 再生を始めた直後は、前の位置のまま
		r.push(p_frames.slice(sent, arrived), now, song)
		sent = arrived
		tick += 1
	r.finish()
	return r


func _test_recorder() -> void:
	print("[録音をまとめる]")
	var r := _simulate(_tone(6.0, 2.0, 4.0, 0.1), 2.0)
	_check(absf(r.seconds() - 6.0) < 0.02 and r.has_take(), "届いた音がそのまま溜まる")
	_check(absf(r.lead - 2.0) < 0.004, "曲の頭の位置が合う（ずれ %.1f ms）" % ((r.lead - 2.0) * 1000.0))
	var u := r.use_range(0.0)
	_check(absf(u.x - 2.0) < 0.004 and absf(u.y - 4.2) < 0.03, "曲と合わせた録音は、曲の頭から声の終わりまで")
	_check(absf(r.use_range(80.0).x - 2.08) < 0.004, "ずれ補正のぶん、始まりが後ろへ動く")

	var free := VoiceRecorder.new()
	free.begin(RATE)
	free.push(_tone(3.0, 1.0, 2.0, 0.1), 3.0)
	free.finish()
	u = free.use_range()
	_check(free.lead < 0.0 and absf(u.x - 0.95) < 0.03 and absf(u.y - 2.2) < 0.03, "声だけの録音は、前後の無音を除く（%.2f〜%.2f）" % [u.x, u.y])

	var path := ProjectSettings.globalize_path("res://tests/out/rec_norm.wav")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(free.to_wav(true))
	f.close()
	var e := SfxEngineStream.new()
	var top := 0.0
	for v in e.get_waveform(path, 0.0, 1.0, 100):
		top = maxf(top, absf(v))
	_check(absf(top - 0.89) < 0.01 and absf(float(e.get_sample_info(path).seconds) - 3.0) < 0.01, "音量をそろえる（0.1 → %.2f）" % top)
	_check(free.frames[int(RATE * 1.5)].length() < 0.15, "元の録音は変えない")

	var wrong := _simulate(_tone(6.0, 2.0, 4.0, 0.1), 2.0, 48000.0)
	_check(wrong.rate == 44100.0 and absf(wrong.lead - 2.0) < 0.03, "申告と違うレートで届いたら直す（48000 → %d、頭 %.3f）" % [wrong.rate, wrong.lead])

	var silent := VoiceRecorder.new()
	silent.begin(RATE)
	silent.push(_tone(1.0, 2.0, 2.0, 0.0), 1.0)
	silent.finish()
	_check(silent.is_silent() and silent.use_range() == Vector2(0.0, 1.0), "無音でも壊れない")
	var short := VoiceRecorder.new()
	short.begin(RATE)
	short.push(_tone(0.1, 0.0, 0.1, 0.5), 0.1)
	short.finish()
	_check(short.use_range().y > 0.05 and not short.to_wav(true).is_empty(), "とても短い録音でも壊れない")


func _wait_until(p_cond: Callable, p_sec := 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while not p_cond.call():
		if Time.get_ticks_msec() - t0 > p_sec * 1000.0:
			return false
		await process_frame
	return true


func _record_for(p_seconds: float) -> void:
	mic.restart()
	dlg.start_record()
	await _wait_until(func() -> bool: return dlg.recorder.seconds() >= p_seconds)
	dlg.stop_record()


## 片側にしか音を入れてこないマイク（右だけ）は、両側に同じ音を入れる
func _test_one_sided() -> void:
	print("[recorder] 片側だけのマイク")
	var r := VoiceRecorder.new()
	var f := PackedVector2Array()
	for i in 22050:
		f.append(Vector2(0.0, 0.3 * sin(i * 0.05)))
	r.begin(44100.0)
	r.push(f, 0.5)
	r.finish()
	_check(absf(r.frames[1000].x - f[1000].y) < 0.0001 and r.frames[1000].x == r.frames[1000].y, "右だけの音が両側に入る")
	for i in f.size():
		f[i].x = f[i].y * 0.2
	r.begin(44100.0)
	r.push(f, 0.5)
	r.finish()
	_check(absf(r.frames[1000].x - f[1000].x) < 0.0001, "左右で大きさが違うだけのステレオは、そのまま")


func _test_dialog() -> void:
	print("[録音の画面]")
	dlg = main.record_dialog
	mic = FakeMic.new()
	dlg.input = mic
	dlg._preview_dir = "res://tests/out/recording_preview"
	dlg.popup_centered()
	await _wait_until(func() -> bool: return dlg._heard_anything)
	_check(mic.started == 1 and dlg._active, "開くとマイクが動く")
	_check(dlg._save_row.visible and dlg._record.disabled, "曲を保存するまでは録音できない")
	dlg.start_record()
	_check(not dlg.recorder.recording, "（メソッドから呼んでも始まらない）")
	_check(pm.save_project(_dir.path_join("song.sfxproj")) == OK, "曲を保存")
	await process_frame
	await process_frame
	_check(not dlg._save_row.visible and not dlg._record.disabled, "保存すると録音できる")

	await _record_for(1.5)
	_check(dlg.recorder.has_take() and dlg._take_box.visible and not dlg._offset_box.visible, "声だけ録ると、試聴と追加が出る（ずれ補正は出ない）")
	dlg.preview(false)
	_check(await _wait_until(func() -> bool: return engine.stream.get_active_voice_count() > 0, 3.0), "試聴で鳴る")
	dlg.stop_preview()
	var channels: int = pm.project.channels.size()
	var undo0: int = um.get_version()
	var ch = dlg.add_to_project()
	_check(ch != null and pm.project.channels.size() == channels + 1 and pm.selected_channel() == ch, "チャンネルに追加され、選ばれる")
	_check(ch.sample_path == _dir.path_join("録音/録音 1.wav") and FileAccess.file_exists(ch.sample_path), "「録音」フォルダに保存: " + ch.sample_path.get_file())
	_check(ch.sample_start > 0.2 and ch.sample_end < 0.9 and ch.one_shot, "前後の無音が切り取られている（%.2f〜%.2f）" % [ch.sample_start, ch.sample_end])
	_check(not dlg.visible and mic.stopped == 1 and not dlg._active, "閉じるとマイクも止まる")
	um.undo()
	_check(pm.project.channels.size() == channels and um.get_version() == undo0 and FileAccess.file_exists(_dir.path_join("録音/録音 1.wav")), "元に戻しても WAV は残る")
	um.redo()

	print("[今のパターンに合わせて録る]")
	pm.set_bpm(240.0) # 1 小節 = 1 秒
	var pat = pm.current_pattern()
	var notes: int = pat.notes.size()
	dlg.popup_centered()
	dlg.set_backing(1)
	dlg._offset.value = 0
	await _record_for(2.6) # カウント 1 秒 ＋ 1 周と少し
	_check(absf(dlg.recorder.lead - 1.0) < 0.2, "曲の頭はカウントインの 1 小節あと（%.3f 秒）" % dlg.recorder.lead)
	_check(not engine.is_playing(), "停止すると曲も止まる")
	_check(dlg._offset_box.visible and dlg._play_with.visible, "ずれ補正と、曲と合わせた試聴が出る")
	dlg.preview(true)
	_check(engine.is_playing(), "曲と合わせて試聴")
	dlg.stop_preview()
	_check(not engine.is_playing(), "止めると曲も止まる")
	dlg._name.text = "録音 1" # 既にある名前
	ch = dlg.add_to_project()
	_check(ch.sample_path.get_file() == "録音 1 2.wav", "同じ名前のファイルは上書きしない: " + ch.sample_path.get_file())
	var added: Array = pat.notes.filter(func(n) -> bool: return n.channel_id == ch.id)
	_check(added.size() == 1 and added[0].tick == 0 and added[0].end_tick() <= pat.length_ticks(pm.project) and not ch.one_shot, "今のパターンの頭に、ループの終わりまでのノート")
	um.undo()
	_check(pat.notes.size() == notes and pm.project.find_channel(ch.id) == null, "1 回で元に戻る")

	print("[プレイリストの途中から録る]")
	var clips: int = pm.project.clips.size()
	var patterns: int = pm.project.patterns.size()
	var bar: int = pm.project.ticks_per_bar()
	pm.edit_clips("置く", [ClipData.create(0, 0, pat.id, bar * 3)] as Array[ClipData], [] as Array[ClipData])
	engine.set_song_start(bar)
	dlg.popup_centered()
	dlg.set_backing(2)
	mic.tone_to = 2.5
	mic.restart()
	dlg.start_record()
	_check(await _wait_until(func() -> bool: return not dlg.recorder.recording, 8.0), "曲の終わりで自動で止まる")
	_check(absf(dlg.recorder.lead - 1.0) < 0.2 and dlg.recorder.seconds() < 4.0, "位置が合っている（頭 %.3f・長さ %.2f 秒）" % [dlg.recorder.lead, dlg.recorder.seconds()])
	ch = dlg.add_to_project()
	var clip = pm.project.clips[pm.project.clips.size() - 1]
	_check(pm.project.clips.size() == clips + 2 and clip.start_tick == bar and clip.track == 1, "空いているトラックの、録り始めた位置にクリップ")
	_check(pm.project.patterns.size() == patterns + 1 and pm.current_pattern().notes.size() == 1 and pm.current_pattern().length_bars == 2, "声だけの新しいパターン（%d 小節）" % pm.current_pattern().length_bars)
	_check(pm.save_project() == OK, "保存")
	_check(FileAccess.get_file_as_string(pm.file_path).contains("./録音/"), "曲には相対パスで入る（フォルダごと動かせる）")
	um.undo()
	_check(pm.project.clips.size() == clips + 1 and pm.project.patterns.size() == patterns and pm.current_pattern() == pat, "1 回で元に戻る")

	print("[マイクが使えないとき]")
	mic.start_error = FAILED
	dlg.popup_centered()
	await process_frame
	await process_frame
	_check(dlg._record.disabled and dlg._message.text.contains("使えませんでした"), "録音できず、案内が出る")
	dlg.hide()
