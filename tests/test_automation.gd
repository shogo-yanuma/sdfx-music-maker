extends SceneTree
## オートメーション: 作成（右クリックのメニュー）・曲線の編集と Undo・プレイリストのクリップ・
## エンジンへのレーン・再生で値が動くこと・停止で戻ること・保存と読み込み・書き出しへの反映。
## 実行: Godot --headless --path . -s res://tests/test_automation.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var _failed := 0
var pm
var um
var engine
var main: Control
var editor
var view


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
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	await process_frame
	editor = main.find_children("*", "AutomationEditor", true, false)[0]
	view = main.find_children("*", "PlaylistView", true, false)[0]
	view.size = Vector2(1400, 400)
	view.snap_ticks = 96

	_test_empty()
	var a = _test_create_from_mixer()
	await process_frame
	editor.canvas.size = Vector2(800, 200)
	_test_edit_points(a)
	_test_lanes(a)
	_test_playlist_clip(a)
	await _test_playback(a)
	await _test_knob_display()
	_test_other_targets()
	_test_save_roundtrip(a)
	_test_render_uses_automation(a)
	_test_delete(a)

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _btn(target: Control, button: MouseButton, pressed: bool, pos: Vector2, ctrl := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = pos
	ev.command_or_control_autoremap = ctrl
	target.gui_input.emit(ev)


func _move(target: Control, pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	target.gui_input.emit(ev)


func _test_empty() -> void:
	print("[empty]")
	_check(editor._empty.visible and not editor.canvas.visible, "オートメーションが無いときは案内")


func _test_create_from_mixer():
	print("[create] ミキサーのトラックのメニュー →「音量のオートメーションを作る」")
	var mixer = main.find_children("*", "Mixer", true, false)[0]
	mixer._menu_index = 2
	mixer._on_menu(mixer.StripMenu.AUTO_VOLUME)
	var a: AutomationData = pm.selected_automation()
	_check(a != null and a.target.kind == "mixer_volume" and a.target.track == 2, "トラック 2 の音量を対象に作られる")
	if a == null:
		return null
	_check(a.name.contains("Snare") and a.name.contains("音量"), "名前は対象から (%s)" % a.name)
	_check(a.length_ticks == 4 * 384 and a.points.size() == 2, "4 小節・2 点")
	_check(is_equal_approx(a.points[0].y, MixerStrip_gain_to_pos(1.0)), "今の音量（0dB）の高さで平ら")
	var clips: Array = pm.project.clips.filter(func(c: ClipData) -> bool: return c.automation_id == a.id)
	_check(clips.size() == 1 and clips[0].track == 1 and clips[0].start_tick == 0, "空いているトラック 2 の先頭にクリップ")
	_check(main._bottom_tabs.current_tab == main.TAB_AUTOMATION, "オートメーションのタブが開く")
	_check(editor.canvas.visible and editor._title.text.contains(a.name), "編集画面に出る")
	_check(pm.playlist_brush_id == a.id, "プレイリストに置くものもこのオートメーション")
	um.undo()
	_check(pm.project.automations.is_empty() and pm.project.clips.size() == 1, "Undo で消える")
	um.redo()
	return pm.selected_automation()


## MixerStrip は autoload に依存するので型として書かない（同じ式をここに書く）
func MixerStrip_gain_to_pos(g: float) -> float:
	return pow(g / 2.0, 1.0 / 3.0)


func _test_edit_points(a: AutomationData) -> void:
	print("[edit] 曲線の編集")
	var c: Control = editor.canvas
	var r: Rect2 = editor.plot_rect()
	# 2 小節目の頭（768 tick）・下の方をクリック → 点が増えてドラッグできる
	var pos := Vector2(r.position.x + r.size.x * 0.5, r.position.y + r.size.y * 0.9)
	var ver: int = um.get_version()
	_btn(c, MOUSE_BUTTON_LEFT, true, pos)
	_check(a.points.size() == 3 and a.points[1].x == 768.0, "クリックで点を追加（スナップ 1/4 拍）(%s)" % a.points)
	_move(c, pos + Vector2(0, -r.size.y * 0.4))
	_check(a.points[1].y > 0.4 and a.points[1].y < 0.6, "ドラッグで動く (%.2f)" % a.points[1].y)
	_check(um.get_version() == ver, "ドラッグ中は Undo に積まない")
	_btn(c, MOUSE_BUTTON_LEFT, false, pos)
	_check(um.get_version() == ver + 1, "離すと Undo 1 回分")
	# 前後の点は追い越さない
	var p1: Vector2 = editor.to_screen(a.points[1])
	_btn(c, MOUSE_BUTTON_LEFT, true, p1)
	_move(c, Vector2(r.end.x + 50, p1.y))
	_check(a.points[1].x <= a.points[2].x and a.points.size() == 3, "右端の点を追い越さない")
	_btn(c, MOUSE_BUTTON_LEFT, false, p1)
	um.undo()
	_check(a.points[1].x == 768.0, "Undo で位置が戻る")
	_btn(c, MOUSE_BUTTON_RIGHT, true, editor.to_screen(a.points[1]))
	_check(a.points.size() == 2, "右クリックで消す")
	um.undo()
	_check(a.points.size() == 3, "Undo で戻る")
	_check(is_equal_approx(a.value_at(384), lerpf(a.points[0].y, a.points[1].y, 0.5)), "点の間は直線")


func _test_lanes(a: AutomationData) -> void:
	print("[lanes] エンジンに渡すレーン")
	var lanes := SequenceCompiler.compile_automation(pm.project)
	_check(lanes.size() == 1, "1 本")
	var l: Dictionary = lanes[0]
	_check(l.target == "track_gain" and l.track == 2 and l.map == "gain", "トラック 2 の音量（フェーダーのカーブ）")
	var pts: PackedFloat64Array = l.points
	_check(pts[0] == 0.0 and pts[pts.size() - 2] == 4 * 384, "クリップの頭から終わりまで")
	# 2 つ目のクリップ（8 小節目）を置くと、間は前の値を保つ
	var c2 := ClipData.create(1, 8 * 384, 0)
	c2.automation_id = a.id
	pm.edit_clips("テスト", [c2] as Array[ClipData], [] as Array[ClipData])
	pts = SequenceCompiler.compile_automation(pm.project)[0].points
	var i := -1
	for k in range(0, pts.size(), 2):
		if pts[k] == 8 * 384:
			i = k
			break
	_check(i >= 0 and is_equal_approx(pts[i + 1], a.value_at(4 * 384)), "2 つ目のクリップの頭までは前のクリップの最後の値")
	um.undo()
	pm.set_track_muted(1, true)
	_check(SequenceCompiler.compile_automation(pm.project).is_empty(), "トラックをミュートすると効かない")
	um.undo()

	print("[loop] オートメーションより長いクリップは曲線を繰り返す")
	var len_a := a.loop_length(384)
	var cp := a.clip_points(len_a * 2 + len_a / 2, len_a)
	var eval_at := func(points: PackedVector2Array, t: float) -> float:
		# エンジンの AutoLane::eval と同じ（同じ tick の 2 点は後の値）
		if t <= points[0].x:
			return points[0].y
		for k in range(1, points.size()):
			if t < points[k].x:
				var p0 := points[k - 1]
				var p1 := points[k]
				return p0.y if p1.x <= p0.x else lerpf(p0.y, p1.y, (t - p0.x) / (p1.x - p0.x))
		return points[points.size() - 1].y
	var same := true
	for t in [0.0, 100.0, 384.0, 900.0, len_a - 1.0]:
		same = same and is_equal_approx(eval_at.call(cp, t + len_a), a.value_at(t))
	_check(same, "2 回目は 1 回目と同じ曲線")
	_check(is_equal_approx(eval_at.call(cp, len_a * 2.0), a.value_at(0)), "境目で頭の値に戻る")
	_check(is_equal_approx(eval_at.call(cp, len_a * 2 + 100.0), a.value_at(100)), "途中で切れた 3 回目も同じ")
	_check(is_equal_approx(cp[cp.size() - 1].x, len_a * 2 + len_a / 2), "クリップの終わりで止まる")
	# クリップを伸ばすとレーンも繰り返す
	var clip: ClipData = pm.project.clips.filter(func(x: ClipData) -> bool: return x.automation_id == a.id)[0]
	var old_len := clip.length_ticks
	clip.length_ticks = len_a * 3
	var lane_pts: PackedFloat64Array = SequenceCompiler.compile_automation(pm.project)[0].points
	var as_vec := PackedVector2Array()
	for k in range(0, lane_pts.size(), 2):
		as_vec.append(Vector2(lane_pts[k] - clip.start_tick, lane_pts[k + 1]))
	_check(is_equal_approx(eval_at.call(as_vec, len_a * 2 + 200.0), a.value_at(200)), "伸ばしたクリップのレーンも 3 回目まで繰り返す")
	clip.length_ticks = old_len


func _test_playlist_clip(a: AutomationData) -> void:
	print("[playlist] クリップの操作")
	var p: SongProject = pm.project
	var y: float = view.track_to_y(5) + view.TRACK_H * 0.6
	_btn_view(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(384 * 2) + 3, y))
	_btn_view(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(384 * 2) + 3, y))
	var placed: Array = p.clips.filter(func(c: ClipData) -> bool: return c.track == 5)
	_check(placed.size() == 1 and placed[0].automation_id == a.id, "選択中のオートメーションを置ける")
	_check(placed.size() == 1 and placed[0].effective_length(p) == a.length_ticks, "長さはオートメーションの長さ")
	um.undo()
	pm.select_pattern(p.patterns[0].id)
	_check(pm.playlist_brush_id == p.patterns[0].id, "パターンを選ぶと置くものがパターンに戻る")
	# オートメーションのクリップをクリックすると編集が開く
	main._show_tab(0)
	var clip: ClipData = p.clips.filter(func(c: ClipData) -> bool: return c.automation_id == a.id)[0]
	var pos := Vector2(view.tick_to_x(clip.start_tick + 100), view.track_to_y(clip.track) + view.TRACK_H * 0.6)
	_btn_view(MOUSE_BUTTON_LEFT, true, pos)
	_btn_view(MOUSE_BUTTON_LEFT, false, pos)
	_check(main._bottom_tabs.current_tab == main.TAB_AUTOMATION and pm.selected_automation_id == a.id, "クリックで編集タブが開く")
	pm.set_automation_length(a, 384 * 2)
	_check(clip.effective_length(p) == 384 * 2, "オートメーションを短くするとクリップも短くなる")
	um.undo()


