class_name VocoderSetup
extends RefCounted
## 声のチャンネルから、ボコーダー（シンセに歌わせる）一式を作る。作った後はふつうのチャンネルとエフェクトなので、自由に変えられる。

const PRESET := "Vocoder Synth"


## 作れたらシンセのチャンネルを返す（1 回の Undo）。ミキサーの空きトラックが足りなければ null
static func build(p_voice: ChannelData) -> ChannelData:
	var pat := pattern_for(p_voice)
	var r := _voice_range(p_voice, pat)
	return ProjectMgr.add_vocoder(p_voice, pat, r.x, r.y - r.x, chord_for(p_voice), PRESET)


## 声が置いてあるパターン。今のパターンに無ければ、ほかから探す（どこにも無ければ今のパターン）
static func pattern_for(p_voice: ChannelData) -> PatternData:
	var now := ProjectMgr.current_pattern()
	if now.notes_for_channel(p_voice.id).is_empty():
		for pat in ProjectMgr.project.patterns:
			if not pat.notes_for_channel(p_voice.id).is_empty():
				return pat
	return now


## 声が鳴っている範囲（tick）。置いていなければパターン全体
static func _voice_range(p_voice: ChannelData, p_pattern: PatternData) -> Vector2i:
	var p := ProjectMgr.project
	var whole := p_pattern.length_ticks(p)
	var notes := p_pattern.notes_for_channel(p_voice.id)
	if notes.is_empty():
		return Vector2i(0, whole)
	var from := whole
	var to := 0
	var secs := float(AudioEngine.stream.get_sample_info(SoundPacks.resolve(p_voice.sample_path)).get("seconds", 0.0))
	var full := ceili(secs * (p_voice.sample_end - p_voice.sample_start) * p_voice.length_factor() * p.bpm / 60.0 * p.ppq)
	for n in notes:
		from = mini(from, n.tick)
		to = maxi(to, n.tick + (maxi(n.length, full) if p_voice.one_shot and not p_voice.is_chopped() else n.length))
	return Vector2i(from, maxi(from + 1, mini(to, whole)))


## 仮の和音: ケロケロのキーが決めてあればそのキー、なければ声から推定したキーの主和音
static func chord_for(p_voice: ChannelData) -> PackedInt32Array:
	var key := p_voice.tune_key
	var minor := p_voice.tune_scale.begins_with("minor")
	if not p_voice.tune_on or p_voice.tune_scale == "chromatic":
		key = maxi(0, AudioEngine.stream.guess_major_key(SoundPacks.resolve(p_voice.sample_path)))
		minor = false
	var root := 48 + key if key < 8 else 36 + key # G#2〜G3
	return PackedInt32Array([root, root + 7, root + 12, root + (15 if minor else 16)])
