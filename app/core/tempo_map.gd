class_name TempoMap
extends RefCounted
## tick と秒の行き来（曲の途中のテンポの切り替えを反映）。計算はエンジンと同じ:
## 最初の切り替えより前（負の位置 = カウントインを含む）は base_bpm、切り替えの tick ちょうどから新しいテンポ。
##
##   var m := project.tempo_map()
##   m.seconds_at(tick)      # tick 0 からの秒（負の tick は負の秒）
##   m.tick_at_seconds(sec)  # その逆
##   m.bpm_at(tick)

var base_bpm := 120.0
var ppq := 96
var _ticks: PackedInt64Array = [] # 切り替えの tick（昇順・> 0）
var _bpms: PackedFloat64Array = []
var _secs: PackedFloat64Array = [] # 各切り替えの位置の秒（tick 0 から）


## p_changes は [{tick, bpm}]（SongProject.tempo_changes の形）
func _init(p_bpm := 120.0, p_ppq := 96, p_changes: Array = []) -> void:
	base_bpm = maxf(1.0, p_bpm)
	ppq = maxi(1, p_ppq)
	var sorted := p_changes.filter(func(c: Dictionary) -> bool: return int(c.tick) > 0 and float(c.bpm) > 1.0)
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.tick) < int(b.tick))
	var sec := 0.0
	var prev_tick := 0
	var prev_bpm := base_bpm
	for c in sorted:
		sec += (int(c.tick) - prev_tick) * 60.0 / (prev_bpm * ppq)
		_ticks.append(int(c.tick))
		_bpms.append(float(c.bpm))
		_secs.append(sec)
		prev_tick = int(c.tick)
		prev_bpm = float(c.bpm)


func has_changes() -> bool:
	return not _ticks.is_empty()


## p_tick の時点のテンポ（その tick ちょうどの切り替えを含む）
func bpm_at(p_tick: float) -> float:
	var i := _index_at_tick(p_tick)
	return base_bpm if i < 0 else _bpms[i]


func seconds_at(p_tick: float) -> float:
	var i := _index_at_tick(p_tick)
	if i < 0:
		return p_tick * 60.0 / (base_bpm * ppq)
	return _secs[i] + (p_tick - _ticks[i]) * 60.0 / (_bpms[i] * ppq)


func tick_at_seconds(p_sec: float) -> float:
	var i := -1
	for k in _secs.size():
		if _secs[k] > p_sec:
			break
		i = k
	if i < 0:
		return p_sec * base_bpm * ppq / 60.0
	return _ticks[i] + (p_sec - _secs[i]) * _bpms[i] * ppq / 60.0


## [p_from, p_to] の長さ（秒）
func seconds_between(p_from: float, p_to: float) -> float:
	return seconds_at(p_to) - seconds_at(p_from)


## p_tick から p_sec 秒後の位置（tick）
func tick_after(p_tick: float, p_sec: float) -> float:
	return tick_at_seconds(seconds_at(p_tick) + p_sec)


## エンジンの set_tempo_map に渡す形（[tick, bpm, tick, bpm, ...]）
func to_engine() -> PackedFloat64Array:
	var r := PackedFloat64Array()
	for k in _ticks.size():
		r.append(_ticks[k])
		r.append(_bpms[k])
	return r


func _index_at_tick(p_tick: float) -> int:
	var i := -1
	for k in _ticks.size():
		if _ticks[k] > p_tick:
			break
		i = k
	return i
