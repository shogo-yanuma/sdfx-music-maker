#pragma once

// Godot に依存しない音声エンジン本体。
// オーディオスレッドから render() が呼ばれ、メインスレッドからは
// シーケンス差し替え・コマンド投入・サンプル登録だけを行う。

#include "effects.h"
#include "synth.h"

#include <atomic>
#include <cmath>
#include <cstdint>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>

namespace sfx {

struct SampleData {
	std::vector<float> left;
	std::vector<float> right; // モノラル音源では空（left を両方に使う。メモリを半分にするため）
	double rate = 44100.0;
	int root_key = 60; // この鍵盤で原音の高さになる
	bool one_shot = true; // true: ノート長に関係なく最後まで鳴らす（ドラム向け）
	double release_sec = 0.005; // one_shot=false のとき、ノートが終わってから消えるまでの時間
	float tune = 0.0f; // 半音（サンプルの編集の「ピッチ」。早回し・遅回し）

	int64_t frames() const { return (int64_t)left.size(); }
};

using SamplePtr = std::shared_ptr<const SampleData>;

// マルチサンプル（SFZ）の 1 区画: この鍵盤・ベロシティの範囲で、この録音を keycenter の高さとして鳴らす
struct SampleZone {
	SamplePtr sample;
	int lokey = 0, hikey = 127;
	int lovel = 0, hivel = 127; // 0..127
	int keycenter = 60;
	float gain = 1.0f; // volume（dB）を倍率にしたもの
	float tune = 0.0f; // 半音（cent / 100）
	int seq_length = 1, seq_position = 1; // ラウンドロビン（順番に切り替え）
	float lorand = 0.0f, hirand = 1.0f; // ランダムに切り替え
	double release_sec = 0.3;
	bool one_shot = false; // true: ノートの長さに関係なく最後まで鳴らす（チョップの断片など）
	// ---- SF2 / SF3（GM 音源）で使う。既定値なら今までどおり ----
	float scale = 1.0f; // 鍵盤 1 つで変わる半音（SF2 の scaleTuning / 100。ドラムは 0 で全部同じ高さのことがある）
	float pan = 0.0f; // -1..1。ノートのパンに足す（左右 2 つの録音を組にしたステレオは -1 と 1 の 2 区画）
	enum LoopMode : int { LOOP_NONE = 0, LOOP_ON = 1, LOOP_UNTIL_RELEASE = 3 }; // SF2 の sampleModes と同じ番号
	int loop_mode = LOOP_NONE;
	int64_t loop_start = 0, loop_end = 0; // フレーム（loop_end の手前で loop_start に戻る）
	bool env = false; // 音量のエンベロープを使う（リリースは release_sec。100 dB 下がるまでの時間）
	float env_delay = 0.0f, env_attack = 0.0f, env_hold = 0.0f, env_decay = 0.0f; // 秒（decay も 100 dB 下がるまでの時間）
	float env_sustain = 1.0f; // 倍率
	int exclusive = 0; // 0 以外: 同じチャンネル・楽器で同じ番号の音を止める（オープンハイハットをクローズドで止める）
};

struct MultiSampleData {
	std::vector<SampleZone> zones;
};
using MultiPtr = std::shared_ptr<const MultiSampleData>;

// アルペジエーター（チャンネルごと）: 押さえている音を、拍の刻みで 1 音ずつ鳴らす
struct ArpSettings {
	enum Mode : int { UP, DOWN, UP_DOWN, PLAYED, RANDOM, CHORD };
	bool on = false;
	int mode = UP;
	double beats = 0.25; // 1 歩の長さ（拍）
	float gate = 0.5f; // 1 音の長さ（1 歩に対する割合）
	int octaves = 1; // 何オクターブ上まで広げるか（1 = 押さえた音だけ）
};

// 楽器。サンプラー（sample）・マルチサンプル（multi）・シンセ（synth）のどれか 1 つを持つ
struct Instrument {
	SamplePtr sample;
	SynthPtr synth;
	MultiPtr multi;
	ArpSettings arp;
};
using SampleTable = std::unordered_map<int32_t, Instrument>;

struct NoteEvent {
	int64_t tick = 0;
	int64_t length = 0; // tick 単位
	int32_t sample_id = 0;
	int32_t key = 60; // MIDI ノート番号
	float velocity = 1.0f; // 音量倍率（ノートのベロシティ × チャンネル音量）
	float pan = 0.0f; // -1(左)..1(右)
	int32_t channel = 0;
	int32_t track = 0; // 出力先のミキサートラック（0 = マスター）
	float layer_velocity = -1.0f; // マルチサンプルの層を選ぶベロシティ 0..1（負なら velocity を使う）
	bool held = false; // 鍵盤の演奏: NOTE_OFF が来るまで鳴らし続ける（length は無視）
	bool reverse = false; // このノートだけ逆再生（サンプル・断片の向きを反転。シンセは無視）
};

// オートメーション 1 本（ある値を曲の時間に沿って動かす）。点は tick 昇順で、値は 0..1（map で実際の値にする）
struct AutoLane {
	enum Target : int {
		TRACK_GAIN, // ミキサートラックの音量（index = トラック）
		TRACK_PAN,
		EFFECT_PARAM, // fx の param
		SYNTH_PARAM, // synth の param
		CHANNEL_VOLUME, // チャンネルの音量（index = チャンネルのスロット）。発音中の音にも効く
		CHANNEL_PITCH, // チャンネルのピッチ（半音）
	};
	enum Map : int {
		LINEAR, // min..max
		LOG, // min..max を対数で
		GAIN, // フェーダー: max * n^3
	};
	int target = TRACK_GAIN;
	int index = 0;
	int param = -1;
	EffectPtr fx;
	SynthPtr synth;
	int map = LINEAR;
	float min = 0.0f;
	float max = 1.0f;
	std::vector<double> ticks;
	std::vector<float> values;

