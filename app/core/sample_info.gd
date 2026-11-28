class_name SampleInfo
extends RefCounted
## サンプルに付随する設定（原音の鍵盤・ワンショット・リリース）を、同じフォルダの samples.cfg から読む。
##
##   [piano.wav]
##   root_key=72
##   one_shot=false
##   release=0.4
##
## 書かれていないサンプルはドラム向けの既定値（C4・ワンショット）になる。

const FILE_NAME := "samples.cfg"

static var _cache := {} # dir -> ConfigFile


## ChannelData にそのまま渡せる Dictionary を返す
static func lookup(p_path: String) -> Dictionary:
	var dir := p_path.get_base_dir()
	if not _cache.has(dir):
		var cfg := ConfigFile.new()
		cfg.load(dir.path_join(FILE_NAME)) # 無ければ空
		_cache[dir] = cfg
	var cfg: ConfigFile = _cache[dir]
	var key := p_path.get_file()
	return {
		"root_key": int(cfg.get_value(key, "root_key", 60)),
		"one_shot": bool(cfg.get_value(key, "one_shot", true)),
		"release": float(cfg.get_value(key, "release", ChannelData.DEFAULT_RELEASE)),
	}


static func clear_cache() -> void:
	_cache.clear()
