#pragma once

// Godot に依存しない音声エンジン本体。
// オーディオスレッドから render() が呼ばれ、メインスレッドからは
// シーケンス差し替え・コマンド投入・サンプル登録だけを行う。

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
	std::vector<float> right; // モノラル音源でも left と同じ内容を持つ
	double rate = 44100.0;
	int root_key = 60; // この鍵盤で原音の高さになる
	bool one_shot = true; // true: ノート長に関係なく最後まで鳴らす（ドラム向け）
	double release_sec = 0.005; // one_shot=false のとき、ノートが終わってから消えるまでの時間

	int64_t frames() const { return (int64_t)left.size(); }
};

using SamplePtr = std::shared_ptr<const SampleData>;
using SampleTable = std::unordered_map<int32_t, SamplePtr>;

struct NoteEvent {
	int64_t tick = 0;
	int64_t length = 0; // tick 単位
	int32_t sample_id = 0;
	int32_t key = 60; // MIDI ノート番号
	float velocity = 1.0f; // 音量倍率（ノートのベロシティ × チャンネル音量）
	float pan = 0.0f; // -1(左)..1(右)
	int32_t channel = 0;
};

struct Sequence {
	std::vector<NoteEvent> events; // tick 昇順
	int64_t loop_start = 0;
	int64_t loop_end = 0;
	bool loop_enabled = false;
};

enum class CommandType {
	PLAY,
	STOP,
	SEEK,
	PREVIEW,
	ALL_NOTES_OFF,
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

	EngineCore();

	// ---- メインスレッドから呼ぶ ----
	void set_mix_rate(double p_rate) { mix_rate.store(p_rate); }
	double get_mix_rate() const { return mix_rate.load(); }

	void set_tempo(double p_bpm) { bpm.store(p_bpm > 1.0 ? p_bpm : 1.0); }
	double get_tempo() const { return bpm.load(); }

	void set_ppq(int p_ppq) { ppq.store(p_ppq > 0 ? p_ppq : 96); }
	int get_ppq() const { return ppq.load(); }

	void set_sample(int32_t p_id, SamplePtr p_sample); // nullptr で削除
	void set_sequence(std::vector<NoteEvent> p_events);
	void set_loop(int64_t p_start, int64_t p_end, bool p_enabled);

	void push_command(const Command &p_cmd);

	bool is_playing() const { return playing.load(); }
	double get_position_tick() const { return position_tick.load(); }
	int get_active_voice_count() const { return active_voice_count.load(); }

	// ---- オーディオスレッド（またはオフライン書き出し）から呼ぶ ----
	// p_out は L,R,L,R... のインターリーブ。frames 分を上書きする。
	void render(float *p_out, int p_frames);

private:
	struct Voice {
		bool active = false;
		SamplePtr sample;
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
	};

	void apply_commands();
	void trigger(const NoteEvent &p_note, int p_offset, double p_ticks_per_frame);
	void render_voices(float *p_out, int p_frames);
	// 位置は整数フレームで進め、tick とは「基準点（anchor）＋ 経過フレーム × tpf」で対応させる。
	// tick を浮動小数で積算すると誤差で発音位置が ±1 フレーム揺れるため。
	double tick_at(int64_t p_frame) const { return anchor_tick + (double)(p_frame - anchor_frame) * anchor_tpf; }
	int64_t frame_of(double p_tick) const { return anchor_frame + (int64_t)std::llround((p_tick - anchor_tick) / anchor_tpf); }
	void reanchor(int64_t p_frame, double p_tick, double p_tpf);
	void trigger_events(const Sequence &p_seq, int64_t p_seg_begin, int64_t p_seg_end, int64_t p_block_begin);

	// 共有データ（ポインタ差し替えのみ mutex で保護）
	// retired_* はオーディオスレッドで解放しないよう、差し替え前の旧データを預けておく場所
	std::mutex shared_mutex;
	std::shared_ptr<const Sequence> pending_sequence;
	std::shared_ptr<const SampleTable> pending_samples;
	std::shared_ptr<const Sequence> retired_sequence;
	std::shared_ptr<const SampleTable> retired_samples;
	std::vector<Command> pending_commands;

	// オーディオスレッド側の状態
	std::shared_ptr<const Sequence> sequence;
	std::shared_ptr<const SampleTable> samples;
	std::vector<Command> command_work;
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

	// メインスレッド側の作業用コピー
	std::shared_ptr<const SampleTable> main_samples;
	std::shared_ptr<const Sequence> main_sequence;
	void publish_sequence(std::shared_ptr<const Sequence> p_seq);
};

} // namespace sfx