	float eval(double p_tick) const; // 0..1。最初の点より前は最初の値、最後より後は最後の値
	float to_real(float p_norm) const;
};

// 曲の途中のテンポの切り替え（その tick から bpm になる）
struct TempoPoint {
	int64_t tick = 0;
	double bpm = 120.0;
};

struct Sequence {
	std::vector<NoteEvent> events; // tick 昇順
	// テンポの切り替え（tick 昇順・tick > 0）。最初の切り替えより前（カウントインを含む）は set_tempo のテンポ
	std::vector<TempoPoint> tempos;
	int64_t loop_start = 0;
	int64_t loop_end = 0;
	bool loop_enabled = false;
	bool cut_at_loop = false; // ループの先頭に戻るとき、鳴っている音を止める（パターンの長さで音を切る）
	std::vector<AutoLane> lanes;
	std::unordered_map<int32_t, int> channel_slots; // チャンネル id -> オートメーションのスロット
};

enum class CommandType {
	PLAY,
	STOP,
	SEEK,
	PREVIEW,
	ALL_NOTES_OFF,
	NOTE_OFF, // 鍵盤を離した（note.channel と note.key の held な声を離す）
};

// ミキサートラックごとのエフェクトの並び（構造が変わったときだけ差し替える）
struct MixerGraph {
	std::vector<EffectPtr> chains[64];
};

struct Command {
	CommandType type = CommandType::STOP;
	double tick = 0.0;
	NoteEvent note;
};

class EngineCore {
public:
	static constexpr int MAX_VOICES = 128;
	static constexpr double RELEASE_SEC = 0.005; // 停止時・最短のフェードアウト（クリック防止）
	static constexpr int MAX_TRACKS = 33; // 0 = マスター、1..32 = インサート
	static constexpr int MAX_EFFECTS = 8; // 1 トラックに挿せるエフェクトの数
	static constexpr int CHUNK = 256; // 内部の処理単位（フレーム）
	static constexpr int MAX_CHANNEL_SLOTS = 256; // チャンネルの音量・ピッチを動かせるチャンネルの数
	static_assert(MAX_TRACKS <= 64, "MixerGraph::chains");

	EngineCore();

	// ---- メインスレッドから呼ぶ ----
	void set_mix_rate(double p_rate) { mix_rate.store(p_rate); }
	double get_mix_rate() const { return mix_rate.load(); }

	void set_tempo(double p_bpm) { bpm.store(p_bpm > 1.0 ? p_bpm : 1.0); }
	double get_tempo() const { return bpm.load(); }

	void set_ppq(int p_ppq) { ppq.store(p_ppq > 0 ? p_ppq : 96); }
	int get_ppq() const { return ppq.load(); }

	// メトロノーム: 再生中の拍ごとにクリックを鳴らす（ミキサーを通さず出力に直接足す。書き出しには入らない）。
	// 再生位置が負（カウントイン）の間は、オフでも鳴らす
	void set_metronome(bool p_on) { metronome_on.store(p_on); }
	bool get_metronome() const { return metronome_on.load(); }
	void set_meter(int p_beats_per_bar, int p_ticks_per_beat) {
		beats_per_bar.store(p_beats_per_bar > 0 ? p_beats_per_bar : 4);
		ticks_per_beat.store(p_ticks_per_beat > 0 ? p_ticks_per_beat : 96);
	}
	void set_metronome_volume(float p_v) { metronome_volume.store(p_v); }

