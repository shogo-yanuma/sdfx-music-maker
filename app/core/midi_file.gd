class_name MidiFile
extends RefCounted
## 標準 MIDI ファイル（.mid、フォーマット 0 / 1）を読む。
## ノートは「パート」（MIDI のトラック × チャンネル）ごとに分けて返す。フォーマット 0 のようにチャンネルが混ざっていても分かれる。

var division := 96 ## 4 分音符あたりの tick
var parts: Array = [] ## [{name, channel(0..15), program, notes: [{tick, length, key, velocity}]}]（ノートがあるものだけ）
var tempos: Array = [] ## [[tick, bpm], ...]（tick 昇順）
var time_signature := Vector2i(4, 4)
var error := ""


## 最初のテンポ（無ければ 120）
func first_bpm() -> float:
	return tempos[0][1] if not tempos.is_empty() else 120.0


## 途中のテンポの切り替え（プロジェクトの tick に直した [{tick, bpm}]。tick 0 の分と、前と同じテンポは除く）
func tempo_changes(p_ppq: int) -> Array:
	var r := []
	var prev := first_bpm()
	for t in tempos:
		var tick := roundi(float(t[0]) * p_ppq / division)
		if tick <= 0 or is_equal_approx(float(t[1]), prev):
			continue
		r = r.filter(func(c: Dictionary) -> bool: return c.tick != tick)
		r.append({"tick": tick, "bpm": float(t[1])})
		prev = float(t[1])
	return r


func note_count() -> int:
	var n := 0
	for p in parts:
		n += p.notes.size()
	return n


## 最後のノートの終わり（MIDI の tick）
func end_tick() -> int:
	var e := 0
	for p in parts:
		for n in p.notes:
			e = maxi(e, n.tick + n.length)
	return e


static func load_file(p_path: String) -> MidiFile:
	var bytes := FileAccess.get_file_as_bytes(p_path)
	var m := MidiFile.new()
	if bytes.is_empty():
		m.error = "ファイルを開けません: %s" % p_path
		return m
	m.parse(bytes)
	return m


func parse(p_bytes: PackedByteArray) -> void:
	var r := _Reader.new(p_bytes)
	if r.read_tag() != "MThd":
		error = "MIDI ファイルではありません"
		return
	var hlen := r.u32()
	var format := r.u16()
	var ntrks := r.u16()
	var div := r.u16()
	r.pos += hlen - 6
	if div & 0x8000:
		error = "SMPTE 形式の時間単位には対応していません"
		return
	if format > 1:
		error = "フォーマット %d の MIDI ファイルには対応していません（0 と 1 のみ）" % format
		return
	division = maxi(1, div)
	for ti in ntrks:
		if r.pos + 8 > p_bytes.size():
			break
		var tag := r.read_tag()
		var tlen := r.u32()
		var end := mini(r.pos + tlen, p_bytes.size())
		if tag != "MTrk":
			r.pos = end
			continue
		_parse_track(r, end, ti)
		r.pos = end
	tempos.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	if parts.is_empty():
		error = "ノートが入っていません"


