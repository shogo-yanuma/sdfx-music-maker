class_name MidiWriter
extends RefCounted
## 曲（SONG のプレイリストの並び）を標準 MIDI ファイル（フォーマット 1）に書き出す。
##
##   トラック 0       : 曲名・拍子・テンポ（曲の途中のテンポの切り替えも）
##   トラック 1 以降   : 鳴るチャンネルごとに 1 本（チャンネル名・音量 CC7・パン CC10・ノート）
##
## ノートは再生・書き出しと同じ展開（SequenceCompiler.compile_song: クリップの繰り返し・途中で切った分・
## ミュート・ソロ・重ねたチャンネル）を使う。GM 音源のチャンネルは楽器番号（プログラムチェンジ）を書き、
## ドラムセットは MIDI の 10 ch に置く。それ以外（サンプル・シンセ・SFZ）はノートだけ（受け取った側ではピアノなどで鳴る）。
## ノートごとの逆再生・オートメーション・エフェクトは書かない。

const DRUM_CH := 9 ## MIDI の 10 ch（0 始まり）


## 拡張子が .mid / .midi でなければ .mid を付ける
static func normalize_path(p_path: String) -> String:
	return p_path if p_path.get_extension().to_lower() in ["mid", "midi"] else p_path + ".mid"


## 書き出す。{ok, path, error, tracks, notes}
static func write(p_project: SongProject, p_path: String) -> Dictionary:
	var path := normalize_path(p_path)
	var r := build(p_project)
	if not r.error.is_empty():
		return {"ok": false, "path": path, "error": r.error}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "path": path, "error": "書き込めません: %s（%s）" % [path, error_string(FileAccess.get_open_error())]}
	f.store_buffer(r.bytes)
	f.close()
	return {"ok": true, "path": path, "error": "", "tracks": r.tracks, "notes": r.notes}


## ファイルの中身を作る。{bytes, tracks（チャンネルのトラック数）, notes, error}
static func build(p_project: SongProject) -> Dictionary:
	var by_channel := {} # チャンネル id -> [イベント]
	for ev in SequenceCompiler.compile_song(p_project):
		if int(ev.key) < 0 or int(ev.key) > 127 or int(ev.length) <= 0:
			continue
		var cid := int(ev.channel)
		if not by_channel.has(cid):
			by_channel[cid] = []
		by_channel[cid].append(ev)
	if by_channel.is_empty():
		return {"bytes": PackedByteArray(), "tracks": 0, "notes": 0, "error": "書き出すノートがありません（プレイリストにパターンのクリップを置いてください）"}

	var tracks: Array[PackedByteArray] = [_tempo_track(p_project)]
	var next_ch := 0
	var notes := 0
	for ch in p_project.channels: # チャンネルラックの並び順
		if not by_channel.has(ch.id):
			continue
		var midi_ch := DRUM_CH
		if not ch.is_gm_drums():
			midi_ch = next_ch
			next_ch = (next_ch + 1) % 16
			if next_ch == DRUM_CH:
				next_ch += 1 # 10 ch はドラム用に空けておく（16 を超えたら最初から使い回す）
		var evs: Array = by_channel[ch.id]
		notes += evs.size()
		tracks.append(_channel_track(ch, midi_ch, evs))

	var out := PackedByteArray()
	out.append_array("MThd".to_ascii_buffer())
	_u32(out, 6)
	_u16(out, 1)
	_u16(out, tracks.size())
	_u16(out, p_project.ppq)
	for t in tracks:
		out.append_array("MTrk".to_ascii_buffer())
		_u32(out, t.size())
		out.append_array(t)
	return {"bytes": out, "tracks": tracks.size() - 1, "notes": notes, "error": ""}


static func _tempo_track(p_project: SongProject) -> PackedByteArray:
	var evs := [] # [tick, 並び順, bytes]
	evs.append([0, 0, _meta(0x03, p_project.title.to_utf8_buffer())])
	var dd := 0
	while (1 << dd) < p_project.beat_unit and dd < 7:
		dd += 1
	evs.append([0, 1, _meta(0x58, PackedByteArray([p_project.beats_per_bar, dd, 24, 8]))])
	evs.append([0, 2, _tempo(p_project.bpm)])
	for c in p_project.tempo_changes:
		evs.append([int(c.tick), 2, _tempo(float(c.bpm))])
	return _track_bytes(evs)


static func _channel_track(p_ch: ChannelData, p_midi_ch: int, p_events: Array) -> PackedByteArray:
	var evs := []
	evs.append([0, 0, _meta(0x03, p_ch.name.to_utf8_buffer())])
	if p_ch.is_soundfont():
		evs.append([0, 1, PackedByteArray([0xC0 | p_midi_ch, clampi(p_ch.sf_program, 0, 127)])])
	evs.append([0, 1, PackedByteArray([0xB0 | p_midi_ch, 7, clampi(roundi(127.0 * sqrt(maxf(0.0, p_ch.volume))), 0, 127)])])
	evs.append([0, 1, PackedByteArray([0xB0 | p_midi_ch, 10, clampi(roundi(64.0 + p_ch.pan * 63.5), 0, 127)])])
	for ev in p_events:
		var key := int(ev.key)
		var vel := clampi(roundi(float(ev.note_velocity) * 127.0), 1, 127)
		evs.append([int(ev.tick), 3, PackedByteArray([0x90 | p_midi_ch, key, vel])])
		evs.append([int(ev.tick) + int(ev.length), 2, PackedByteArray([0x80 | p_midi_ch, key, 0])]) # 同じ位置では離す方を先に
	return _track_bytes(evs)


## [tick, 並び順, bytes] を時刻順に並べ、差分の時間を付けて最後に End of Track を足す
static func _track_bytes(p_events: Array) -> PackedByteArray:
	p_events.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var out := PackedByteArray()
	var prev := 0
	for e in p_events:
		_vlq(out, maxi(0, int(e[0]) - prev))
		out.append_array(e[2])
		prev = maxi(prev, int(e[0]))
	_vlq(out, 0)
	out.append_array(PackedByteArray([0xFF, 0x2F, 0x00]))
	return out


static func _meta(p_type: int, p_data: PackedByteArray) -> PackedByteArray:
	var b := PackedByteArray([0xFF, p_type])
	_vlq(b, p_data.size())
	b.append_array(p_data)
	return b


static func _tempo(p_bpm: float) -> PackedByteArray:
	var us := clampi(roundi(60000000.0 / maxf(1.0, p_bpm)), 1, 0xFFFFFF)
	return _meta(0x51, PackedByteArray([(us >> 16) & 0xFF, (us >> 8) & 0xFF, us & 0xFF]))


static func _vlq(r_out: PackedByteArray, p_value: int) -> void:
	var v := p_value
	var bytes := [v & 0x7F]
	v >>= 7
	while v > 0:
		bytes.push_front((v & 0x7F) | 0x80)
		v >>= 7
	for b in bytes:
		r_out.append(b)


static func _u32(r_out: PackedByteArray, p_v: int) -> void:
	r_out.append_array(PackedByteArray([(p_v >> 24) & 0xFF, (p_v >> 16) & 0xFF, (p_v >> 8) & 0xFF, p_v & 0xFF]))


static func _u16(r_out: PackedByteArray, p_v: int) -> void:
	r_out.append_array(PackedByteArray([(p_v >> 8) & 0xFF, p_v & 0xFF]))