	void set_sample(int32_t p_id, SamplePtr p_sample); // nullptr で削除
	void set_synth(int32_t p_id, SynthPtr p_synth); // nullptr で削除（同じ id のサンプルも消える）
	void set_multi(int32_t p_id, MultiPtr p_multi); // nullptr で削除
	void set_arp(int32_t p_id, const ArpSettings &p_arp); // 楽器を差し替えても残る
	void set_sequence(std::vector<NoteEvent> p_events);
	void set_loop(int64_t p_start, int64_t p_end, bool p_enabled, bool p_cut = false);
	// 曲の途中のテンポの切り替えを差し替える（再生中のみ効く。空なら set_tempo のテンポのまま）
	void set_tempo_map(std::vector<TempoPoint> p_points);
	// オートメーションを差し替える（再生中のみ効く）。p_slots はチャンネル id -> スロット
	void set_automation(std::vector<AutoLane> p_lanes, std::unordered_map<int32_t, int> p_slots);

	void push_command(const Command &p_cmd);

	// ミキサー。p_gain は線形の倍率、p_pan は -1..1（バランス）
	void set_track_params(int p_track, float p_gain, float p_pan, bool p_muted);
	void set_track_effects(int p_track, std::vector<EffectPtr> p_chain);
	// 前回呼んでからのピーク（L, R）を返してリセットする
	void take_track_peak(int p_track, float &r_l, float &r_r);

	bool is_playing() const { return playing.load(); }
	double get_position_tick() const { return position_tick.load(); }
	int get_active_voice_count() const { return active_voice_count.load(); }

	// ---- オーディオスレッド（またはオフライン書き出し）から呼ぶ ----
	// p_out は L,R,L,R... のインターリーブ。frames 分を上書きする。
	void render(float *p_out, int p_frames);
	void render_chunk(float *p_out, int p_frames); // p_frames <= CHUNK

private:
	struct Voice {
		bool active = false;
		SamplePtr sample;
		SynthPtr synth; // シンセのときだけ（sample は空）
		SynthVoice sv;
		double pos = 0.0; // サンプル内の再生位置（フレーム）
		double step = 1.0; // 1 出力フレームあたりの進み
		float gain_l = 1.0f;
		float gain_r = 1.0f;
		int start_offset = 0; // このブロック内で鳴り始めるフレーム
		int64_t gate_remaining = -1; // 残りゲート長（出力フレーム）。-1 は無制限
		float release_gain = 1.0f;
		float release_step = 0.0f; // > 0 ならリリース中
		float release_rate = 0.0f; // ゲート終了時に使う release_step
		uint64_t serial = 0; // ボイススチール用の発音順
		int32_t channel = 0;
		int32_t track = 0;
		int slot = -1; // オートメーションのスロット（無ければ -1）
		int held_key = -1; // 鍵盤で押さえている音（NOTE_OFF で離す）。-1 は通常のノート
		bool reverse = false; // 録音を後ろから読む
		int cut_at = -1; // このブロックのこの位置から素早く消す（ループの切れ目）。-1 はなし
		float chan_gain = 1.0f; // このブロックのチャンネル音量（シンセ用）
		// シンセ用: このブロックで発音するノート（trigger で予約し、描画のときに note_on する）
		bool pending_note_on = false;
		int note_on_offset = 0;
		int pending_key = 60;
		bool pending_legato = false;
		int gate_from = 0; // gate_remaining を数え始めるブロック内の位置
		uint32_t seed = 1;
		// SF2 / SF3 の区画
		int32_t inst_id = 0; // 鳴らした楽器（exclusive で止める相手を探す）
		int exclusive = 0;
		int loop_mode = 0;
		double loop_start = 0.0, loop_end = 0.0;
		bool released = false; // ゲートが終わった（エンベロープのリリース・押さえている間のループの終わり）
		bool env_on = false;
		int env_stage = 0; // ENV_*
		int64_t env_count = 0; // DELAY / HOLD の残りフレーム
		float env_amp = 1.0f;
		float env_attack_step = 1.0f; // 1 フレームの増え
		float env_decay_mul = 1.0f; // 1 フレームの倍率
		float env_release_mul = 1.0f;
		float env_sustain = 1.0f;
		int64_t env_hold_frames = 0;
	};
	enum EnvStage : int { ENV_DELAY, ENV_ATTACK, ENV_HOLD, ENV_DECAY, ENV_SUSTAIN, ENV_RELEASE };
	static float env_next(Voice &v); // エンベロープを 1 フレーム進めて倍率を返す（消え切ったら active を下ろす）
	uint64_t excl_serial_limit = 0; // この番号までに鳴らした音だけを exclusive で止める（同じノートで重ねた区画を止めない）

