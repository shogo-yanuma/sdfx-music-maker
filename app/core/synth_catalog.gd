class_name SynthCatalog
extends RefCounted
## シンセのパラメータ定義（正本は C++ の synth_params()）とプリセット。

const DEFAULT_PRESET := "Supersaw Lead"

## プリセットは既定値からの差分だけを書く
const PRESETS := {
	"初期化": {},
	"Supersaw Lead": {
		"osc1_wave": 0, "osc1_unison": 7, "osc1_detune": 0.45, "osc1_level": 0.8,
		"osc2_wave": 0, "osc2_octave": 1, "osc2_unison": 5, "osc2_detune": 0.3, "osc2_level": 0.35,
		"spread": 1.0, "cutoff": 9000.0, "resonance": 0.1,
		"amp_attack": 3.0, "amp_decay": 400.0, "amp_sustain": 0.85, "amp_release": 250.0, "volume": 0.5,
	},
	"Wobble Bass": {
		"osc1_wave": 0, "osc1_octave": -1, "osc1_level": 0.8,
		"osc2_wave": 1, "osc2_octave": -1, "osc2_semi": 0, "osc2_fine": 8.0, "osc2_level": 0.6,
		"sub_level": 0.6, "spread": 0.0, "mono": 1,
		"filter_mode": 3, "cutoff": 250.0, "resonance": 0.55,
		"lfo_wave": 0, "lfo_rate": 3, "lfo_cutoff": 4.0, "lfo_retrig": 0,
		"amp_attack": 1.0, "amp_sustain": 1.0, "amp_release": 80.0, "volume": 0.6,
	},
	"Reese Bass": {
		"osc1_wave": 0, "osc1_octave": -1, "osc1_unison": 2, "osc1_detune": 0.35,
		"osc2_wave": 0, "osc2_octave": -1, "osc2_fine": 14.0, "osc2_level": 0.7,
		"sub_level": 0.4, "spread": 0.5, "mono": 1,
		"filter_mode": 3, "cutoff": 900.0, "resonance": 0.2,
		"lfo_wave": 1, "lfo_rate": 0, "lfo_cutoff": 1.0,
		"amp_sustain": 1.0, "amp_release": 120.0, "volume": 0.55,
	},
	"Pluck": {
		"osc1_wave": 0, "osc1_unison": 3, "osc1_detune": 0.2,
		"osc2_wave": 1, "osc2_octave": 1, "osc2_level": 0.25,
		"cutoff": 350.0, "resonance": 0.25, "filter_env": 4.5, "fenv_decay": 180.0, "fenv_sustain": 0.0,
		"amp_attack": 0.5, "amp_decay": 350.0, "amp_sustain": 0.0, "amp_release": 200.0, "volume": 0.6,
	},
	"Pad": {
		"osc1_wave": 0, "osc1_unison": 5, "osc1_detune": 0.4,
		"osc2_wave": 2, "osc2_octave": 1, "osc2_level": 0.4,
		"spread": 1.0, "cutoff": 2500.0, "resonance": 0.15,
		"lfo_wave": 1, "lfo_rate": 0, "lfo_cutoff": 0.6, "lfo_retrig": 0,
		"amp_attack": 600.0, "amp_decay": 1200.0, "amp_sustain": 0.8, "amp_release": 1500.0, "volume": 0.45,
	},
	"Sub Bass": {
		"osc1_wave": 3, "osc1_octave": -1, "osc1_level": 1.0, "spread": 0.0, "mono": 1, "glide": 30.0,
		"cutoff": 20000.0, "amp_attack": 2.0, "amp_sustain": 1.0, "amp_release": 60.0, "volume": 0.8,
	},
	"Chip Square": {
		"osc1_wave": 1, "osc1_level": 0.8, "spread": 0.0, "cutoff": 20000.0,
		"amp_attack": 0.5, "amp_decay": 200.0, "amp_sustain": 0.7, "amp_release": 40.0, "volume": 0.4,
	},
	# フューチャーベースの和音（コンプのサイドチェインやトランスゲートと合わせると定番の「うねる和音」になる）
	"Future Bass Chord": {
		"osc1_wave": 0, "osc1_unison": 7, "osc1_detune": 0.5, "osc1_level": 0.75,
		"osc2_wave": 1, "osc2_unison": 3, "osc2_detune": 0.25, "osc2_level": 0.3,
		"spread": 1.0, "cutoff": 5000.0, "resonance": 0.1,
		"amp_attack": 5.0, "amp_decay": 600.0, "amp_sustain": 0.7, "amp_release": 400.0, "volume": 0.4,
	},
	# グロウル（唸るベース）: バンドパスを 16 分のノコギリ LFO で揺らす
	"Growl Bass": {
		"osc1_wave": 0, "osc1_octave": -1, "osc1_level": 0.8,
		"osc2_wave": 1, "osc2_octave": -1, "osc2_fine": 10.0, "osc2_level": 0.6,
		"sub_level": 0.5, "spread": 0.2, "mono": 1,
		"filter_mode": 2, "cutoff": 700.0, "resonance": 0.6,
		"lfo_wave": 2, "lfo_rate": 4, "lfo_cutoff": 2.5, "lfo_retrig": 0,
		"amp_attack": 1.0, "amp_sustain": 1.0, "amp_release": 60.0, "volume": 0.55,
	},
	# フーバー: 太いデチューンのノコギリをグライドさせる（レイブ・ハードコア系）
	"Hoover": {
		"osc1_wave": 0, "osc1_octave": -1, "osc1_unison": 7, "osc1_detune": 0.8, "osc1_level": 0.8,
		"osc2_wave": 0, "osc2_unison": 3, "osc2_detune": 0.5, "osc2_level": 0.5,
		"spread": 1.0, "mono": 1, "glide": 120.0, "cutoff": 4500.0, "resonance": 0.15,
		"lfo_wave": 0, "lfo_rate": 4, "lfo_pitch": 0.3, "lfo_retrig": 0,
		"amp_attack": 3.0, "amp_sustain": 1.0, "amp_release": 200.0, "volume": 0.45,
	},
	# ブラス系のスタブ（短く刻む和音）
	"Brass Stab": {
		"osc1_wave": 0, "osc1_unison": 3, "osc1_detune": 0.25, "osc1_level": 0.8,
		"osc2_wave": 0, "osc2_fine": 7.0, "osc2_level": 0.6,
		"cutoff": 600.0, "resonance": 0.15, "filter_env": 3.5, "fenv_attack": 15.0, "fenv_decay": 250.0, "fenv_sustain": 0.3,
		"amp_attack": 5.0, "amp_decay": 300.0, "amp_sustain": 0.7, "amp_release": 120.0, "volume": 0.5,
	},
	# アルペジオ向けの短いプラック
	"Arp Pluck": {
		"osc1_wave": 1, "osc1_level": 0.7, "osc2_wave": 0, "osc2_octave": 1, "osc2_level": 0.35,
		"spread": 0.4, "cutoff": 500.0, "resonance": 0.3, "filter_env": 5.0, "fenv_decay": 90.0, "fenv_sustain": 0.0,
		"amp_attack": 0.3, "amp_decay": 180.0, "amp_sustain": 0.0, "amp_release": 80.0, "volume": 0.55,
	},
	# 3 つのオシレーターを重ねた太いリード（3xOsc の定番の重ね方: 1 オクターブ下と 5 度上を左右に）
	"3 Osc Stack": {
		"osc1_wave": 0, "osc1_level": 0.6, "osc1_unison": 3, "osc1_detune": 0.25,
		"osc2_wave": 0, "osc2_octave": -1, "osc2_fine": -8.0, "osc2_level": 0.5, "osc2_pan": -0.6,
		"osc3_wave": 1, "osc3_semi": 7, "osc3_fine": 6.0, "osc3_level": 0.35, "osc3_pan": 0.6,
		"spread": 0.6, "cutoff": 6000.0, "resonance": 0.15,
		"amp_attack": 3.0, "amp_decay": 400.0, "amp_sustain": 0.8, "amp_release": 250.0, "volume": 0.45,
	},
	# AM のベル: オシレーター 3 で 1・2 の音量を速く揺らすと、金属的な倍音が出る
	"AM Bell": {
		"osc1_wave": 3, "osc1_level": 0.8, "osc2_wave": 2, "osc2_octave": 1, "osc2_level": 0.3,
		"osc3_wave": 3, "osc3_semi": 5, "osc3_octave": 1, "osc3_level": 0.8, "osc3_mode": 1,
		"phase_mode": 1, "spread": 0.3, "cutoff": 20000.0,
		"amp_attack": 1.0, "amp_decay": 900.0, "amp_sustain": 0.0, "amp_release": 900.0, "volume": 0.55,
	},
	# ボコーダーに通すシンセ: 低い所から高い所までまんべんなく鳴る、明るいノコギリ波
	"Vocoder Synth": {
		"osc1_wave": 0, "osc1_unison": 3, "osc1_detune": 0.2, "osc1_level": 0.8,
		"osc2_wave": 0, "osc2_octave": -1, "osc2_level": 0.5,
		"spread": 0.6, "cutoff": 20000.0, "resonance": 0.0,
		"amp_attack": 5.0, "amp_sustain": 1.0, "amp_release": 150.0, "volume": 0.5,
	},
	# ノイズのライザー: フィルターの周波数をオートメーションで上げていくとビルドアップの「シューッ」になる
	"Noise Riser": {
		"osc1_wave": 4, "osc1_level": 0.7, "spread": 1.0,
		"filter_mode": 1, "cutoff": 600.0, "resonance": 0.35,
		"amp_attack": 2000.0, "amp_sustain": 1.0, "amp_release": 800.0, "volume": 0.35,
	},
}

