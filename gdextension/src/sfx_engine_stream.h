#pragma once

#include "engine_core.h"
#include "pitch_tune.h"

#include <list>

#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <memory>
#include <unordered_map>
#include <vector>

namespace godot {

// DAW の音声エンジンを AudioStream として公開するクラス。
// AudioStreamPlayer に設定して常時再生しておき、再生・停止は transport_* で行う。
class SfxEngineStream : public AudioStream {
	GDCLASS(SfxEngineStream, AudioStream)

	std::shared_ptr<sfx::EngineCore> core;
	// エフェクトは GDScript 側の id で管理する（同じ id・種類なら作り直さず、状態を保つ）
	std::unordered_map<int64_t, sfx::EffectPtr> effects_by_id;
	std::vector<int64_t> track_effect_ids[sfx::EngineCore::MAX_TRACKS];
	// シンセの音色はチャンネル id ごとに持ち続ける（つまみの変更は作り直さずに反映する）
	std::unordered_map<int64_t, sfx::SynthPtr> synths;
	// 読み込んだ WAV の使い回し（同じファイルを複数のチャンネル・楽器で共有する）
	std::unordered_map<std::string, std::weak_ptr<const sfx::SampleData>> sample_cache;
	// 音程補正の解析結果と、最後に作った補正済みの音（つまみを動かすたびに解析し直さないため。最近使ったものだけ）
	struct TuneCache {
		std::string key;
		uint64_t modified = 0; // ファイルの更新時刻（録り直して上書きしたら解析し直す）
		sfx::SamplePtr source;
		sfx::PitchTrack track;
		sfx::TuneSettings settings;
		sfx::SamplePtr tuned;
	};
	std::list<TuneCache> tune_cache;
	TuneCache *analyze_cached(const String &p_path, String &r_error);
	sfx::SamplePtr load_wav_cached(const String &p_path, String &r_error);

protected:
	static void _bind_methods();

public:
	SfxEngineStream();

	Ref<AudioStreamPlayback> _instantiate_playback() const override;
	String _get_stream_name() const override;
	double _get_length() const override { return 0.0; }
	bool _is_monophonic() const override { return true; }

	// サンプル
	bool load_sample(int p_id, const String &p_path, int p_root_key, bool p_one_shot, double p_release_sec);
	void unload_sample(int p_id);
	// マルチサンプル（SFZ を GDScript で読んだ区画の並び）。読み込めた区画の数を返す
	int load_multisample(int p_id, const Array &p_zones);
	// SoundFont（.sf2 / .sf3。GM 音源）のプリセット [{bank, program, name}]（bank・program の順。読めなければ空）
	static Array soundfont_presets(const String &p_path);
	// SoundFont のプリセットを楽器として読み込む。読み込めた区画の数を返す（bank 128 はドラムセット: ループしない音はワンショット）
	int load_soundfont(int p_id, const String &p_path, int p_bank, int p_program);
	// 試聴の先読み: プリセットの録音を展開して、最近の数個を持っておく（あとの load_soundfont がすぐ済む）。
	// 別のスレッドから呼んでよい（メニューを止めないため）。区画の数を返す
	static int prepare_soundfont(const String &p_path, int p_bank, int p_program);
	// サンプルの編集（非破壊）。opts: {start, end (0..1), reverse, fade_in, fade_out (ms), gain (dB), tune (半音),
	//   autotune: {scale_mask (bit 0 = C), speed (ms), mix (0..1)}（空なら音程補正なし。切り取りの前の元の音に掛ける）,
	//   warp: {semitones, stretch}（長さを保つピッチ・高さを保つ長さ）,
	//   notes: [{start, end, to_start, to_end (0..1), shift (半音)}]（歌の 1 音ずつの直し）,
	//   root_key, one_shot, release (秒), slices: [{start, end, reverse}], slice_key (最初の断片の鍵盤)}
	// slices があればチョップ（断片を slice_key から順に鍵盤へ。どれも元の高さで鳴る）
	bool load_sample_edit(int p_id, const String &p_path, const Dictionary &p_opts);
	// {frames, rate, channels, seconds}（読めなければ空）
	Dictionary get_sample_info(const String &p_path);
	// 波形の表示用 (min, max) × buckets（[from, to) は 0..1）
	PackedFloat32Array get_waveform(const String &p_path, double p_from, double p_to, int p_buckets);
	// 音の立ち上がりの位置（0..1）
	PackedFloat64Array detect_onsets(const String &p_path, double p_sensitivity);
	// 声の高さ（5ms ごとの MIDI ノート番号。音程の無い所は -1）
	PackedFloat32Array get_pitch(const String &p_path);
	// アルペジエーター: {on, mode (0 上がる / 1 下がる / 2 上下 / 3 弾いた順 / 4 ランダム / 5 和音で刻む), beats (1 歩の拍), gate (0..1), octaves (1..4)}
	void set_arp(int p_id, const Dictionary &p_arp);
	// 歌を 1 音ずつに分けたもの [{start, end (0..1), key (ノート番号、小数あり)}]
	Array get_voice_notes(const String &p_path);
	// 声によく合うメジャーの主音（0 = C … 11 = B）。音程が見つからなければ -1
	int guess_major_key(const String &p_path);

