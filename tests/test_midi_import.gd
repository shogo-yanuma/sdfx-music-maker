extends TestBase
## MIDI ファイルの読み込み: 解析（フォーマット 0/1・ランニングステータス・ベロシティ 0）、
## パターンへの分割と使い回し、チャンネルの作成、プレイリスト、テンポ、Undo、ダイアログ。
## 実行: Godot --headless --path . -s res://tests/test_midi_import.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

const DIV := 480

var pm
var um
var main: Control


func _run() -> void:
	TestUtil.isolate_settings()
	# 本物の user://sound_packs に GM 音源が入っていても使わない（ダイアログの既定が GM に変わるため）
	SoundPacks.user_root = "res://tests/out/midi_no_packs/"
	_test_parse()
	_test_parse_format0()
	_test_parse_errors()
	_test_text_encoding()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	await process_frame
	_test_import_new_channels()
	_test_import_selected_channel()
	_test_dialog()


# ------------------------------------------------------------
# MIDI のバイト列を作る
# ------------------------------------------------------------

static func _varlen(v: int) -> PackedByteArray:
	var out := PackedByteArray([v & 0x7F])
	v >>= 7
	while v > 0:
		out.insert(0, (v & 0x7F) | 0x80)
		v >>= 7
	return out


static func _u32(v: int) -> PackedByteArray:
	return PackedByteArray([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF])


## p_events: [[絶対 tick, bytes(PackedByteArray)], ...]
static func _track(p_events: Array) -> PackedByteArray:
	p_events.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var body := PackedByteArray()
	var last := 0
	for e in p_events:
		body.append_array(_varlen(e[0] - last))
		body.append_array(e[1])
		last = e[0]
	body.append_array(PackedByteArray([0, 0xFF, 0x2F, 0]))
	var out := "MTrk".to_ascii_buffer()
	out.append_array(_u32(body.size()))
	out.append_array(body)
	return out


static func _file(p_format: int, p_tracks: Array) -> PackedByteArray:
	var out := "MThd".to_ascii_buffer()
	out.append_array(_u32(6))
	out.append_array(PackedByteArray([0, p_format, 0, p_tracks.size(), DIV >> 8, DIV & 0xFF]))
	for t in p_tracks:
		out.append_array(t)
	return out


static func _name(p_name: String) -> PackedByteArray:
	var b := p_name.to_utf8_buffer()
	var out := PackedByteArray([0xFF, 0x03])
	out.append_array(_varlen(b.size()))
	out.append_array(b)
	return out


static func _note(p_events: Array, p_ch: int, p_tick: int, p_len: int, p_key: int, p_vel := 100) -> void:
	p_events.append([p_tick, PackedByteArray([0x90 | p_ch, p_key, p_vel])])
	p_events.append([p_tick + p_len, PackedByteArray([0x80 | p_ch, p_key, 0])])


## テンポ 174・4/4 のトラックと、Lead（4 小節の同じフレーズ × 2 ＋ 空白 4 小節 ＋ 違うフレーズ 1 小節）と Bass
static func _song_bytes() -> PackedByteArray:
	var bar := DIV * 4
	var tempo := [[0, _name("Tempo")], [0, PackedByteArray([0xFF, 0x51, 3]) + PackedByteArray([0x05, 0x43, 0x5A])], # 344922us = 173.95
		[0, PackedByteArray([0xFF, 0x58, 4, 4, 2, 24, 8])]]
	var lead := [[0, _name("Lead")], [0, PackedByteArray([0xC0, 81])]]
	for rep in 2:
		for i in 16:
			_note(lead, 0, rep * bar * 4 + i * DIV, DIV / 2, 72 + (i % 4))
	_note(lead, 0, bar * 12, DIV, 84) # 13 小節目だけ違う
	var bass := [[0, _name("Bass")]]
	for i in [0, 1, 2, 3, 4, 5, 6, 7, 12]: # 9〜12 小節目は空ける
		_note(bass, 1, i * bar, bar - 10, 36)
	return _file(1, [_track(tempo), _track(lead), _track(bass)])


# ------------------------------------------------------------

func _test_parse() -> void:
	print("[parse] フォーマット 1")
	var m := MidiFile.new()
	m.parse(_song_bytes())
	_check(m.error.is_empty(), "エラーなし (%s)" % m.error)
	_check(m.division == DIV and absf(m.first_bpm() - 173.95) < 0.05, "分解能 %d・テンポ %s" % [m.division, m.first_bpm()])
	_check(m.time_signature == Vector2i(4, 4), "拍子 4/4")
	_check(m.parts.size() == 2 and m.parts[0].name == "Lead" and m.parts[1].name == "Bass", "ノートのあるパートだけ（テンポのトラックは除く）")
	_check(m.parts[0].notes.size() == 33 and m.parts[1].notes.size() == 9, "ノート数 Lead %d・Bass %d" % [m.parts[0].notes.size(), m.parts[1].notes.size()])
	var n: Dictionary = m.parts[0].notes[1]
	_check(n.tick == DIV and n.length == DIV / 2 and n.key == 73 and absf(n.velocity - 100 / 127.0) < 0.001, "位置・長さ・音・ベロシティ")
	_check(m.parts[0].program == 81, "プログラムチェンジ")


