class_name VoiceRecorder
extends RefCounted
## マイクの音を溜めて 1 つの録音（テイク）にする。時刻は呼ぶ側から秒で渡す（テストしやすいように）。
##
## 曲を流しながら録るときは、「録音の何秒目が曲の頭か」（lead）を求める。録音を始めた時刻と曲が鳴り始めた時刻は
## どちらも直接は分からないので、録音の間に何度も見比べて決める:
##   - マイク: 届いたフレーム数 ÷ レート − 時刻。まとめて届くので、届いた直後の値（＝最大）が正しい
##   - 曲    : 聞こえている位置（秒） − 時刻。中央値を使う（再生を始めた直後の古い位置を除くため）

const MAX_SECONDS := 600.0
const PEAK_BLOCK := 512 ## 波形の表示用に、この数のフレームごとの最大値を取っておく
const SYNC_SAMPLES := 600 ## 見比べる回数の上限（数秒ぶんあれば足りる）
const NORMALIZE_PEAK := 0.89 ## 約 -1dB
const MAX_GAIN := 30.0
const ONE_SIDED := 0.01 ## 左右の大きさがこれより違えば、片側だけのマイクとみなす（-40dB）
const SILENT_PEAK := 0.0005 ## これより小さければ何も録れていないとみなす
const STANDARD_RATES := [8000.0, 16000.0, 22050.0, 32000.0, 44100.0, 48000.0, 88200.0, 96000.0, 192000.0]

var frames := PackedVector2Array()
var peaks := PackedFloat32Array()
var recording := false
var lead := -1.0 ## 曲の頭にあたる、録音の先頭からの秒数。曲と合わせていなければ -1
var rate := 44100.0

var _engine := SfxEngineStream.new() # 最大値の計算用（GDScript で回すと遅い）
var _peak_done := 0
var _input_offset := -INF
var _song_offsets := PackedFloat64Array()
var _first_time := -1.0 # 最初に音が届いた時刻と、そのときのフレーム数（実際のレートを測る）
var _first_count := 0
var _last_time := 0.0


func begin(p_rate: float) -> void:
	frames = PackedVector2Array()
	peaks = PackedFloat32Array()
	rate = p_rate
	lead = -1.0
	recording = true
	_peak_done = 0
	_input_offset = -INF
	_song_offsets.clear()
	_first_time = -1.0


## 届いた音を足す。p_song_seconds は曲の頭から数えた、いま聞こえている位置（曲と合わせないときは NAN）
func push(p_frames: PackedVector2Array, p_now: float, p_song_seconds := NAN) -> void:
	if not recording:
		return
	if not p_frames.is_empty():
		frames.append_array(p_frames)
		if _first_time < 0.0:
			_first_time = p_now
			_first_count = frames.size()
		_last_time = p_now
		_input_offset = maxf(_input_offset, frames.size() / rate - p_now)
		while _peak_done + PEAK_BLOCK <= frames.size():
			peaks.append(_engine.peak(frames, _peak_done, _peak_done + PEAK_BLOCK))
			_peak_done += PEAK_BLOCK
	if not is_nan(p_song_seconds) and _song_offsets.size() < SYNC_SAMPLES:
		_song_offsets.append(p_song_seconds - p_now)


func finish() -> void:
	if not recording:
		return
	recording = false
	_center_one_sided()
	var actual := _actual_rate()
	if not is_equal_approx(actual, rate):
		_input_offset = frames.size() / actual - _last_time
		rate = actual
	if not _song_offsets.is_empty() and _input_offset > -INF:
		_song_offsets.sort()
		lead = maxf(0.0, _input_offset - _song_offsets[_song_offsets.size() / 2])


## 片側にしか音を入れてこないマイク（ノート PC の内蔵マイクなど）では、声が片耳からしか鳴らないので、両側に同じ音を入れる
func _center_one_sided() -> void:
	var top := Vector2.ZERO
	for f in frames:
		top = top.max(f.abs())
	if minf(top.x, top.y) > maxf(top.x, top.y) * ONE_SIDED:
		return
	var right := top.y > top.x
	for i in frames.size():
		var v := frames[i].y if right else frames[i].x
		frames[i] = Vector2(v, v)