	// シンセ（id はサンプルと同じ空間。同じ id のサンプルは置き換わる）
	Array get_synth_catalog() const;
	void set_synth(int p_id, const Dictionary &p_params);
	void set_synth_param(int p_id, const String &p_name, float p_value);

	// テンポ・シーケンス
	void set_tempo(double p_bpm);
	void set_tempo_map(const PackedFloat64Array &p_points);
	double get_tempo() const;
	void set_ppq(int p_ppq);
	void set_metronome(bool p_on);
	bool get_metronome() const;
	void set_meter(int p_beats_per_bar, int p_ticks_per_beat);
	void set_metronome_volume(float p_volume);
	int get_ppq() const;
	void set_sequence(const Array &p_events);
	void set_loop(int64_t p_start_tick, int64_t p_end_tick, bool p_enabled, bool p_cut);
	// lanes: Array[Dictionary] { target, track, channel, effect_id, param, map, min, max, points: PackedFloat64Array(tick, 値, tick, 値...) }
	void set_automation(const Array &p_lanes);

	// トランスポート
	void transport_play();
	void transport_stop();
	void transport_seek(double p_tick);
	bool is_transport_playing() const;
	double get_position_tick() const;

	// 試聴・その他
	// p_layer_velocity: マルチサンプルの強さの層を選ぶ値 0..1（負なら p_velocity。p_velocity はチャンネル音量込みなので、層には素の強さを渡す）
	void preview_note(int p_sample_id, int p_key, float p_velocity, int64_t p_length_ticks, int p_track, float p_layer_velocity, bool p_reverse);
	void all_notes_off();
	// 鍵盤の演奏（MIDI キーボード・PC キーボード）。note_off まで鳴らし続ける
	void live_note_on(int p_sample_id, int p_key, float p_velocity, int p_track, float p_layer_velocity);
	void live_note_off(int p_sample_id, int p_key);
	int get_active_voice_count() const;

	// ミキサー
	int get_mixer_track_count() const { return sfx::EngineCore::MAX_TRACKS; }
	int get_max_effects() const { return sfx::EngineCore::MAX_EFFECTS; }
	Array get_effect_catalog() const;
	void set_track_params(int p_track, float p_gain, float p_pan, bool p_muted);
	// effects: Array[Dictionary] { id, type, enabled, params: { name: value } }
	void set_track_effects(int p_track, const Array &p_effects);
	void set_effect_param(int64_t p_effect_id, const String &p_name, float p_value);
	void set_effect_enabled(int64_t p_effect_id, bool p_enabled);
	Vector2 get_track_peak(int p_track);

	// 実時間を待たずに描画する（書き出し・テスト用）。
	// リアルタイム再生中のストリームに対しては呼ばないこと。
	PackedVector2Array render_offline(int p_frames, double p_mix_rate);

	// OGG Vorbis にエンコードする（書き出し用。エンジンの状態は使わない）。失敗したら空
	PackedByteArray encode_ogg(const PackedVector2Array &p_frames, int p_mix_rate, float p_quality) const;
	// 16bit ステレオの WAV ファイルの中身（ディザなし・-1..1 で切る）
	PackedByteArray encode_wav16(const PackedVector2Array &p_frames, int p_mix_rate) const;
	// 区間 [from, to) のピーク（書き出しで曲の終わりの無音を見つけるため）
	float peak(const PackedVector2Array &p_frames, int64_t p_from, int64_t p_to) const;
};

class SfxEngineStreamPlayback : public AudioStreamPlayback {
	GDCLASS(SfxEngineStreamPlayback, AudioStreamPlayback)

	std::shared_ptr<sfx::EngineCore> core;
	bool active = false;

protected:
	static void _bind_methods() {}

public:
	void set_core(const std::shared_ptr<sfx::EngineCore> &p_core) { core = p_core; }

	void _start(double p_from_pos) override { active = true; }
	void _stop() override { active = false; }
	bool _is_playing() const override { return active; }
	int32_t _mix(AudioFrame *p_buffer, float p_rate_scale, int32_t p_frames) override;
};

} // namespace godot
