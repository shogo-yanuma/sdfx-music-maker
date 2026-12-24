class_name SongProject
extends RefCounted
## 1 曲分のデータ。`.sfxproj`（JSON）に保存する。
## このクラスと配下のモデルは「データの入れ物」に徹し、変更通知や Undo は ProjectMgr 側で扱う。

const FILE_FORMAT := "sfxproj"
const FORMAT_VERSION := 1
const MIXER_TRACKS := 33 ## 0 = マスター、1..32 = インサート（エンジンの MAX_TRACKS と同じ）

var title := "Untitled"
var bpm := 120.0 ## 曲の最初のテンポ（tempo_changes の最初の切り替えまで）
## 曲の途中のテンポの切り替え: [{tick: int, bpm: float}]（tick 昇順・tick > 0。同じ tick は 1 つだけ）。SONG で再生・書き出すときだけ効く
var tempo_changes: Array = []
var beats_per_bar := 4
var beat_unit := 4
var ppq := 96
var next_id := 1
var channels: Array[ChannelData] = []
var patterns: Array[PatternData] = []
var clips: Array[ClipData] = []
var automations: Array[AutomationData] = []
var track_count := 16 ## プレイリストのトラック数
var muted_tracks: Array[int] = []
var track_names := {} ## プレイリストのトラック名（トラック番号 → 名前。付けていないトラックは "Track n"）
var loop_start := 0 ## ソングのループ範囲（tick）。loop_end <= loop_start ならループ範囲なし（曲全体）
var loop_end := 0
var mixer_tracks: Array[MixerTrackData] = [] ## 常に MIXER_TRACKS 本


func _init() -> void:
	for i in MIXER_TRACKS:
		mixer_tracks.append(MixerTrackData.new())


func new_id() -> int:
	next_id += 1
	return next_id - 1


# ---- 時間 ----

func ticks_per_beat() -> int:
	return ppq * 4 / beat_unit


func ticks_per_bar() -> int:
	return ticks_per_beat() * beats_per_bar


func ticks_per_step() -> int:
	return ppq / 4 # 16 分音符


## SONG の tick と秒の行き来（テンポの切り替えを反映）
func tempo_map() -> TempoMap:
	return TempoMap.new(bpm, ppq, tempo_changes)


## "小節:拍:tick"（1 始まり）。FL Studio の表示に合わせる
func format_position(p_tick: float) -> String:
	var t := maxi(0, int(p_tick))
	var bar := t / ticks_per_bar()
	var beat := (t % ticks_per_bar()) / ticks_per_beat()
	var sub := t % ticks_per_beat()
	return "%d:%d:%02d" % [bar + 1, beat + 1, sub]


# ---- 検索 ----

func find_channel(p_id: int) -> ChannelData:
	for c in channels:
		if c.id == p_id:
			return c
	return null


## p_channel のノート（鍵盤の演奏・試聴）で鳴らすチャンネル: 先頭が自分、続けて重ねたチャンネル。
## 自分のミュート・ソロは見ない（呼ぶ側で決める）
func sounding_channels(p_channel: ChannelData) -> Array[ChannelData]:
	var r: Array[ChannelData] = [p_channel]
	r.append_array(layer_channels(p_channel))
	return r


## p_channel に重ねて鳴らすチャンネル（今あるもの・自分以外・ミュートしていないもの。1 段だけで、重ねた先の重ねは見ない）
func layer_channels(p_channel: ChannelData) -> Array[ChannelData]:
	var r: Array[ChannelData] = []
	for id in p_channel.layers:
		var c := find_channel(int(id))
		if c and c != p_channel and not c.muted and not r.has(c):
			r.append(c)
	return r


func find_automation(p_id: int) -> AutomationData:
	for a in automations:
		if a.id == p_id:
			return a
	return null


func find_pattern(p_id: int) -> PatternData:
	for p in patterns:
		if p.id == p_id:
			return p
	return null


func mixer_track(p_index: int) -> MixerTrackData:
	return mixer_tracks[clampi(p_index, 0, MIXER_TRACKS - 1)]


## エフェクトを id で探す。見つかれば [トラック番号, EffectData]、無ければ []
func find_effect(p_id: int) -> Array:
	for i in MIXER_TRACKS:
		var e := mixer_tracks[i].find_effect(p_id)
		if e:
			return [i, e]
	return []


## そのミキサートラックへ送っているチャンネル
func channels_on_track(p_index: int) -> Array[ChannelData]:
	var r: Array[ChannelData] = []
	for c in channels:
		if c.mixer_track == p_index:
			r.append(c)
	return r