func _btn_view(button: MouseButton, pressed: bool, pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = pos
	view._gui_input(ev)


func _test_playback(a: AutomationData) -> void:
	print("[play] SONG で再生すると値が動き、停止で戻る")
	# 音量を 0 にするオートメーション（全部の点を下に）で、Snare（トラック 2）のメーターが止まる
	var old := a.points
	pm.set_automation_points(a, PackedVector2Array([Vector2(0, 0.0), Vector2(a.length_ticks, 0.0)]))
	# 1 小節目にスネアがあるので、パターンのクリップをオートメーションの範囲いっぱいに並べる
	engine.set_play_mode(engine.PlayMode.SONG)
	main._show_tab(0)
	engine.play()
	var t0 := Time.get_ticks_msec()
	engine.take_track_peak(2)
	var mx := 0.0
	var kick := 0.0
	while Time.get_ticks_msec() - t0 < 1500:
		await create_timer(0.05).timeout
		mx = maxf(mx, engine.take_track_peak(2).x)
		kick = maxf(kick, engine.take_track_peak(1).x)
	engine.stop()
	_check(kick > 0.01, "キックは鳴っている")
	_check(mx == 0.0, "スネアはオートメーションで音量 0 (%.4f)" % mx)
	# 停止したら元の音量に戻り、PAT で鳴る
	engine.set_play_mode(engine.PlayMode.PATTERN)
	engine.play()
	var got := false
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2000 and not got:
		await create_timer(0.05).timeout
		got = engine.take_track_peak(2).x > 0.01
	engine.stop()
	_check(got, "PAT ではオートメーションがかからず、スネアが鳴る")
	pm.set_automation_points(a, old)


## 曲線の値（エンジンと同じ計算）と、オートメーションの付いたつまみの色・再生中の表示
func _test_knob_display() -> void:
	print("[knob] オートメーションが付いたつまみの色と、再生中の値")
	var pts := PackedFloat64Array([0, 0.0, 100, 1.0, 200, 1.0, 300, 0.25])
	_check(AutomationTarget.eval_points(pts, -5) == 0.0 and is_equal_approx(AutomationTarget.eval_points(pts, 50), 0.5) and AutomationTarget.eval_points(pts, 150) == 1.0
		and is_equal_approx(AutomationTarget.eval_points(pts, 250), 0.625) and AutomationTarget.eval_points(pts, 999) == 0.25, "点の間はまっすぐつなぐ（前後は端の値）")
	var p: SongProject = pm.project
	var fx: EffectData = pm.add_effect(3, "filter")
	pm.select_mixer_track(3)
	main._show_tab(main.TAB_MIXER)
	await process_frame
	var rack = main.find_children("*", "EffectRack", true, false)[0]
	var pc = rack._widgets[fx.id]["cutoff"]
	var knob: Knob = pc.get_knob()
	var res = rack._widgets[fx.id]["resonance"].get_knob()
	_check(not knob.automated, "オートメーションが無いうちは、いつもの色")
	var target := AutomationTarget.effect(fx.id, "cutoff")
	var auto: AutomationData = pm.create_automation(target, 0)
	main._show_tab(main.TAB_MIXER)
	await process_frame
	pc = rack._widgets[fx.id]["cutoff"]
	knob = pc.get_knob()
	res = rack._widgets[fx.id]["resonance"].get_knob()
	_check(knob.automated and not res.automated, "付けたつまみだけ色が変わる")
	var strip = main.find_children("*", "MixerStrip", true, false)[2]
	_check(engine.automated_keys.has(AutomationTarget.key(AutomationTarget.mixer_volume(2))), "ミキサーの音量のオートメーションも分かる")
	# 4 小節で 20Hz → 20kHz へ上げる曲線にして、SONG で再生
	pm.set_automation_points(auto, PackedVector2Array([Vector2(0, 0.0), Vector2(auto.length_ticks, 1.0)]))
	var info := AutomationTarget.info(p, target)
	var stored := knob.value
	engine.set_play_mode(engine.PlayMode.SONG)
	engine.play()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000 and not (knob.is_showing_automation() and engine.get_display_tick() > 200):
		await process_frame
	var tick: float = engine.get_display_tick()
	var want := AutomationTarget.norm_to_value(info, clampf(tick / auto.length_ticks, 0.0, 1.0))
	var shown: float = engine.live_values.get(AutomationTarget.key(target), -1.0)
	_check(knob.is_showing_automation() and absf(log(shown / want)) < 0.15, "再生中は今の値を出す (%.0f Hz / 計算 %.0f Hz)" % [shown, want])
	_check(is_equal_approx(knob.value, EffectCatalog.value_to_norm(info, shown)) and pc.value_text() == EffectCatalog.format_value(info, shown), "つまみの角度と数値の表示 (%s)" % pc.value_text())
	var vkey := AutomationTarget.key(AutomationTarget.mixer_volume(2))
	_check(engine.live_values.has(vkey) and is_equal_approx(strip.shown_volume(), engine.live_values[vkey]), "ミキサーのフェーダーも、オートメーションの音量の位置に (%.3f)" % strip.shown_volume())
	var before := knob.value
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1500 and is_equal_approx(knob.value, before):
		await process_frame
	_check(knob.value > before, "再生に合わせて動く")
	engine.stop()
	await process_frame
	_check(not knob.is_showing_automation() and is_equal_approx(knob.value, stored) and pc.value_text() == EffectCatalog.format_value(info, float(fx.params.cutoff)), "止めると元の値の表示に戻る")
	_check(is_equal_approx(strip.shown_volume(), p.mixer_track(2).volume), "フェーダーも戻る")
	engine.set_play_mode(engine.PlayMode.PATTERN)
	um.undo() # 曲線
	um.undo() # オートメーション
	await process_frame
	pc = rack._widgets[fx.id]["cutoff"]
	_check(not pc.get_knob().automated, "オートメーションを消すと、いつもの色に戻る")
	um.undo() # エフェクト


func _test_other_targets() -> void:
	print("[targets] ほかの対象")
	var p: SongProject = pm.project
	var ch: ChannelData = p.channels[5] # Piano
	var av: AutomationData = pm.create_automation(AutomationTarget.channel_pitch(ch.id), 0)
	_check(av != null and av.target.kind == "channel_pitch" and is_equal_approx(av.points[0].y, 0.5), "チャンネルのピッチ（真ん中 = 0 半音）")
	_check(AutomationTarget.format(AutomationTarget.info(p, av.target), 1.0) == "24.0 半音", "表示 (%s)" % AutomationTarget.format(AutomationTarget.info(p, av.target), 1.0))
	var e: EffectData = pm.add_effect(3, "filter")
	var af: AutomationData = pm.create_automation(AutomationTarget.effect(e.id, "cutoff"), 0)
	var lane: Dictionary = AutomationTarget.engine_lane(p, af.target)
	_check(lane.target == "effect" and lane.effect_id == e.id and lane.map == "log", "エフェクトの周波数（対数）")
	_check(af.name.contains("フィルター") and af.name.contains("周波数"), "名前 (%s)" % af.name)
	var syn: ChannelData = pm.add_synth_channel("Lead", "Pluck")
	var asy: AutomationData = pm.create_automation(AutomationTarget.synth(syn.id, "cutoff"), 0)
	_check(asy != null and is_equal_approx(asy.points[0].y, EffectCatalog.value_to_norm(SynthCatalog.param_info("cutoff"), syn.synth.cutoff)), "シンセの周波数（今の値から）")
	# エフェクトのつまみの右クリックでメニューが出る
	main._show_tab(2)
	pm.select_mixer_track(3)
	var rack = main.find_children("*", "EffectRack", true, false)[0]
	var pc = rack._widgets[e.id]["resonance"]
	var before: int = p.automations.size()
	pc.context_requested.emit()
	var menus: Array = pc.find_children("*", "PopupMenu", false, false)
	_check(menus.size() == 1, "右クリックで「オートメーションを作る」メニュー")
	if menus.size() == 1:
		menus[0].id_pressed.emit(0)
	_check(p.automations.size() == before + 1 and p.automations[-1].target.param == "resonance", "メニューから作れる")
	# チャンネルの音量オートメーションがあるチャンネルは、velocity にチャンネル音量を含めない
	var avol: AutomationData = pm.create_automation(AutomationTarget.channel_volume(p.channels[0].id), 0)
	_check(SequenceCompiler.automated_volume_channels(p).has(p.channels[0].id), "チャンネル音量の対象")
	var ev: Array = SequenceCompiler.compile_song(p).filter(func(x: Dictionary) -> bool: return x.channel == p.channels[0].id)
	var note_vel: float = p.patterns[0].notes.filter(func(n: NoteData) -> bool: return n.channel_id == p.channels[0].id)[0].velocity
	_check(not ev.is_empty() and is_equal_approx(ev[0].velocity, note_vel), "Kick の velocity はノートの値のまま（チャンネル音量 %.2f を含まない）(%.2f)" % [p.channels[0].volume, ev[0].velocity if not ev.is_empty() else -1.0])
	for i in 7:
		um.undo()
	_check(p.automations.size() == 1, "Undo で元に戻る")


func _test_save_roundtrip(a: AutomationData) -> void:
	print("[save]")
	var path := "res://tests/out/automation_test.sfxproj"
	_check(pm.save_project(path) == OK, "保存")
	var q := SongProject.load_from_file(path)
	var b := q.find_automation(a.id)
	_check(b != null and b.name == a.name and b.length_ticks == a.length_ticks, "名前と長さ")
	_check(b != null and b.target.kind == "mixer_volume" and b.target.track == 2 and typeof(b.target.track) == TYPE_INT, "対象（数値は int）")
	_check(b != null and b.points.size() == a.points.size() and b.points[1].is_equal_approx(a.points[1]), "点")
	var qc: Array = q.clips.filter(func(c: ClipData) -> bool: return c.automation_id == a.id)
	_check(qc.size() == 1, "クリップ")


func _test_render_uses_automation(a: AutomationData) -> void:
	print("[render] 書き出しにもオートメーションがかかる")
	var p := SongProject.create_default()
	var r1 := SongRenderer.new(p)
	while not r1.step():
		pass
	var b := AutomationData.new()
	b.id = p.new_id()
	b.target = AutomationTarget.mixer_volume(0)
	b.length_ticks = 384
	b.points = PackedVector2Array([Vector2(0, 0.0), Vector2(384, 0.0)])
	p.automations.append(b)
	var c := ClipData.create(3, 0, 0)
	c.automation_id = b.id
	p.clips.append(c)
	var r2 := SongRenderer.new(p)
	while not r2.step():
		pass
	_check(r1.engine.peak(r1.frames, 0, 44100) > 0.1 and r2.engine.peak(r2.frames, 0, 44100) < 0.001, "マスター音量 0 のオートメーションで無音になる")


func _test_delete(a: AutomationData) -> void:
	print("[delete]")
	var n: int = pm.project.clips.size()
	pm.delete_automation(a)
	_check(pm.project.automations.is_empty() and pm.project.clips.size() == n - 1, "クリップごと消える")
	_check(editor._empty.visible, "編集画面は案内に戻る")
	um.undo()
	_check(pm.project.find_automation(a.id) == a and pm.project.clips.size() == n, "Undo で戻る")