func _test_text_encoding() -> void:
	print("[text] トラック名の文字コード")
	var sjis := PackedByteArray([0x83, 0x73, 0x83, 0x41, 0x83, 0x6D]) # 「ピアノ」（Shift_JIS）
	_check(MidiFile.decode_text(sjis) == "ピアノ", "Shift_JIS の名前を読める (%s)" % MidiFile.decode_text(sjis))
	_check(MidiFile.decode_text("ベース".to_utf8_buffer()) == "ベース", "UTF-8 の名前はそのまま")
	_check(MidiFile.decode_text("Lead 1".to_ascii_buffer()) == "Lead 1", "ASCII はそのまま")
	_check(not MidiFile.is_valid_utf8(sjis) and MidiFile.is_valid_utf8("ピアノ".to_utf8_buffer()), "UTF-8 かどうかの見分け")
	_check(not MidiFile.is_valid_utf8(PackedByteArray([0xE3, 0x83])), "途中で切れた UTF-8 は正しくない")


func _test_parse_format0() -> void:
	print("[parse] フォーマット 0（チャンネルが混在）・ランニングステータス・ベロシティ 0 のノートオフ")
	# ランニングステータスで ch1 のノートオン（ベロシティ 0 で離す）を続ける
	var raw := PackedByteArray()
	raw.append_array(_varlen(0)); raw.append_array(PackedByteArray([0x90, 60, 100]))
	raw.append_array(_varlen(0)); raw.append_array(PackedByteArray([64, 90])) # ランニングステータス
	raw.append_array(_varlen(DIV)); raw.append_array(PackedByteArray([60, 0]))
	raw.append_array(_varlen(0)); raw.append_array(PackedByteArray([64, 0]))
	raw.append_array(_varlen(0)); raw.append_array(PackedByteArray([0x99, 38, 120])) # ch10
	raw.append_array(_varlen(DIV / 4)); raw.append_array(PackedByteArray([0x89, 38, 0]))
	raw.append_array(_varlen(0)); raw.append_array(PackedByteArray([0x91, 50, 80])) # 閉じない音
	raw.append_array(_varlen(DIV)); raw.append_array(PackedByteArray([0xFF, 0x2F, 0]))
	var trk := "MTrk".to_ascii_buffer()
	trk.append_array(_u32(raw.size()))
	trk.append_array(raw)
	var m := MidiFile.new()
	m.parse(_file(0, [trk]))
	_check(m.error.is_empty() and m.parts.size() == 3, "チャンネルごとに 3 パート (%d)" % m.parts.size())
	if m.parts.size() == 3:
		_check(m.parts[0].notes.size() == 2 and m.parts[0].notes[1].key == 64 and m.parts[0].notes[1].length == DIV, "ランニングステータスとベロシティ 0")
		_check(m.parts[0].name == "アコースティック・ピアノ (ch 1)" and m.parts[2].name == "ドラム (ch 10)" and m.parts[2].channel == 9,
			"1 つのトラックのパートは楽器の名前とチャンネル（ドラム = ch10）: %s / %s" % [m.parts[0].name, m.parts[2].name])
		_check(m.parts[1].notes[0].length == DIV, "閉じていない音はトラックの終わりまで")
		_check(MidiImporter.guess_preset(m.parts[2]) == "Chip Square", "ドラムのチャンネルは Chip Square")
	_check(absf(m.first_bpm() - 120.0) < 0.001, "テンポが無ければ 120")


func _test_parse_errors() -> void:
	print("[parse] 読めないファイル")
	var m := MidiFile.new()
	m.parse("RIFF0000WAVE".to_ascii_buffer())
	_check(not m.error.is_empty(), "MIDI でないもの: %s" % m.error)
	var e := MidiFile.new()
	e.parse(_file(1, [_track([[0, _name("Empty")]])]))
	_check(e.error == "ノートが入っていません", "ノートが無いもの")
	var missing := MidiFile.load_file("res://tests/out/does_not_exist.mid")
	_check(not missing.error.is_empty(), "存在しないファイル")


