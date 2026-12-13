class_name VoiceNotes
extends RefCounted
## 歌の 1 音ずつの直し（ChannelData.voice_notes）の計算。
## 1 音は {start, end, to_start, to_end, key, shift}:
##   start / end       元の音での位置（0..1）
##   to_start / to_end 直した後の位置（0..1。全体の長さは変わらない。音と音の間が伸び縮みする）
##   key               歌った高さの真ん中（ノート番号、小数あり）
##   shift             動かす高さ（半音）
## 変える関数はどれも、渡した配列を書き換えずに新しい配列を返す（Undo の履歴と共有しないため）。

const LINK_SEC := 0.12 ## 間がこれより短い音どうしは、つながっているとみなす（子音の長さを保ったまま、隣の端も一緒に動かす）
const MIN_GAP_SEC := 0.05 ## 離れている音どうしの間は、これより詰めない
const MIN_SEC := 0.03
const MIN_RATE := 0.25 ## 1 音を縮める・伸ばす限度（元の長さに対する倍率）
const MAX_RATE := 4.0
const FIELDS := ["start", "end", "to_start", "to_end", "key", "shift"]


## エンジンの get_voice_notes() の結果から作る（まだ何も直していない）
static func from_detected(p_found: Array) -> Array:
	var out := []
	for n in p_found:
		out.append({"start": float(n.start), "end": float(n.end), "to_start": float(n.start), "to_end": float(n.end), "key": float(n.key), "shift": 0.0})
	return out


## 読み込んだ値を整える（形のおかしいもの・順番が逆のものは捨てる）
static func sanitize(p_data: Variant) -> Array:
	var out := []
	if typeof(p_data) != TYPE_ARRAY:
		return out
	var src := 0.0
	var dst := 0.0
	for n in p_data:
		if typeof(n) != TYPE_DICTIONARY or not n.has_all(FIELDS):
			continue
		var d := {}
		for k in FIELDS:
			d[k] = float(n[k])
		if d.start < src - 0.00001 or d.to_start < dst - 0.00001 or d.end <= d.start or d.to_end <= d.to_start or d.end > 1.00001 or d.to_end > 1.00001:
			continue
		src = d.end
		dst = d.to_end
		out.append(d)
	return out


static func is_note_edited(n: Dictionary) -> bool:
	return absf(n.shift) > 0.0001 or absf(n.to_start - n.start) > 0.000002 or absf(n.to_end - n.end) > 0.000002


## 音が変わる直しがあるか（分けた・つないだだけなら false）
static func is_edited(p_notes: Array) -> bool:
	return p_notes.any(is_note_edited)


## 元の位置 → 直した後の位置
static func to_edited(p_notes: Array, p_pos: float) -> float:
	return _convert(p_notes, p_pos, ["start", "end"], ["to_start", "to_end"])


## 直した後の位置 → 元の位置
static func to_source(p_notes: Array, p_pos: float) -> float:
	return _convert(p_notes, p_pos, ["to_start", "to_end"], ["start", "end"])


static func _convert(p_notes: Array, p_pos: float, p_from: Array, p_to: Array) -> float:
	var a0 := 0.0
	var b0 := 0.0
	for n in p_notes:
		for i in 2:
			var a1: float = n[p_from[i]]
			var b1: float = n[p_to[i]]
			if p_pos < a1:
				return remap(p_pos, a0, a1, b0, b1)
			a0 = a1
			b0 = b1
	return remap(p_pos, a0, 1.0, b0, 1.0) if a0 < 1.0 else p_pos


static func _min_len(n: Dictionary, p_secs: float) -> float:
	return minf(n.end - n.start, maxf((n.end - n.start) * MIN_RATE, MIN_SEC / p_secs))


static func _linked(a: Dictionary, b: Dictionary, p_secs: float) -> bool:
	return (b.start - a.end) * p_secs < LINK_SEC


## 音 i の始まり（p_right なら終わり）を p_to（直した後の位置）まで動かす。行ける所までで止まる
static func move_edge(p_notes: Array, p_index: int, p_right: bool, p_to: float, p_secs: float) -> Array:
	var out := p_notes.duplicate(true)
	var n: Dictionary = out[p_index]
	var here: float = n.to_end if p_right else n.to_start
	var other: Variant = null
	if p_right and p_index + 1 < out.size():
		other = out[p_index + 1]
	elif not p_right and p_index > 0:
		other = out[p_index - 1]
	var linked: bool = other != null and (_linked(n, other, p_secs) if p_right else _linked(other, n, p_secs))
	var own := _flex(n, p_secs)
	if not p_right: # 左端は、左へ動かすと伸びる
		own = Vector2(own.y, own.x)
	var room := _room(out, p_index, p_right, p_secs)
	var d := clampf(p_to - here, maxf(-own.x, room.x), minf(own.y, room.y))
	if p_right:
		n.to_end += d
		if linked:
			other.to_start += d
	else:
		n.to_start += d
		if linked:
			other.to_end += d
	return out


## x: 縮められる量、y: 伸ばせる量
static func _flex(n: Dictionary, p_secs: float) -> Vector2:
	var length: float = n.to_end - n.to_start
	return Vector2(maxf(0.0, length - _min_len(n, p_secs)), maxf(0.0, (n.end - n.start) * MAX_RATE - length))


