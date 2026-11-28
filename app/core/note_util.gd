class_name NoteUtil
extends RefCounted
## 音名まわりの小物。MIDI 60 = C4（国際式）とする。

const NAMES := ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


static func key_name(p_key: int) -> String:
	return "%s%d" % [NAMES[posmod(p_key, 12)], floori(p_key / 12.0) - 1]


static func is_black(p_key: int) -> bool:
	return posmod(p_key, 12) in [1, 3, 6, 8, 10]