func _parse_track(r: _Reader, p_end: int, p_index: int) -> void:
	var tick := 0
	var status := 0
	var track_name := ""
	var by_channel := {} # MIDI チャンネル -> {notes, program}
	var open := {} # ch * 128 + key -> [[開始 tick, velocity], ...]（同じ音が重なったら先に鳴ったものから閉じる）
	while r.pos < p_end:
		tick += r.varlen()
		if r.pos >= p_end:
			break
		var b := r.u8()
		if b == 0xFF:
			var type := r.u8()
			var len := r.varlen()
			var data := r.bytes(len)
			match type:
				0x03:
					track_name = decode_text(data)
				0x51:
					if data.size() >= 3:
						var us := (data[0] << 16) | (data[1] << 8) | data[2]
						if us > 0:
							tempos.append([tick, snappedf(60000000.0 / us, 0.01)])
				0x58:
					if data.size() >= 2:
						time_signature = Vector2i(data[0], 1 << data[1])
				0x2F:
					break
			continue
		if b == 0xF0 or b == 0xF7:
			r.pos += r.varlen()
			continue
		var d1: int
		if b & 0x80:
			status = b
			d1 = r.u8()
		else:
			d1 = b # ランニングステータス
		var kind := status & 0xF0
		var ch := status & 0x0F
		match kind:
			0x80, 0x90:
				var vel := r.u8()
				var k := ch * 128 + d1
				if kind == 0x90 and vel > 0:
					if not open.has(k):
						open[k] = []
					open[k].append([tick, vel])
				elif open.has(k) and not open[k].is_empty():
					var st: Array = open[k].pop_front()
					_add_note(by_channel, ch, st[0], tick - st[0], d1, st[1])
			0xA0, 0xB0, 0xE0:
				r.u8()
			0xC0:
				if not by_channel.has(ch):
					by_channel[ch] = {"notes": [], "program": d1}
				else:
					by_channel[ch].program = d1
			0xD0:
				pass
	# 閉じていない音はトラックの終わりまで
	for k in open:
		for st in open[k]:
			_add_note(by_channel, k / 128, st[0], maxi(1, tick - st[0]), k % 128, st[1])
	var chans := by_channel.keys()
	chans.sort()
	var with_notes := chans.filter(func(c: int) -> bool: return not by_channel[c].notes.is_empty())
	for c in with_notes:
		var notes: Array = by_channel[c].notes
		notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.tick < b.tick or (a.tick == b.tick and a.key < b.key))
		var name := track_name.strip_edges()
		if name == "":
			name = "Track %d" % (p_index + 1)
		if with_notes.size() > 1:
			# 1 つのトラックに複数のチャンネル（フォーマット 0 など）: トラック名は曲名のことが多いので、楽器の名前で分ける
			var program := int(by_channel[c].get("program", 0))
			name = "%s (ch %d)" % ["ドラム" if c == 9 else GmCatalog.program_name(program), c + 1]
		parts.append({"name": name, "channel": c, "program": int(by_channel[c].get("program", 0)), "notes": notes})


func _add_note(p_by_channel: Dictionary, p_ch: int, p_tick: int, p_len: int, p_key: int, p_vel: int) -> void:
	if not p_by_channel.has(p_ch):
		p_by_channel[p_ch] = {"notes": [], "program": 0}
	p_by_channel[p_ch].notes.append({"tick": p_tick, "length": maxi(1, p_len), "key": p_key, "velocity": p_vel / 127.0})


class _Reader:
	var data: PackedByteArray
	var pos := 0

	func _init(p_data: PackedByteArray) -> void:
		data = p_data

	func u8() -> int:
		if pos >= data.size():
			pos += 1
			return 0
		pos += 1
		return data[pos - 1]

	func u16() -> int:
		return (u8() << 8) | u8()

	func u32() -> int:
		return (u16() << 16) | u16()

	func varlen() -> int:
		var v := 0
		for i in 4:
			var b := u8()
			v = (v << 7) | (b & 0x7F)
			if not (b & 0x80):
				break
		return v

	func bytes(p_len: int) -> PackedByteArray:
		var out := data.slice(pos, mini(pos + p_len, data.size()))
		pos += p_len
		return out

	func read_tag() -> String:
		return bytes(4).get_string_from_ascii()


## MIDI の文字（トラック名など）。文字コードの決まりが無いので、UTF-8 として正しければ UTF-8、
## そうでなければ Shift_JIS（日本の MIDI ファイルに多い）、それも読めなければ Latin-1 として読む
static func decode_text(p_bytes: PackedByteArray) -> String:
	if p_bytes.is_empty():
		return ""
	if is_valid_utf8(p_bytes):
		return p_bytes.get_string_from_utf8()
	var sjis := p_bytes.get_string_from_multibyte_char("Shift_JIS")
	if sjis != "":
		return sjis
	var s := ""
	for c in p_bytes:
		s += char(c)
	return s


## 正しい UTF-8 の並びか（ASCII だけでも true）
static func is_valid_utf8(p_bytes: PackedByteArray) -> bool:
	var i := 0
	var n := p_bytes.size()
	while i < n:
		var c := p_bytes[i]
		var extra := 0
		if c < 0x80:
			extra = 0
		elif c >= 0xC2 and c <= 0xDF:
			extra = 1
		elif c >= 0xE0 and c <= 0xEF:
			extra = 2
		elif c >= 0xF0 and c <= 0xF4:
			extra = 3
		else:
			return false
		if i + extra >= n and extra > 0:
			return false
		for k in range(1, extra + 1):
			if p_bytes[i + k] & 0xC0 != 0x80:
				return false
		i += extra + 1
	return true