## 音 i の端を動かしてよい幅（x: 左へ（負）、y: 右へ）。隣の音・ファイルの端で決まる
static func _room(p_notes: Array, p_index: int, p_right: bool, p_secs: float) -> Vector2:
	var n: Dictionary = p_notes[p_index]
	if p_right:
		if p_index + 1 >= p_notes.size():
			return Vector2(-INF, maxf(0.0, 1.0 - minf(1.0 - n.end, MIN_GAP_SEC / p_secs) - n.to_end))
		var b: Dictionary = p_notes[p_index + 1]
		if _linked(n, b, p_secs): # 右の音は、こちらが伸びた分だけ縮む
			var f := _flex(b, p_secs)
			return Vector2(-f.y, f.x)
		return Vector2(-INF, maxf(0.0, b.to_start - n.to_end - MIN_GAP_SEC / p_secs))
	if p_index == 0:
		return Vector2(minf(0.0, minf(n.start, MIN_GAP_SEC / p_secs) - n.to_start), INF)
	var a: Dictionary = p_notes[p_index - 1]
	if _linked(a, n, p_secs):
		var f := _flex(a, p_secs)
		return Vector2(-f.x, f.y)
	return Vector2(minf(0.0, a.to_end - n.to_start + MIN_GAP_SEC / p_secs), INF)


## 選んだ音（番号の配列）を、長さを変えずに前後へ動かす。隣の選んでいない音とつながっていれば、その端が付いてくる
static func move_time(p_notes: Array, p_indices: Array, p_delta: float, p_secs: float) -> Array:
	var out := p_notes.duplicate(true)
	var d := p_delta
	for i in p_indices:
		if not p_indices.has(i - 1):
			d = clampf(d, _room(p_notes, i, false, p_secs).x, _room(p_notes, i, false, p_secs).y)
		if not p_indices.has(i + 1):
			d = clampf(d, _room(p_notes, i, true, p_secs).x, _room(p_notes, i, true, p_secs).y)
	for i in p_indices:
		out[i].to_start += d
		out[i].to_end += d
		if i > 0 and not p_indices.has(i - 1) and _linked(out[i - 1], out[i], p_secs):
			out[i - 1].to_end += d
		if i + 1 < out.size() and not p_indices.has(i + 1) and _linked(out[i], out[i + 1], p_secs):
			out[i + 1].to_start += d
	return out


static func shift_pitch(p_notes: Array, p_indices: Array, p_semitones: float) -> Array:
	var out := p_notes.duplicate(true)
	for i in p_indices:
		out[i].shift = clampf(out[i].shift + p_semitones, -24.0, 24.0)
	return out


## 一番近い音階の音にぴったり合わせる。p_mask は使う音（bit 0 = C）、p_offset は全体に掛かるピッチ（半音）
static func snap_pitch(p_notes: Array, p_indices: Array, p_mask: int, p_offset := 0.0) -> Array:
	var out := p_notes.duplicate(true)
	for i in p_indices:
		var now: float = out[i].key + out[i].shift + p_offset
		out[i].shift += nearest_key(now, p_mask) - now
	return out


static func nearest_key(p_key: float, p_mask: int) -> int:
	var best := roundi(p_key)
	var dist := INF
	for k in range(floori(p_key) - 12, ceili(p_key) + 13):
		if (p_mask >> posmod(k, 12)) & 1 and absf(k - p_key) < dist:
			dist = absf(k - p_key)
			best = k
	return best


## 高さ・長さ・位置を元に戻す。位置は、隣の音とぶつかる手前まで
static func reset_notes(p_notes: Array, p_indices: Array) -> Array:
	var out := p_notes.duplicate(true)
	for i in p_indices:
		out[i].shift = 0.0
		out[i].to_start = out[i].start
		out[i].to_end = out[i].end
	for i in p_indices:
		# 選んでいない隣が動いたままなら、その分だけ譲る
		if i > 0 and not p_indices.has(i - 1) and out[i].to_start < out[i - 1].to_end:
			out[i].to_start = out[i - 1].to_end
		if i + 1 < out.size() and not p_indices.has(i + 1) and out[i].to_end > out[i + 1].to_start:
			out[i].to_end = out[i + 1].to_start
		if out[i].to_end - out[i].to_start < (out[i].end - out[i].start) * MIN_RATE:
			out[i] = p_notes[i].duplicate() # 入りきらないので、位置はそのままにして高さだけ戻す
			out[i].shift = 0.0
	return out


## 音 i を、直した後の位置 p_pos で 2 つに分ける。短すぎて分けられなければ元のまま
static func split(p_notes: Array, p_index: int, p_pos: float, p_secs: float) -> Array:
	var out := p_notes.duplicate(true)
	var a: Dictionary = out[p_index]
	if (p_pos - a.to_start) * p_secs < MIN_SEC or (a.to_end - p_pos) * p_secs < MIN_SEC:
		return out
	var b := a.duplicate()
	var cut := remap(p_pos, a.to_start, a.to_end, a.start, a.end)
	a.end = cut
	a.to_end = p_pos
	b.start = cut
	b.to_start = p_pos
	out.insert(p_index + 1, b)
	return out


## 音 i と次の音を 1 つにまとめる（高さは長いほうに合わせる）
static func join(p_notes: Array, p_index: int) -> Array:
	var out := p_notes.duplicate(true)
	if p_index + 1 >= out.size():
		return out
	var a: Dictionary = out[p_index]
	var b: Dictionary = out[p_index + 1]
	if b.end - b.start > a.end - a.start:
		a.key = b.key
		a.shift = b.shift
	a.end = b.end
	a.to_end = b.to_end
	out.remove_at(p_index + 1)
	return out
