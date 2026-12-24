class_name ChannelLoader
extends RefCounted
## チャンネルの音（シンセ・SFZ・GM 音源・サンプル・編集したサンプル）をエンジンに読み込む。再生（AudioEngine）と書き出し（SongRenderer）で共通。


## 変わったかどうかを比べるための値
static func signature(p_ch: ChannelData) -> Array:
	if p_ch.is_synth():
		return ["synth"]
	if p_ch.is_soundfont():
		return ["soundfont", p_ch.sample_path, p_ch.sf_bank, p_ch.sf_program]
	return [p_ch.sample_path, p_ch.root_key, p_ch.one_shot, p_ch.release, p_ch.edit_values()]


## 読み込めたら true（読めなければエンジンからも外す）
static func load(p_engine: SfxEngineStream, p_ch: ChannelData) -> bool:
	p_engine.set_arp(p_ch.id, p_ch.arp_options()) # 楽器を読み直しても残るので、先に入れてよい
	if p_ch.is_synth():
		p_engine.set_synth(p_ch.id, p_ch.synth)
		return true
	var ok := false
	if p_ch.sample_path.is_empty():
		ok = false
	elif p_ch.is_soundfont():
		ok = p_engine.load_soundfont(p_ch.id, SoundPacks.resolve(p_ch.sample_path), p_ch.sf_bank, p_ch.sf_program) > 0
	elif SfzInstrument.is_sfz(p_ch.sample_path):
		ok = SfzInstrument.load_into(p_engine, p_ch.id, p_ch.sample_path) > 0
	elif p_ch.has_edits():
		ok = p_engine.load_sample_edit(p_ch.id, SoundPacks.resolve(p_ch.sample_path), p_ch.edit_options())
	else:
		ok = p_engine.load_sample(p_ch.id, SoundPacks.resolve(p_ch.sample_path), p_ch.root_key, p_ch.one_shot, p_ch.release)
	if not ok:
		p_engine.unload_sample(p_ch.id)
	return ok