static var _params: Array = []
static var _by_name: Dictionary = {}


static func _ensure() -> void:
	if not _params.is_empty():
		return
	_params = SfxEngineStream.new().get_synth_catalog()
	for p in _params:
		_by_name[p.name] = p


## [{name, label, group, min, max, default, unit, steps, log, choices}]（エンジンの並び順）
static func params() -> Array:
	_ensure()
	return _params


static func param_info(p_name: String) -> Dictionary:
	_ensure()
	return _by_name.get(p_name, {})


## 見出しの並び（最初に出てきた順）
static func groups() -> PackedStringArray:
	var g := PackedStringArray()
	for p in params():
		if not g.has(p.group):
			g.append(p.group)
	return g


static func default_params() -> Dictionary:
	var d := {}
	for p in params():
		d[p.name] = float(p.default)
	return d


static func preset_names() -> PackedStringArray:
	return PackedStringArray(PRESETS.keys())


static func preset_params(p_name: String) -> Dictionary:
	var d := default_params()
	var over: Dictionary = PRESETS.get(p_name, {})
	for k in over:
		d[k] = float(over[k])
	return d


## 保存データを読み込むとき用。既定値に重ね、知らない名前は捨てる
static func sanitize(p_params: Dictionary) -> Dictionary:
	var d := default_params()
	for k in p_params:
		if d.has(str(k)):
			d[str(k)] = float(p_params[k])
	return d
