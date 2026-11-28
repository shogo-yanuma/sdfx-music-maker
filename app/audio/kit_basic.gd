class_name KitBasic
extends RefCounted
## tools/gen_kit_basic.py で合成した検証用キットのサンプルID割り当て

const DIR := "res://samples/kit_basic/"
const SAMPLES := {
	# id: [ファイル名, 原音の鍵盤, one_shot]
	0: ["kick.wav", 60, true],
	1: ["snare.wav", 60, true],
	2: ["clap.wav", 60, true],
	3: ["hat_closed.wav", 60, true],
	4: ["hat_open.wav", 60, true],
	5: ["tom.wav", 60, true],
	6: ["rim.wav", 60, true],
	7: ["pluck_c4.wav", 60, false],
}


static func load_into(engine: SfxEngineStream) -> bool:
	var ok := true
	for id in SAMPLES:
		var e: Array = SAMPLES[id]
		ok = engine.load_sample(id, DIR + e[0], e[1], e[2]) and ok
	return ok
