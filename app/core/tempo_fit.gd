class_name TempoFit
extends RefCounted
## テンポの決まった素材（ループなど）を、曲のテンポに合わせるための計算。

const MIN_BPM := 30.0
const MAX_BPM := 300.0


## ファイル名に書いてある BPM（"loop_140bpm.wav"、"BPM 128 bass.wav"）。無ければ 0。
## 数字だけ（"loop_140_Am.wav"）のときは、そのテンポで長さがちょうど拍の数になる場合だけ信じる
static func bpm_from_name(p_path: String, p_secs := 0.0) -> float:
	var name := p_path.get_file().get_basename()
	for pattern in ["(?i)(\\d{2,3}(?:\\.\\d+)?)[\\s_-]*bpm", "(?i)bpm[\\s_-]*(\\d{2,3}(?:\\.\\d+)?)"]:
		var m := RegEx.create_from_string(pattern).search(name)
		if m and _valid(m.get_string(1).to_float()):
			return m.get_string(1).to_float()
	if p_secs > 0.0:
		for m in RegEx.create_from_string("(?<![\\d.])\\d{2,3}(?![\\d.])").search_all(name):
			var bpm := m.get_string().to_float()
			var beats := p_secs * bpm / 60.0
			if bpm >= 60.0 and bpm <= 200.0 and beats > 3.5 and absf(beats - roundf(beats)) < 0.02:
				return bpm
	return 0.0


## 長さがちょうど p_bars 小節だとしたときの BPM
static func bpm_from_bars(p_secs: float, p_bars: float, p_beats_per_bar: int) -> float:
	return p_bars * p_beats_per_bar * 60.0 / p_secs if p_secs > 0.0 else 0.0


## 長さからの見当: 1・2・4・8・16 小節のうち、よくあるテンポ（85〜170）になるもの。{bpm, bars}。無ければ空
static func guess_from_length(p_secs: float, p_beats_per_bar: int) -> Dictionary:
	for bars in [1, 2, 4, 8, 16]:
		var bpm := bpm_from_bars(p_secs, bars, p_beats_per_bar)
		if bpm >= 85.0 and bpm < 170.0:
			return {"bpm": bpm, "bars": bars}
	return {}


static func _valid(p_bpm: float) -> bool:
	return p_bpm >= MIN_BPM and p_bpm <= MAX_BPM


## 曲のテンポに合う「長さ」（ChannelData.stretch）。
## 伸び縮みの限度（50〜200%）を超えるときは、倍・半分のテンポとみなす（拍の位置はそれでも合う）
static func stretch_for(p_ch: ChannelData, p_source_bpm: float, p_song_bpm: float) -> float:
	if p_source_bpm <= 0.0 or p_song_bpm <= 0.0:
		return p_ch.stretch
	# 早回しのピッチで変わる分は、打ち消しておく
	var s := p_source_bpm / p_song_bpm * p_ch.stretch / p_ch.length_factor()
	while s > ChannelData.MAX_STRETCH + 0.0001:
		s *= 0.5
	while s < ChannelData.MIN_STRETCH - 0.0001:
		s *= 2.0
	return clampf(s, ChannelData.MIN_STRETCH, ChannelData.MAX_STRETCH)


## 前に合わせた後で、曲のテンポやピッチが変わってずれているか
static func is_off(p_ch: ChannelData, p_song_bpm: float) -> bool:
	return p_ch.source_bpm > 0.0 and absf(stretch_for(p_ch, p_ch.source_bpm, p_song_bpm) / p_ch.stretch - 1.0) > 0.0005