func clear() -> void:
	recording = false
	frames = PackedVector2Array()
	peaks = PackedFloat32Array()
	lead = -1.0


func has_take() -> bool:
	return not recording and not frames.is_empty()


func seconds() -> float:
	return frames.size() / rate


func is_silent() -> bool:
	return _engine.peak(frames, 0, frames.size()) < SILENT_PEAK


## 届いた量から測った実際のレート。マイクとドライバの組み合わせによっては、申告と違う速さで届くことがある
## （そのまま保存すると高さと速さが変わってしまう）。はっきり違うときだけ、近い標準のレートに直す
func _actual_rate() -> float:
	var span := _last_time - _first_time
	if span < 3.0:
		return rate
	var measured := (frames.size() - _first_count) / span
	if absf(measured / rate - 1.0) < 0.05:
		return rate
	for r: float in STANDARD_RATES:
		if absf(measured / r - 1.0) < 0.03:
			return r
	return rate


## 使う範囲（秒）。前後の無音を除く。曲と合わせた録音では、始まりは曲の頭（p_offset_ms だけ後ろへずらす）
func use_range(p_offset_ms := 0.0) -> Vector2:
	var total := seconds()
	var r := _voice_range()
	if lead < 0.0:
		return r
	var start := clampf(lead + p_offset_ms * 0.001, 0.0, maxf(0.0, total - 0.01))
	return Vector2(start, r.y if r.y > start else total)


func _voice_range() -> Vector2:
	var total := seconds()
	var block := maxi(1, int(rate * 0.01))
	# 録音・停止ボタンを押すマウスの音が入りやすい、両端の 0.15 秒は見ない
	var from := int(rate * 0.15)
	var to := frames.size() - from
	if to - from < block * 10:
		return Vector2(0.0, total)
	var levels := PackedFloat32Array()
	for i in range(from, to - block + 1, block):
		levels.append(_engine.peak(frames, i, i + block))
	var sorted := levels.duplicate()
	sorted.sort()
	var top := sorted[sorted.size() - 1]
	if top < SILENT_PEAK:
		return Vector2(0.0, total)
	# 部屋のノイズ（静かなほうから 1 割のところ）の 3 倍か、いちばん大きい音の 3% を超えたら声とみなす
	var threshold := clampf(sorted[sorted.size() / 10] * 3.0, top * 0.03, top * 0.1)
	var first := 0
	while levels[first] < threshold:
		first += 1
	var last := levels.size() - 1
	while levels[last] < threshold:
		last -= 1
	var start := (from + first * block) / rate - 0.05
	var end := (from + (last + 1) * block) / rate + 0.2
	return Vector2(maxf(0.0, start), minf(total, end))


## WAV にする。p_normalize なら、使う範囲のいちばん大きい音が約 -1dB になるよう全体の音量をそろえる
func to_wav(p_normalize: bool, p_offset_ms := 0.0) -> PackedByteArray:
	var out := frames
	if p_normalize:
		var r := use_range(p_offset_ms)
		var top := _engine.peak(frames, int(r.x * rate), mini(frames.size(), int(r.y * rate)))
		if top >= SILENT_PEAK:
			var gain := minf(NORMALIZE_PEAK / top, MAX_GAIN)
			out = frames.duplicate()
			for i in out.size():
				out[i] *= gain
	return _engine.encode_wav16(out, roundi(rate))


## p_dir の中で、まだ使われていないファイル名（「録音 1.wav」「声.wav」「声 2.wav」…）
static func free_path(p_dir: String, p_name: String) -> String:
	var base := AudioExporter.safe_name(p_name, "録音")
	var path := p_dir.path_join(base + ".wav")
	var n := 2
	while FileAccess.file_exists(path):
		path = p_dir.path_join("%s %d.wav" % [base, n])
		n += 1
	return path
