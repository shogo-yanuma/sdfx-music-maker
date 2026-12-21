extends SceneTree
## チャンネルを重ねる（レイヤー）: 曲の展開（ミュート・ソロ・1 段だけ・音量のオートメーション）、保存、
## 鍵盤の演奏と試聴、書き出しの音、ピアノロールの「⧉ 重ねる」と Undo。
## 実行: Godot --headless --path . -s res://tests/test_layer.gd

const RATE := 44100

var _failed := 0
var pm
var um
var live
var engine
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
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	live = root.get_node("LiveInput")
	engine = root.get_node("AudioEngine")
	await process_frame
	_test_compile()
	_test_save()
	await _test_live()
	await _test_ui()
	_test_export()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _wait_until(p_cond: Callable, p_timeout := 3.0) -> void:
	var t := 0.0
	while not p_cond.call() and t < p_timeout:
		await create_timer(0.05).timeout
		t += 0.05


func _chan(p_id: int, p_volume: float, p_track: int) -> ChannelData:
	var c := ChannelData.new()
	c.id = p_id
	c.name = "ch%d" % p_id
	c.volume = p_volume
	c.mixer_track = p_track
	return c


## 1 つのノート（チャンネル 1）から出るイベントの [チャンネル, 音量, トラック]
func _sounding(p: SongProject) -> Array:
	var events := SequenceCompiler.compile_pattern(p, p.patterns[0])
	return events.map(func(e: Dictionary) -> Array: return [e.channel, snappedf(e.velocity, 0.001), e.track])


func _test_compile() -> void:
	print("[compile] 曲の展開")
	var p := SongProject.new()
	var a := _chan(1, 0.8, 1)
	var b := _chan(2, 0.5, 3)
	b.pan = 0.3
	var c := _chan(3, 1.0, 0)
	p.channels.assign([a, b, c])
	var pat := PatternData.new()
	pat.id = 10
	pat.notes.append(NoteData.create(1, 0, 48, 60, 1.0))
	p.patterns.append(pat)
	_check(_sounding(p) == [[1, 0.8, 1]], "重ねていなければ 1 つだけ")
	a.layers = [2, 3, 1, 999]
	_check(_sounding(p) == [[1, 0.8, 1], [2, 0.5, 3], [3, 1.0, 0]], "重ねたチャンネルも、それぞれの音量・トラックで鳴る（自分と無いチャンネルは無視）")
	var ev: Array = SequenceCompiler.compile_pattern(p, pat)
	_check(ev[1].pan == 0.3 and ev[1].key == 60 and ev[1].sample == 2, "パン・高さ・楽器も重ねた先のもの")
	b.muted = true
	_check(_sounding(p) == [[1, 0.8, 1], [3, 1.0, 0]], "重ねた先をミュートすると、その音だけ消える")
	b.muted = false
	a.muted = true
	_check(_sounding(p).is_empty(), "元をミュートすると全部消える")
	a.muted = false
	a.solo = true
	_check(_sounding(p).size() == 3, "元をソロにすると、重ねた音も鳴る")
	a.solo = false
	c.solo = true
	_check(_sounding(p).is_empty(), "別のチャンネルのソロ中は、元ごと鳴らない")
	c.solo = false
	b.layers = [1, 3]
	_check(_sounding(p).size() == 3, "重ねた先の重ねは見ない（1 段だけ。ぐるぐる回らない）")

	# 曲: 重ねた先の音量をオートメーションで動かしていれば、velocity に音量を含めない
	var clip := ClipData.create(0, 0, pat.id)
	p.clips.append(clip)
	var auto := AutomationData.new()
	auto.id = 20
	auto.target = {"kind": "channel_volume", "channel_id": 2}
	auto.points = PackedVector2Array([Vector2(0, 0.5)])
	p.automations.append(auto)
	var aclip := ClipData.new()
	aclip.automation_id = auto.id
	aclip.length_ticks = 96
	p.clips.append(aclip)
	var song: Array = SequenceCompiler.compile_song(p)
	var vols := song.map(func(e: Dictionary) -> float: return snappedf(e.velocity, 0.001))
	_check(song.size() == 3 and vols == [0.8, 1.0, 1.0], "曲の展開でも重なる・オートメーション中の音量はエンジンで掛ける %s" % [vols])


func _test_save() -> void:
	print("[save] 保存")
	var c := _chan(4, 0.8, 0)
	c.layers = [7, 9]
	var back := ChannelData.from_dict(JSON.parse_string(JSON.stringify(c.to_dict(""))), "")
	_check(back.layers == [7, 9], "保存して読み込める")
	var d := c.to_dict("")
	d.layers = [7, 7, 4, "x", 9.0]
	_check(ChannelData.from_dict(d, "").layers == [7, 9], "読むときに重なり・自分・おかしな値を外す")
	_check(ChannelData.from_dict({"id": 1}, "").layers.is_empty(), "古い曲は重ねなし")