func has_song_loop() -> bool:
	return loop_end > loop_start


func is_track_muted(p_track: int) -> bool:
	return muted_tracks.has(p_track)


func track_name(p_track: int) -> String:
	var n: String = track_names.get(p_track, "")
	return n if n != "" else "Track %d" % (p_track + 1)


## プレイリストの最後のクリップの終わり（小節単位に切り上げ）
func song_length_ticks() -> int:
	var end := 0
	for c in clips:
		end = maxi(end, c.start_tick + c.effective_length(self))
	var bar := ticks_per_bar()
	return maxi(bar, ceili(float(end) / bar) * bar)


# ---- 保存形式 ----

func to_dict(p_project_dir := "") -> Dictionary:
	var ch := []
	for c in channels:
		ch.append(c.to_dict(p_project_dir))
	var pa := []
	for p in patterns:
		pa.append(p.to_dict())
	var cl := []
	for c in clips:
		cl.append(c.to_dict())
	var au := []
	for a in automations:
		au.append(a.to_dict())
	var mx := []
	for i in MIXER_TRACKS:
		if not mixer_tracks[i].is_default(i):
			var md := mixer_tracks[i].to_dict()
			md["index"] = i
			mx.append(md)
	return {
		"format": FILE_FORMAT,
		"version": FORMAT_VERSION,
		"title": title,
		"bpm": bpm,
		"tempo_changes": tempo_changes.map(func(c: Dictionary) -> Array: return [int(c.tick), float(c.bpm)]),
		"time_signature": [beats_per_bar, beat_unit],
		"ppq": ppq,
		"next_id": next_id,
		"channels": ch,
		"patterns": pa,
		"clips": cl,
		"automations": au,
		"tracks": track_count,
		"muted_tracks": muted_tracks,
		"track_names": _track_names_dict(),
		"song_loop": [loop_start, loop_end],
		"mixer": mx,
	}


## JSON のキーは文字列になるので、保存用に文字列キーへ
func _track_names_dict() -> Dictionary:
	var d := {}
	for k in track_names:
		d[str(k)] = track_names[k]
	return d


static func from_dict(d: Dictionary, p_project_dir := "") -> SongProject:
	var p := SongProject.new()
	p.title = str(d.get("title", "Untitled"))
	p.bpm = float(d.get("bpm", 120.0))
	p.tempo_changes = normalize_tempo_changes(d.get("tempo_changes", []))
	var ts: Array = d.get("time_signature", [4, 4])
	p.beats_per_bar = int(ts[0]) if ts.size() > 0 else 4
	p.beat_unit = int(ts[1]) if ts.size() > 1 else 4
	p.ppq = int(d.get("ppq", 96))
	p.next_id = int(d.get("next_id", 1))
	for cd in d.get("channels", []):
		p.channels.append(ChannelData.from_dict(cd, p_project_dir))
	for pd in d.get("patterns", []):
		p.patterns.append(PatternData.from_dict(pd))
	for cd in d.get("clips", []):
		p.clips.append(ClipData.from_dict(cd))
	for ad in d.get("automations", []):
		p.automations.append(AutomationData.from_dict(ad))
	p.track_count = maxi(1, int(d.get("tracks", 16)))
	for t in d.get("muted_tracks", []):
		p.muted_tracks.append(int(t))
	var tn = d.get("track_names", {})
	if typeof(tn) == TYPE_DICTIONARY:
		for k in tn:
			if str(tn[k]) != "":
				p.track_names[int(k)] = str(tn[k])
	var sl: Array = d.get("song_loop", [0, 0])
	if sl.size() == 2:
		p.loop_start = int(sl[0])
		p.loop_end = int(sl[1])
	if d.has("mixer"):
		for md in d.mixer:
			var i := int(md.get("index", -1))
			if i >= 0 and i < MIXER_TRACKS:
				p.mixer_tracks[i] = MixerTrackData.from_dict(md)
	else:
		# ミキサーより前に保存したファイル。新規作成と同じく、マスターにリミッターを入れる
		p.add_master_limiter()
	for c in p.channels:
		c.mixer_track = clampi(c.mixer_track, 0, MIXER_TRACKS - 1)
	return p


