#pragma once

#include "engine_core.h"

#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <memory>

namespace godot {

// DAW の音声エンジンを AudioStream として公開するクラス。
// AudioStreamPlayer に設定して常時再生しておき、再生・停止は transport_* で行う。
class SfxEngineStream : public AudioStream {
	GDCLASS(SfxEngineStream, AudioStream)

	std::shared_ptr<sfx::EngineCore> core;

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

	// テンポ・シーケンス
	void set_tempo(double p_bpm);
	double get_tempo() const;
	void set_ppq(int p_ppq);
	int get_ppq() const;
	void set_sequence(const Array &p_events);
	void set_loop(int64_t p_start_tick, int64_t p_end_tick, bool p_enabled);

	// トランスポート
	void transport_play();
	void transport_stop();
	void transport_seek(double p_tick);
	bool is_transport_playing() const;
	double get_position_tick() const;

	// 試聴・その他
	void preview_note(int p_sample_id, int p_key, float p_velocity, int64_t p_length_ticks);
	void all_notes_off();
	int get_active_voice_count() const;

	// 実時間を待たずに描画する（書き出し・テスト用）。
	// リアルタイム再生中のストリームに対しては呼ばないこと。
	PackedVector2Array render_offline(int p_frames, double p_mix_rate);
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
