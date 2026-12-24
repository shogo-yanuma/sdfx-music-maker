extends RefCounted
## テスト用の小さな SoundFont（SF2 / SF3）を作る。SF3 の録音はエンジンの encode_ogg で Ogg Vorbis にする。
##   samples: [{name, data: PackedFloat32Array（モノラル）, rate, root, loop_start, loop_end}]
##   presets: [{name, bank, program, gens: {oper: amount}（プリセットの全体）, zones: [{sample: 番号, lokey, hikey, gens: {oper: amount}}]}]
## プリセット 1 つに楽器 1 つ。区画の gens は SF2 の generator の番号と値（keyRange・sampleID は自動で入れる）。

const G_PAN := 17
const G_ATTACK := 34
const G_HOLD := 35
const G_DECAY := 36
const G_SUSTAIN := 37
const G_RELEASE := 38
const G_ATTENUATION := 48
const G_COARSE := 51
const G_MODES := 54
const G_SCALE := 56
const G_EXCLUSIVE := 57
const G_ROOT := 58


## 秒 → timecents
static func tc(p_sec: float) -> int:
	return roundi(1200.0 * log(p_sec) / log(2.0))


static func sine(p_freq: float, p_sec: float, p_rate := 44100, p_amp := 0.5) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(int(p_sec * p_rate))
	for i in a.size():
		a[i] = sin(TAU * p_freq * i / p_rate) * p_amp
	return a


static func build(p_samples: Array, p_presets: Array, p_sf3 := false) -> PackedByteArray:
	var smpl := PackedByteArray()
	var shdr := PackedByteArray()
	var eng = ClassDB.instantiate("SfxEngineStream") if p_sf3 else null
	for s in p_samples:
		var data: PackedFloat32Array = s.data
		var rate := int(s.get("rate", 44100))
		var start := 0
		var end := 0
		if p_sf3:
			var frames := PackedVector2Array()
			frames.resize(data.size())
			for i in data.size():
				frames[i] = Vector2(data[i], data[i])
			var ogg: PackedByteArray = eng.encode_ogg(frames, rate, 0.8)
			start = smpl.size()
			smpl.append_array(ogg)
			end = smpl.size()
		else:
			start = smpl.size() / 2
			for v in data:
				smpl.append_array(_u16(clampi(roundi(v * 32767.0), -32768, 32767) & 0xffff))
			end = smpl.size() / 2
			for i in 46: # SF2 は録音のあとに 46 個の 0 を置く
				smpl.append_array(_u16(0))
		var ls := int(s.get("loop_start", 0))
		var le := int(s.get("loop_end", 0))
		if not p_sf3:
			ls += start
			le += start
		shdr.append_array(_name(s.name))
		for v in [start, end, ls, le, rate]:
			shdr.append_array(_u32(v))
		shdr.append(int(s.get("root", 60)))
		shdr.append(0) # pitch correction
		shdr.append_array(_u16(0))
		shdr.append_array(_u16(0x11 if p_sf3 else 1))
	shdr.append_array(_name("EOS"))
	shdr.resize(shdr.size() + 26)

	var phdr := PackedByteArray()
	var pbag := PackedByteArray()
	var pgen := PackedByteArray()
	var inst := PackedByteArray()
	var ibag := PackedByteArray()
	var igen := PackedByteArray()
	var pbag_n := 0
	var pgen_n := 0
	var ibag_n := 0
	var igen_n := 0
	for pi in p_presets.size():
		var p: Dictionary = p_presets[pi]
		phdr.append_array(_name(p.name))
		phdr.append_array(_u16(int(p.program)))
		phdr.append_array(_u16(int(p.bank)))
		phdr.append_array(_u16(pbag_n))
		phdr.append_array(_u32(0) + _u32(0) + _u32(0))
		var pg: Dictionary = p.get("gens", {})
		if not pg.is_empty(): # プリセットの全体の区画
			pbag.append_array(_u16(pgen_n) + _u16(0))
			pbag_n += 1
			for o in pg:
				pgen.append_array(_u16(o) + _u16(int(pg[o]) & 0xffff))
				pgen_n += 1
		pbag.append_array(_u16(pgen_n) + _u16(0))
		pbag_n += 1
		pgen.append_array(_u16(41) + _u16(pi))
		pgen_n += 1
		inst.append_array(_name(p.name))
		inst.append_array(_u16(ibag_n))
		for z in p.zones:
			ibag.append_array(_u16(igen_n) + _u16(0))
			ibag_n += 1
			igen.append_array(_u16(43) + _u16(int(z.get("lokey", 0)) | (int(z.get("hikey", 127)) << 8)))
			igen_n += 1
			var g: Dictionary = z.get("gens", {})
			for o in g:
				igen.append_array(_u16(o) + _u16(int(g[o]) & 0xffff))
				igen_n += 1
			igen.append_array(_u16(53) + _u16(int(z.sample)))
			igen_n += 1
	phdr.append_array(_name("EOP"))
	phdr.append_array(_u16(0) + _u16(0) + _u16(pbag_n) + _u32(0) + _u32(0) + _u32(0))
	pbag.append_array(_u16(pgen_n) + _u16(0))
	pgen.append_array(_u16(0) + _u16(0))
	inst.append_array(_name("EOI"))
	inst.append_array(_u16(ibag_n))
	ibag.append_array(_u16(igen_n) + _u16(0))
	igen.append_array(_u16(0) + _u16(0))
	var empty_mod := PackedByteArray()
	empty_mod.resize(10)

	var info := _list("INFO", _chunk("ifil", _u16(3 if p_sf3 else 2) + _u16(1)) + _chunk("INAM", "Test".to_ascii_buffer() + PackedByteArray([0, 0])))
	var sdta := _list("sdta", _chunk("smpl", smpl))
	var pdta := _list("pdta", _chunk("phdr", phdr) + _chunk("pbag", pbag) + _chunk("pmod", empty_mod) + _chunk("pgen", pgen)
		+ _chunk("inst", inst) + _chunk("ibag", ibag) + _chunk("imod", empty_mod) + _chunk("igen", igen) + _chunk("shdr", shdr))
	var body := "sfbk".to_ascii_buffer() + info + sdta + pdta
	return "RIFF".to_ascii_buffer() + _u32(body.size()) + body


static func save(p_path: String, p_bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(p_path.get_base_dir())
	var f := FileAccess.open(p_path, FileAccess.WRITE)
	f.store_buffer(p_bytes)
	f.close()


static func _chunk(p_id: String, p_data: PackedByteArray) -> PackedByteArray:
	var out := p_id.to_ascii_buffer() + _u32(p_data.size()) + p_data
	if p_data.size() % 2 == 1:
		out.append(0)
	return out


static func _list(p_id: String, p_data: PackedByteArray) -> PackedByteArray:
	return _chunk("LIST", p_id.to_ascii_buffer() + p_data)


static func _name(p_s: String) -> PackedByteArray:
	var b := p_s.to_ascii_buffer()
	b.resize(20)
	return b


static func _u16(p_v: int) -> PackedByteArray:
	return PackedByteArray([p_v & 0xff, (p_v >> 8) & 0xff])


static func _u32(p_v: int) -> PackedByteArray:
	return PackedByteArray([p_v & 0xff, (p_v >> 8) & 0xff, (p_v >> 16) & 0xff, (p_v >> 24) & 0xff])