## 保存形式（[[tick, bpm], ...]）や辞書の配列を、tick 昇順・tick > 0・同じ tick は後のものだけの [{tick, bpm}] にする
static func normalize_tempo_changes(p_list: Variant) -> Array:
	var by_tick := {}
	if typeof(p_list) == TYPE_ARRAY:
		for c in p_list:
			var t := -1
			var b := 0.0
			if typeof(c) == TYPE_ARRAY and c.size() >= 2:
				t = int(c[0])
				b = float(c[1])
			elif typeof(c) == TYPE_DICTIONARY:
				t = int(c.get("tick", -1))
				b = float(c.get("bpm", 0.0))
			if t > 0 and b >= 1.0:
				by_tick[t] = b
	var ticks := by_tick.keys()
	ticks.sort()
	return ticks.map(func(t: int) -> Dictionary: return {"tick": t, "bpm": by_tick[t]})


## 音割れ防止のリミッター（新規プロジェクトのマスターに最初から入れておく。FL Studio と同じ）
func add_master_limiter() -> void:
	mixer_tracks[0].effects.append(EffectData.create(new_id(), "limiter"))


func save_to_file(p_path: String) -> Error:
	var f := FileAccess.open(p_path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(to_dict(p_path.get_base_dir()), "\t", false))
	f.close()
	return OK


## 読めなかったときは null を返し、理由を r_error[0] に入れる
static func load_from_file(p_path: String, r_error: Array = []) -> SongProject:
	var text := FileAccess.get_file_as_string(p_path)
	if text.is_empty():
		r_error.append("ファイルを読めませんでした: %s" % error_string(FileAccess.get_open_error()))
		return null
	var json := JSON.new()
	if json.parse(text) != OK:
		r_error.append("JSON の解析に失敗しました（%d 行目）: %s" % [json.get_error_line() + 1, json.get_error_message()])
		return null
	var d = json.data
	if typeof(d) != TYPE_DICTIONARY or d.get("format") != FILE_FORMAT:
		r_error.append("SDFX Music Maker のプロジェクトファイルではありません")
		return null
	if int(d.get("version", 0)) > FORMAT_VERSION:
		r_error.append("新しいバージョンで保存されたファイルです（version %d）" % int(d.get("version")))
		return null
	return from_dict(d, p_path.get_base_dir())


# ---- 新規作成 ----

## 新規プロジェクト。同梱キットのチャンネルと、簡単なビートの入ったパターン 1 を用意する
static func create_default() -> SongProject:
	var p := SongProject.new()
	# キックは VCSL に打ち込み向けのものが無いので、合成キットのものを使う
	var kit := [
		# [名前, サンプル, 色, 音量]
		["Kick", "res://samples/kit_basic/kick.wav", Color(0.9, 0.45, 0.35), 0.9],
		["Snare", "res://samples/vcsl/drums/snare.wav", Color(0.9, 0.7, 0.35), 0.8],
		["Clap", "res://samples/vcsl/drums/clap.wav", Color(0.85, 0.8, 0.45), 0.6],
		["Hat", "res://samples/vcsl/drums/hat_closed.wav", Color(0.5, 0.8, 0.55), 0.5],
		["Open Hat", "res://samples/vcsl/drums/hat_open.wav", Color(0.45, 0.75, 0.75), 0.4],
		["Piano", "res://samples/vcsl/instruments/piano.wav", Color(0.6, 0.6, 0.95), 0.7],
	]
	for k in kit:
		var c := ChannelData.new()
		c.id = p.new_id()
		c.name = k[0]
		c.sample_path = k[1]
		c.color = k[2]
		c.volume = k[3]
		var info := SampleInfo.lookup(c.sample_path)
		c.root_key = info.root_key
		c.one_shot = info.one_shot
		c.release = info.release
		# 楽器ごとにミキサーのインサートへ送っておく（エフェクトを挿しやすいように）
		c.mixer_track = p.channels.size() + 1
		p.mixer_track(c.mixer_track).name = c.name
		p.mixer_track(c.mixer_track).color = c.color
		p.channels.append(c)
	p.add_master_limiter()

	var pat := PatternData.new()
	pat.id = p.new_id()
	pat.name = "Pattern 1"
	var step := p.ticks_per_step()
	var beat := {0: [0, 4, 8, 12], 1: [4, 12], 3: [0, 2, 4, 6, 8, 10, 12, 14]}
	for ch_index in beat:
		for s in beat[ch_index]:
			pat.notes.append(NoteData.create(p.channels[ch_index].id, s * step, step))
	p.patterns.append(pat)
	p.clips.append(ClipData.create(0, 0, pat.id))
	return p
