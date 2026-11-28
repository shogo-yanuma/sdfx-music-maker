#include "engine_core.h"

#include <algorithm>
#include <cmath>

namespace sfx {

EngineCore::EngineCore() {
	main_samples = std::make_shared<SampleTable>();
	main_sequence = std::make_shared<Sequence>();
	samples = main_samples;
	sequence = main_sequence;
	pending_commands.reserve(256);
	command_work.reserve(256);
}

// ------------------------------------------------------------
// メインスレッド側
// ------------------------------------------------------------

void EngineCore::set_sample(int32_t p_id, SamplePtr p_sample) {
	auto table = std::make_shared<SampleTable>(*main_samples);
	if (p_sample) {
		(*table)[p_id] = std::move(p_sample);
	} else {
		table->erase(p_id);
	}
	main_samples = table;

	std::lock_guard<std::mutex> lock(shared_mutex);
	retired_samples.reset();
	pending_samples = table;
}

void EngineCore::publish_sequence(std::shared_ptr<const Sequence> p_seq) {
	main_sequence = p_seq;
	std::lock_guard<std::mutex> lock(shared_mutex);
	retired_sequence.reset();
	pending_sequence = std::move(p_seq);
}

void EngineCore::set_sequence(std::vector<NoteEvent> p_events) {
	std::stable_sort(p_events.begin(), p_events.end(),
			[](const NoteEvent &a, const NoteEvent &b) { return a.tick < b.tick; });
	auto seq = std::make_shared<Sequence>(*main_sequence);
	seq->events = std::move(p_events);
	publish_sequence(seq);
}

void EngineCore::set_loop(int64_t p_start, int64_t p_end, bool p_enabled) {
	auto seq = std::make_shared<Sequence>(*main_sequence);
	seq->loop_start = p_start;
	seq->loop_end = p_end;
	seq->loop_enabled = p_enabled;
	publish_sequence(seq);
}

void EngineCore::push_command(const Command &p_cmd) {
	std::lock_guard<std::mutex> lock(shared_mutex);
	pending_commands.push_back(p_cmd);
}

// ------------------------------------------------------------
// オーディオスレッド側
// ------------------------------------------------------------

void EngineCore::apply_commands() {
	const double tpf = bpm.load() * ppq.load() / (60.0 * mix_rate.load());
	for (const Command &cmd : command_work) {
		switch (cmd.type) {
			case CommandType::PLAY:
				playing.store(true);
				break;
			case CommandType::STOP:
				playing.store(false);
				for (Voice &v : voices) {
					if (v.active && v.release_step <= 0.0f) {
						v.release_step = (float)(1.0 / (RELEASE_SEC * mix_rate.load()));
					}
				}
				break;
			case CommandType::SEEK:
				reanchor(frame_pos, std::max(0.0, cmd.tick), tpf);
				position_tick.store(anchor_tick);
				break;
			case CommandType::PREVIEW:
				trigger(cmd.note, 0, tpf);
				break;
			case CommandType::ALL_NOTES_OFF:
				for (Voice &v : voices) {
					if (v.active && v.release_step <= 0.0f) {
						v.release_step = (float)(1.0 / (RELEASE_SEC * mix_rate.load()));
					}
				}
				break;
		}
	}
	command_work.clear();
}

void EngineCore::trigger(const NoteEvent &p_note, int p_offset, double p_ticks_per_frame) {
	auto it = samples->find(p_note.sample_id);
	if (it == samples->end() || !it->second || it->second->frames() == 0) {
		return;
	}
	const SamplePtr &smp = it->second;

	// 空きボイスを探す。無ければ一番古いものを奪う
	Voice *target = nullptr;
	Voice *oldest = &voices[0];
	for (Voice &v : voices) {
		if (!v.active) {
			target = &v;
			break;
		}
		if (v.serial < oldest->serial) {
			oldest = &v;
		}
	}
	if (!target) {
		target = oldest;
	}

	Voice &v = *target;
	v.active = true;
	v.sample = smp;
	v.pos = 0.0;
	v.step = smp->rate / mix_rate.load() * std::pow(2.0, (p_note.key - smp->root_key) / 12.0);
	// velocity にはチャンネル音量も掛けて渡されるので、1 を超えてもよい
	const float vel = std::clamp(p_note.velocity, 0.0f, 4.0f);
	const float pan = std::clamp(p_note.pan, -1.0f, 1.0f);
	v.gain_l = vel * std::min(1.0f, 1.0f - pan);
	v.gain_r = vel * std::min(1.0f, 1.0f + pan);
	v.start_offset = p_offset;
	if (smp->one_shot || p_note.length <= 0) {
		v.gate_remaining = -1;
	} else {
		v.gate_remaining = std::max<int64_t>(1, (int64_t)std::llround(p_note.length / p_ticks_per_frame));
	}
	v.release_gain = 1.0f;
	v.release_step = 0.0f;
	v.release_rate = (float)(1.0 / (std::max(RELEASE_SEC, smp->release_sec) * mix_rate.load()));
	v.serial = ++voice_serial;
	v.channel = p_note.channel;
}

void EngineCore::reanchor(int64_t p_frame, double p_tick, double p_tpf) {
	anchor_frame = p_frame;
	anchor_tick = p_tick;
	anchor_tpf = p_tpf;
}

// フレーム区間 [p_seg_begin, p_seg_end) に丸められるイベントを発音する。
// tick 境界を「フレーム − 0.5」に置くことで、区間をまたいでも重複・取りこぼしが起きない。
void EngineCore::trigger_events(const Sequence &p_seq, int64_t p_seg_begin, int64_t p_seg_end, int64_t p_block_begin) {
	const double lo = tick_at(p_seg_begin) - 0.5 * anchor_tpf;
	const double hi = tick_at(p_seg_end) - 0.5 * anchor_tpf;
	auto it = std::lower_bound(p_seq.events.begin(), p_seq.events.end(), lo,
			[](const NoteEvent &e, double t) { return (double)e.tick < t; });
	for (; it != p_seq.events.end() && (double)it->tick < hi; ++it) {
		const int64_t f = std::clamp(frame_of((double)it->tick), p_seg_begin, p_seg_end - 1);
		trigger(*it, (int)(f - p_block_begin), anchor_tpf);
	}
}

void EngineCore::render_voices(float *p_out, int p_frames) {
	int active = 0;
	for (Voice &v : voices) {
		if (!v.active) {
			continue;
		}
		const SampleData &s = *v.sample;
		const int64_t n = s.frames();
		const float *L = s.left.data();
		const float *R = s.right.data();
		for (int f = v.start_offset; f < p_frames; ++f) {
			if (v.gate_remaining == 0 && v.release_step <= 0.0f) {
				v.release_step = v.release_rate;
			}
			if (v.gate_remaining > 0) {
				--v.gate_remaining;
			}
			const int64_t ip = (int64_t)v.pos;
			if (ip >= n) {
				v.active = false;
				break;
			}
			const float frac = (float)(v.pos - (double)ip);
			const int64_t ip1 = ip + 1 < n ? ip + 1 : ip;
			const float l = L[ip] + (L[ip1] - L[ip]) * frac;
			const float r = R[ip] + (R[ip1] - R[ip]) * frac;
			float g = v.release_gain;
			if (v.release_step > 0.0f) {
				v.release_gain -= v.release_step;
				if (v.release_gain <= 0.0f) {
					v.active = false;
					break;
				}
			}
			p_out[f * 2 + 0] += l * v.gain_l * g;
			p_out[f * 2 + 1] += r * v.gain_r * g;
			v.pos += v.step;
		}
		v.start_offset = 0;
		if (v.active) {
			++active;
		}
	}
	active_voice_count.store(active);
}

void EngineCore::render(float *p_out, int p_frames) {
	std::fill(p_out, p_out + (size_t)p_frames * 2, 0.0f);

	{
		std::unique_lock<std::mutex> lock(shared_mutex, std::try_to_lock);
		if (lock.owns_lock()) {
			if (pending_sequence) {
				retired_sequence = std::move(sequence);
				sequence = std::move(pending_sequence);
			}
			if (pending_samples) {
				retired_samples = std::move(samples);
				samples = std::move(pending_samples);
			}
			command_work.swap(pending_commands);
		}
	}
	apply_commands();

	if (playing.load() && sequence) {
		const Sequence &seq = *sequence;
		const double tpf = bpm.load() * ppq.load() / (60.0 * mix_rate.load());
		if (tpf != anchor_tpf) {
			// テンポ変更: 現在位置を基準点にして新しい tpf で数え直す
			reanchor(frame_pos, tick_at(frame_pos), tpf);
		}
		const int64_t block_begin = frame_pos;
		const int64_t block_end = frame_pos + p_frames;
		while (frame_pos < block_end) {
			const double now_tick = tick_at(frame_pos);
			const bool looping = seq.loop_enabled && seq.loop_end > seq.loop_start && now_tick < (double)seq.loop_end;
			const int64_t loop_end_frame = looping ? std::max(frame_pos + 1, frame_of((double)seq.loop_end)) : INT64_MAX;
			if (loop_end_frame <= block_end) {
				trigger_events(seq, frame_pos, loop_end_frame, block_begin);
				frame_pos = loop_end_frame;
				reanchor(frame_pos, (double)seq.loop_start, tpf);
			} else {
				trigger_events(seq, frame_pos, block_end, block_begin);
				frame_pos = block_end;
			}
		}
		position_tick.store(tick_at(frame_pos));
	}

	render_voices(p_out, p_frames);
}

} // namespace sfx