func _test_import_new_channels() -> void:
	print("[import] パートごとに新しいシンセ・8 小節ずつ")
	var p: SongProject = pm.project
	var m := MidiFile.new()
	m.parse(_song_bytes())
	var n_ch := p.channels.size()
	var n_pat := p.patterns.size()
	var n_clips := p.clips.size()
	var old_bpm := p.bpm
	var plan := MidiImporter.build(p, m, {"name": "song", "target_channel_id": -1, "section_bars": 4, "place": true})
	# 13 小節 → 4 小節ずつ: 1-4, 5-8（同じ）, 9-12（空）, 13
	_check(plan.bars == 13, "13 小節 (%d)" % plan.bars)
	_check(plan.patterns.size() == 2, "同じ区間は使い回し・空の区間は作らない → パターン 2 つ (%d)" % plan.patterns.size())
	_check(plan.clips.size() == 3, "クリップ 3 つ (%d)" % plan.clips.size())
	pm.import_midi(plan, m.first_bpm())
	_check(p.channels.size() == n_ch + 2 and p.patterns.size() == n_pat + 2 and p.clips.size() == n_clips + 3, "チャンネル・パターン・クリップが増える")
	var lead: ChannelData = p.channels[n_ch]
	var bass: ChannelData = p.channels[n_ch + 1]
	_check(lead.is_synth() and lead.name == "Lead" and bass.name == "Bass", "シンセのチャンネル（名前はパート名）")
	_check(lead.mixer_track > 0 and bass.mixer_track > 0 and lead.mixer_track != bass.mixer_track, "別々の空いているインサートへ (%d, %d)" % [lead.mixer_track, bass.mixer_track])
	_check(p.mixer_track(lead.mixer_track).name == "Lead", "インサートの名前もパート名")
	var pat1: PatternData = plan.patterns[0]
	_check(pat1.length_bars == 4 and pat1.notes_for_channel(lead.id).size() == 16 and pat1.notes_for_channel(bass.id).size() == 4, "パターン 1 の中身")
	var first: NoteData = pat1.notes_for_channel(lead.id)[1]
	_check(first.tick == p.ppq and first.length == p.ppq / 2, "tick をプロジェクトの分解能に換算 (%d, %d)" % [first.tick, first.length])
	var pat2: PatternData = plan.patterns[1]
	_check(pat2.length_bars == 1, "最後の区間は残りの長さ（1 小節）")
	var clips: Array = p.clips.slice(n_clips)
	var bar: int = p.ticks_per_bar()
	_check(clips[0].start_tick == 0 and clips[1].start_tick == bar * 4 and clips[2].start_tick == bar * 12, "区間の位置に並ぶ")
	_check(clips[0].pattern_id == clips[1].pattern_id, "同じパターンを 2 回置く")
	var tr: int = clips[0].track
	_check(clips.all(func(c: ClipData) -> bool: return c.track == tr) and p.track_name(tr) == "song", "同じトラックに並び、トラック名はファイル名")
	_check(absf(p.bpm - m.first_bpm()) < 0.01, "テンポを合わせる")
	_check(pm.current_pattern_id == pat1.id and pm.selected_channel_id == lead.id, "読み込んだパターンとチャンネルを選ぶ")
	_check(um.undo().begins_with("MIDI の読み込み"), "1 回の Undo")
	_check(p.channels.size() == n_ch and p.patterns.size() == n_pat and p.clips.size() == n_clips, "Undo で全部消える")
	_check(absf(p.bpm - old_bpm) < 0.001 and p.track_name(tr) == "Track %d" % (tr + 1), "テンポとトラック名も戻る")
	_check(p.mixer_track(lead.mixer_track).name != "Lead", "インサートの名前も戻る")
	um.redo()
	_check(p.channels.size() == n_ch + 2 and p.clips.size() == n_clips + 3, "Redo")
	um.undo()


func _test_import_selected_channel() -> void:
	print("[import] 選択中のチャンネルにまとめる・並べない")
	var p: SongProject = pm.project
	var m := MidiFile.new()
	m.parse(_song_bytes())
	var ch: ChannelData = p.channels[0]
	var n_ch := p.channels.size()
	var n_clips := p.clips.size()
	var plan := MidiImporter.build(p, m, {"name": "one", "target_channel_id": ch.id, "section_bars": 64, "place": false})
	pm.import_midi(plan)
	_check(p.channels.size() == n_ch and p.clips.size() == n_clips, "チャンネルもクリップも増えない")
	var pat: PatternData = plan.patterns[0]
	_check(plan.patterns.size() == 1 and pat.length_bars == 13 and pat.name == "one", "64 小節ごと → 1 パターン 13 小節")
	_check(pat.notes.size() == 42 and pat.notes_for_channel(ch.id).size() == 42, "全部のノートが選択中のチャンネルに")
	um.undo()


func _test_dialog() -> void:
	print("[dialog] 読み込みのダイアログ")
	var dir := ProjectSettings.globalize_path("res://tests/out")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("test_song.mid")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(_song_bytes())
	f.close()
	var d = main.midi_dialog
	_check(d.open_path(path) == "" and d.visible, "ファイルを開くとダイアログが出る")
	_check(d._summary.text.contains("パート 2") and d._summary.text.contains("ノート 42"), "概要: %s" % d._summary.text)
	_check(d._parts.text.contains("Lead") and d._parts.text.contains("Sub Bass"), "パートと選ぶプリセット:\n%s" % d._parts.text)
	var n_ch: int = pm.project.channels.size()
	d._tempo.button_pressed = false
	d.get_ok_button().pressed.emit()
	_check(pm.project.channels.size() == n_ch + 2, "「読み込む」で取り込む")
	um.undo()
	var bad := dir.path_join("not_midi.mid")
	f = FileAccess.open(bad, FileAccess.WRITE)
	f.store_string("hello")
	f.close()
	d.hide()
	var errors := []
	d.failed.connect(func(msg: String) -> void: errors.append(msg))
	_check(d.open_path(bad) != "" and errors.size() == 1, "MIDI でなければエラーを出す")
