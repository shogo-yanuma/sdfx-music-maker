#pragma once

// SoundFont 2（.sf2）と、録音を Ogg Vorbis で圧縮した SF3（.sf3、MuseScore General など）の読み込み。
// Godot に依存しない。ファイル全体を受け取り、プリセット（bank・program・名前）の一覧と、
// プリセットを鳴らすための区画（SampleZone）を作る。録音は使うときに 1 つずつ展開し、同じものは共有する。
// 対応しているもの: 鍵盤・強さの範囲、元の高さ・微調整・scaleTuning、音量（initialAttenuation）、パン、
// ループ（sampleModes）、音量のエンベロープ、exclusiveClass、録音の開始・終了・ループ位置のずらし。
// 省いているもの: フィルター、LFO（ビブラート）、モジュレーター、リバーブ・コーラスの量。

#include "engine_core.h"

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace sfx {

struct Sf2PresetInfo {
	std::string name;
	int bank = 0;
	int program = 0;
};

class SoundFont {
public:
	// ファイルの中身から読む。失敗したら false と r_error
	bool parse(const uint8_t *p_data, size_t p_size, std::string &r_error);

	const std::vector<Sf2PresetInfo> &presets() const { return preset_infos; }
	// プリセットの区画を作る。見つからなければ空。p_one_shot_drums: ループしない区画をワンショットにする（ドラムセット向け）。
	// 別のスレッドから呼んでよい（試聴の先読み。録音の展開は 1 つずつ行う）
	std::vector<SampleZone> preset_zones(int p_bank, int p_program, bool p_one_shot_drums);
	bool is_sf3() const { return compressed; }

private:
	struct Gen {
		uint16_t oper = 0;
		int16_t amount = 0;
	};
	struct Bag {
		uint16_t gen = 0;
	};
	struct Header { // phdr / inst
		std::string name;
		int bank = 0, program = 0;
		uint16_t bag = 0;
	};
	struct SampleHeader {
		std::string name;
		uint32_t start = 0, end = 0, loop_start = 0, loop_end = 0, rate = 44100;
		int original_pitch = 60, pitch_correction = 0;
		uint16_t type = 1;
	};
	std::vector<Header> phdr, inst;
	std::vector<Bag> pbag, ibag;
	std::vector<Gen> pgen, igen;
	std::vector<SampleHeader> shdr;
	std::vector<uint8_t> smpl; // SF2: 16bit の録音。SF3: Ogg Vorbis のストリームを並べたもの
	bool compressed = false;
	std::vector<Sf2PresetInfo> preset_infos;
	// 展開した録音（区画のずらしごと）。使っている楽器が無くなれば放す
	std::unordered_map<uint64_t, std::weak_ptr<const SampleData>> sample_cache;
	std::mutex mutex; // preset_zones（sample_cache）を守る

	SamplePtr sample(int p_index, int32_t p_start_ofs, int32_t p_end_ofs, std::string &r_error);
};

// Ogg Vorbis（メモリ上のストリーム全体）をモノラル（またはステレオ）の float に展開する
bool decode_vorbis(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error);

} // namespace sfx
