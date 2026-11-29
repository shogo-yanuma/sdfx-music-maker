class_name SongRenderer
extends RefCounted
## プロジェクトの曲全体をオフラインで描画する（書き出し用）。再生中のエンジンとは別のエンジンを作るので、
## 再生や編集の邪魔をしない。画面が固まらないよう、step() を何回かに分けて呼ぶ。
##
##   var r := SongRenderer.new(project)
##   while not r.step():   # 1 回で約 1 秒分
##       await get_tree().process_frame
##   var frames := r.frames

const RATE := 44100
const STEP_FRAMES := RATE ## step() 1 回で描く量
const TAIL_MAX_SEC := 10.0 ## 曲の終わりから残響を待つ最大の長さ
const TAIL_SILENCE_SEC := 0.5 ## この長さ無音が続いたら終わり
const SILENCE := 0.0001 ## -80dB

var engine: SfxEngineStream
var frames := PackedVector2Array()
var song_frames := 0 ## 曲の本体（最後のクリップの終わりまで）のフレーム数
var _rendered := 0
var _silent_run := 0
var _done := false


func _init(p_project: SongProject, p_end_tick := -1) -> void:
	engine = create_engine(p_project)
	var end_tick := p_end_tick if p_end_tick > 0 else p_project.song_length_ticks()
	song_frames = ceili(end_tick * 60.0 / (p_project.bpm * p_project.ppq) * RATE)
	engine.transport_seek(0)
	engine.transport_play()


## 1 区切り分描く。終わったら true
func step() -> bool:
	if _done:
		return true
	var n := STEP_FRAMES
	var tail_limit := song_frames + int(TAIL_MAX_SEC * RATE)
	if _rendered < song_frames:
		n = mini(n, song_frames - _rendered)
	var block := engine.render_offline(n, RATE)
	frames.append_array(block)
	_rendered += n
	if _rendered >= song_frames:
		# 曲の後ろは、残響が消えるまで（無音が TAIL_SILENCE_SEC 続くまで）描く
		var start := maxi(0, _rendered - n)
		var from := maxi(start, song_frames)
		var win := 1024
		var i := from
		while i < _rendered:
			var to := mini(i + win, _rendered)
			if engine.peak(frames, i, to) < SILENCE:
				_silent_run += to - i
			else:
				_silent_run = 0
			i = to
		if _silent_run >= int(TAIL_SILENCE_SEC * RATE) or _rendered >= tail_limit:
			# 無音の部分は少し残して切る
			var keep := mini(frames.size(), _rendered - _silent_run + int(0.2 * RATE))
			frames.resize(maxi(keep, song_frames))
			_done = true
	return _done


## 0..1（残響の待ち時間は含めない目安）
func progress() -> float:
	return clampf(float(_rendered) / maxf(1.0, song_frames), 0.0, 1.0)


## プロジェクトの楽器・ミキサー・ソング全体のシーケンスを読み込んだエンジンを作る
static func create_engine(p_project: SongProject) -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_ppq(p_project.ppq)
	e.set_tempo(p_project.bpm)
	for ch in p_project.channels:
		if ch.is_synth():
			e.set_synth(ch.id, ch.synth)
		elif SfzInstrument.is_sfz(ch.sample_path):
			SfzInstrument.load_into(e, ch.id, ch.sample_path)
		elif not ch.sample_path.is_empty():
			e.load_sample(ch.id, ch.sample_path, ch.root_key, ch.one_shot, ch.release)
	for i in SongProject.MIXER_TRACKS:
		var t := p_project.mixer_tracks[i]
		e.set_track_params(i, t.volume, t.pan, mixer_track_muted(p_project, i))
		var arr := []
		for fx in t.effects:
			arr.append(fx.to_engine())
		e.set_track_effects(i, arr)
	e.set_sequence(SequenceCompiler.compile_song(p_project))
	e.set_automation(SequenceCompiler.compile_automation(p_project))
	e.set_loop(0, 0, false)
	return e


## ミュート、またはほかのインサートがソロのときに黙らせるか（マスターは常に鳴らす）
static func mixer_track_muted(p_project: SongProject, p_index: int) -> bool:
	var t := p_project.mixer_tracks[p_index]
	if t.muted:
		return true
	if p_index == 0:
		return false
	for i in range(1, SongProject.MIXER_TRACKS):
		if p_project.mixer_tracks[i].solo:
			return not t.solo
	return false