	struct Track {
		// メインスレッドから書く値
		std::atomic<float> gain{ 1.0f };
		std::atomic<float> pan{ 0.0f };
		std::atomic<bool> muted{ false };
		// オーディオスレッドが書き、メインスレッドが読んでリセットする値
		std::atomic<float> peak_l{ 0.0f };
		std::atomic<float> peak_r{ 0.0f };
		// オーディオスレッドのみ（クリック防止のため倍率をなめらかに変える）
		float cur_l = -1.0f;
		float cur_r = -1.0f;
	};

	void mix_tracks(float *p_out, int p_frames);

	void apply_commands();
	Voice *alloc_voice();
	int find_slot(int32_t p_channel) const {
		auto it = sequence->channel_slots.find(p_channel);
		return it != sequence->channel_slots.end() ? it->second : -1;
	}
	void trigger_synth(const NoteEvent &p_note, const SynthPtr &p_synth, int p_offset, double p_ticks_per_frame);
	void trigger(const NoteEvent &p_note, int p_offset, double p_ticks_per_frame);
	void trigger_sample(const NoteEvent &p_note, const SampleZone &p_zone, int p_offset, double p_ticks_per_frame);
	void trigger_multi(const NoteEvent &p_note, const MultiSampleData &p_multi, int p_offset, double p_ticks_per_frame);
	void render_voices(int p_frames);
	// RELEASE_SEC で 1 から 0 まで下げるときの 1 フレームの減り（停止・ループの切れ目・パターンの終わりで音を切る）
	float quick_release_step() const { return (float)(1.0 / (RELEASE_SEC * mix_rate.load())); }
	void fade_out_all();

	// ---- アルペジエーター（オーディオスレッドのみ）----
	// 位置は arp_clock（止まっている間も進む、通しのフレーム数）で数える
	static constexpr int MAX_ARPS = 32;
	static constexpr int MAX_ARP_NOTES = 16;
	struct ArpNote {
		NoteEvent note;
		int64_t start = 0;
		int64_t end = 0; // 離す位置（押さえたままなら INT64_MAX）
		uint64_t order = 0; // 押さえた順
	};
	struct ArpState {
		int32_t id = -1;
		ArpNote notes[MAX_ARP_NOTES];
		int count = 0;
		int64_t next_free = 0; // 止まっているときの、次の 1 歩の位置
		int64_t step = 0; // 何歩目か（並び方を決める）
		uint64_t order = 0;
		uint32_t rnd = 12345;
	};
	ArpState arps[MAX_ARPS];
	int64_t arp_clock = 0; // このブロックの先頭
	bool arp_bypass = false; // アルペジエーターが鳴らす音は、もう一度アルペジエーターに入れない
	void arp_add(const NoteEvent &p_note, const ArpSettings &p_arp, int p_offset, double p_ticks_per_frame);
	void arp_release(int32_t p_channel, int p_key);
	void arp_advance(int64_t p_seg_begin, int64_t p_seg_end, int64_t p_block_begin);
	void arp_fire(ArpState &r_state, const ArpSettings &p_arp, int p_offset);
	void arp_clear();
	double free_tpf() const { return bpm.load() * ppq.load() / (60.0 * mix_rate.load()); }
	double tpf_of(double p_bpm) const { return p_bpm * ppq.load() / (60.0 * mix_rate.load()); }
	// p_tick の時点のテンポ（その tick ちょうどの切り替えを含む）
	double bpm_at(const Sequence &p_seq, double p_tick) const;
	// p_tick より後の最初の切り替え（無ければ nullptr）
	static const TempoPoint *next_tempo(const Sequence &p_seq, double p_tick);
	// [p_from, p_to) の tick がかかるフレーム数（テンポの切り替えを反映。ノートの長さ用）
	double frames_between(const Sequence &p_seq, double p_from, double p_to) const;
	double cur_bpm = 120.0; // オーディオスレッド: 今のブロックのテンポ（再生中は切り替えを反映）
	std::unordered_map<int32_t, ArpSettings> main_arps; // メインスレッド: 楽器を差し替えても設定を残すため
	void publish_samples(std::shared_ptr<SampleTable> p_table);