func _test_live() -> void:
	print("[live] 鍵盤の演奏と試聴")
	var p: SongProject = pm.project
	var piano: ChannelData = pm.add_synth_channel("ピアノ役")
	var pad: ChannelData = pm.add_synth_channel("パッド役")
	pm.update_channel(piano, {"layers": [pad.id]})
	pm.select_channel(piano.id)
	live.set_pc_keyboard(true)
	live.note_on("test", 60, 1.0)
	_check(live._held["test"].sounding == [piano.id, pad.id], "鍵盤 1 つで、重ねたチャンネルも鳴らす")
	await _wait_until(func() -> bool: return engine.stream.get_active_voice_count() >= 2)
	_check(engine.stream.get_active_voice_count() >= 2, "エンジンで 2 つ鳴っている (%d 声)" % engine.stream.get_active_voice_count())
	live.note_off("test")
	await _wait_until(func() -> bool: return engine.stream.get_active_voice_count() == 0, 6.0)
	_check(engine.stream.get_active_voice_count() == 0, "離すと両方止まる")
	pm.update_channel(pad, {"muted": true})
	live.note_on("test", 62, 1.0)
	_check(live._held["test"].sounding == [piano.id], "ミュートした重ねは鳴らさない")
	live.release_all()
	pm.update_channel(pad, {"muted": false})
	_check(p.layer_channels(piano) == ([pad] as Array[ChannelData]), "layer_channels")


func _test_ui() -> void:
	print("[ui] ピアノロールの「⧉ 重ねる」")
	var p: SongProject = pm.project
	var piano: ChannelData = p.channels.filter(func(c: ChannelData) -> bool: return c.name == "ピアノ役")[0]
	var pad: ChannelData = p.channels.filter(func(c: ChannelData) -> bool: return c.name == "パッド役")[0]
	pm.update_channel(piano, {"layers": []})
	main._show_tab(main.TAB_PIANO_ROLL)
	await process_frame
	var roll = main.find_children("*", "PianoRoll", true, false)[0]
	pm.select_channel(piano.id)
	_check(roll._layer_button.text == "⧉ 重ねる", "はじめは重ねていない")
	roll._fill_layer_menu()
	var ids := []
	for i in roll._layer_menu.item_count:
		ids.append(roll._layer_menu.get_item_id(i))
	_check(not ids.has(piano.id) and ids.has(pad.id) and ids.size() == p.channels.size() - 1, "一覧は自分以外のチャンネル")
	var before: Array = piano.layers
	roll.toggle_layer(pad.id)
	_check(piano.layers == [pad.id] and before.is_empty(), "選ぶと重なる（前の配列は書き換えない）")
	_check(roll._layer_button.text == "⧉ 重ねる: パッド役", "ボタンに重ねたチャンネルが出る (%s)" % roll._layer_button.text)
	roll._fill_layer_menu()
	var idx: int = roll._layer_menu.get_item_index(pad.id)
	_check(roll._layer_menu.is_item_checked(idx), "メニューにチェックが付く")
	pm.select_channel(pad.id)
	_check(roll._layer_button.text == "⧉ 重ねる", "チャンネルを切り替えると、そのチャンネルの設定になる")
	pm.select_channel(piano.id)
	roll.toggle_layer(pad.id)
	_check(piano.layers.is_empty(), "もう一度選ぶと外れる")
	um.undo()
	_check(piano.layers == [pad.id], "Undo で戻る")
	um.undo()
	_check(piano.layers.is_empty() and roll._layer_button.text == "⧉ 重ねる", "もう一度 Undo")
	um.redo()
	pm.remove_channel(pad)
	_check(roll._layer_button.text == "⧉ 重ねる" and p.layer_channels(piano).is_empty(), "重ねたチャンネルを消すと、重ねもなくなる")
	um.undo()
	_check(p.layer_channels(piano).size() == 1, "消したのを Undo すると、重ねも戻る")


func _test_export() -> void:
	print("[export] 書き出しの音")
	var p := SongProject.create_default()
	p.channels.clear()
	p.clips.clear()
	p.mixer_tracks[0].effects.clear() # リミッターで頭打ちにしない
	var sine := {"osc1_wave": 3, "osc1_level": 1.0, "cutoff": 20000.0, "amp_attack": 0.5, "amp_sustain": 1.0, "amp_release": 5.0, "volume": 0.5, "spread": 0.0, "phase_mode": 1}
	var a := _chan(p.new_id(), 0.5, 0)
	a.type = ChannelData.TYPE_SYNTH
	a.synth = SynthCatalog.sanitize(sine)
	var b := _chan(p.new_id(), 0.5, 0)
	b.type = ChannelData.TYPE_SYNTH
	b.synth = SynthCatalog.sanitize(sine)
	p.channels.assign([a, b])
	var pat: PatternData = p.patterns[0]
	pat.notes.clear()
	pat.notes.append(NoteData.create(a.id, 0, p.ppq, 69, 1.0))
	p.clips.append(ClipData.create(0, 0, pat.id))
	var solo := _peak(p)
	a.layers = [b.id]
	var both := _peak(p)
	_check(solo > 0.05 and absf(both / solo - 2.0) < 0.1, "書き出しでも重ねた音が足される (%.3f → %.3f)" % [solo, both])


func _peak(p: SongProject) -> float:
	var r := SongRenderer.new(p)
	while not r.step():
		pass
	var m := 0.0
	for i in mini(r.frames.size(), RATE / 4):
		m = maxf(m, absf(r.frames[i].x))
	return m