	bool track_has_signal[MAX_TRACKS] = {};
	void apply_automation(const Sequence &p_seq, double p_tick);
	float chan_gain[MAX_CHANNEL_SLOTS];
	float chan_bend[MAX_CHANNEL_SLOTS];
	bool chan_dirty = false;
	void render_synth_voice(Voice &v, int p_frames);
	float synth_tmp_l[CHUNK] = {};
	float synth_tmp_r[CHUNK] = {};
	SynthContext synth_ctx;
	double free_beats = 0.0;
	uint32_t synth_seed = 0x9e3779b9u;
	// 位置は整数フレームで進め、tick とは「基準点（anchor）＋ 経過フレーム × tpf」で対応させる。
	// tick を浮動小数で積算すると誤差で発音位置が ±1 フレーム揺れるため。
	double tick_at(int64_t p_frame) const { return anchor_tick + (double)(p_frame - anchor_frame) * anchor_tpf; }
	int64_t frame_of(double p_tick) const { return anchor_frame + (int64_t)std::llround((p_tick - anchor_tick) / anchor_tpf); }
	void reanchor(int64_t p_frame, double p_tick, double p_tpf);
	void trigger_events(const Sequence &p_seq, int64_t p_seg_begin, int64_t p_seg_end, int64_t p_block_begin);
	// [p_seg_begin, p_seg_end) にある拍の頭を click_starts に予約する（tick は今の anchor で数える）
	void schedule_clicks(int64_t p_seg_begin, int64_t p_seg_end, int64_t p_block_begin);
	void render_clicks(float *p_out, int p_frames);

	// 共有データ（ポインタ差し替えのみ mutex で保護）
	// retired_* はオーディオスレッドで解放しないよう、差し替え前の旧データを預けておく場所
	std::mutex shared_mutex;
	std::shared_ptr<const Sequence> pending_sequence;
	std::shared_ptr<const SampleTable> pending_samples;
	std::shared_ptr<const Sequence> retired_sequence;
	std::shared_ptr<const SampleTable> retired_samples;
	std::shared_ptr<const MixerGraph> pending_graph;
	std::shared_ptr<const MixerGraph> retired_graph;
	std::vector<Command> pending_commands;

	// オーディオスレッド側の状態
	std::shared_ptr<const Sequence> sequence;
	std::shared_ptr<const SampleTable> samples;
	std::vector<Command> command_work;
	std::shared_ptr<const MixerGraph> graph;
	Track tracks[MAX_TRACKS];
	std::vector<float> track_buf; // [track][L/R][CHUNK]
	std::vector<float> key_buf; // エフェクト前の信号（サイドチェイン用）。並びは track_buf と同じ
	const float *key_l_ptr[MAX_TRACKS] = {};
	const float *key_r_ptr[MAX_TRACKS] = {};
	float *buf_l(int p_track) { return &track_buf[(size_t)p_track * 2 * CHUNK]; }
	float *buf_r(int p_track) { return &track_buf[((size_t)p_track * 2 + 1) * CHUNK]; }
	Voice voices[MAX_VOICES];
	uint64_t voice_serial = 0;
	int64_t frame_pos = 0; // 再生開始からの経過フレーム（オーディオスレッドのみ）
	int64_t anchor_frame = 0;
	double anchor_tick = 0.0;
	double anchor_tpf = 1.0; // ticks per frame

	// メインスレッドから参照する値
	std::atomic<double> mix_rate{ 44100.0 };
	std::atomic<double> bpm{ 120.0 };
	std::atomic<int> ppq{ 96 };
	std::atomic<bool> playing{ false };
	std::atomic<double> position_tick{ 0.0 };
	std::atomic<int> active_voice_count{ 0 };
	uint32_t rr_counter[256] = {}; // マルチサンプルのラウンドロビン（楽器 id の下位 8 bit ごと）
	uint32_t rand_state = 22222;
	std::atomic<bool> metronome_on{ false };
	std::atomic<int> beats_per_bar{ 4 };
	std::atomic<int> ticks_per_beat{ 96 };
	std::atomic<float> metronome_volume{ 0.5f };
	// オーディオスレッドのみ: このブロックで鳴らし始めるクリック（ブロック内の位置と、小節の頭かどうか）
	static constexpr int MAX_CLICKS = 8;
	int click_starts[MAX_CLICKS] = {};
	bool click_accent[MAX_CLICKS] = {};
	int click_count = 0;
	int click_remaining = 0; // 鳴っているクリックの残りフレーム
	int click_len = 0;
	double click_phase = 0.0;
	double click_freq = 1000.0;

	// メインスレッド側の作業用コピー
	std::shared_ptr<const SampleTable> main_samples;
	std::shared_ptr<const Sequence> main_sequence;
	std::shared_ptr<const MixerGraph> main_graph;
	void publish_sequence(std::shared_ptr<const Sequence> p_seq);
};

} // namespace sfx
