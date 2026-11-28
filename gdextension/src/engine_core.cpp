#include "engine_core.h"

#include <algorithm>
#include <cmath>

#if defined(_M_X64) || defined(__x86_64__) || defined(__SSE__)
#include <xmmintrin.h>
#define SFX_HAS_SSE 1
#endif

namespace sfx {

EngineCore::EngineCore() {
	main_samples = std::make_shared<SampleTable>();
	main_sequence = std::make_shared<Sequence>();
	samples = main_samples;
	sequence = main_sequence;
	main_graph = std::make_shared<MixerGraph>();
	graph = main_graph;
	track_buf.assign((size_t)MAX_TRACKS * 2 * CHUNK, 0.0f);
	key_buf.assign((size_t)MAX_TRACKS * 2 * CHUNK, 0.0f);
	for (int t = 0; t < MAX_TRACKS; ++t) {
		key_l_ptr[t] = &key_buf[(size_t)t * 2 * CHUNK];
		key_r_ptr[t] = &key_buf[((size_t)t * 2 + 1) * CHUNK];
	}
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

void EngineCore::set_track_params(int p_track, float p_gain, float p_pan, bool p_muted) {
	if (p_track < 0 || p_track >= MAX_TRACKS) {
		return;
	}
	Track &t = tracks[p_track];
	t.gain.store(std::max(0.0f, p_gain));
	t.pan.store(std::clamp(p_pan, -1.0f, 1.0f));
	t.muted.store(p_muted);
}

void EngineCore::set_track_effects(int p_track, std::vector<EffectPtr> p_chain) {
	if (p_track < 0 || p_track >= MAX_TRACKS) {
		return;
	}
	p_chain.erase(std::remove(p_chain.begin(), p_chain.end(), nullptr), p_chain.end());
	if (p_chain.size() > (size_t)MAX_EFFECTS) {
		p_chain.resize(MAX_EFFECTS);
	}
	auto g = std::make_shared<MixerGraph>(*main_graph);
	g->chains[p_track] = std::move(p_chain);
	main_graph = g;
	std::lock_guard<std::mutex> lock(shared_mutex);
	retired_graph.reset();
	pending_graph = std::move(g);
}

void EngineCore::take_track_peak(int p_track, float &r_l, float &r_r) {
	if (p_track < 0 || p_track >= MAX_TRACKS) {
		r_l = r_r = 0.0f;
		return;
	}
	r_l = tracks[p_track].peak_l.exchange(0.0f);
	r_r = tracks[p_track].peak_r.exchange(0.0f);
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
	v.track = std::clamp(p_note.track, 0, MAX_TRACKS - 1);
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

void EngineCore::render_voices(int p_frames) {
	int active = 0;
	for (Voice &v : voices) {
		if (!v.active) {
			continue;
		}
		const SampleData &s = *v.sample;
		const int64_t n = s.frames();
		const float *L = s.left.data();
		const float *R = s.right.data();
		float *out_l = buf_l(v.track);
		float *out_r = buf_r(v.track);
		track_has_signal[v.track] = true;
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
			out_l[f] += l * v.gain_l * g;
			out_r[f] += r * v.gain_r * g;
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
#ifdef SFX_HAS_SSE
	// デノーマル（極小の浮動小数）で処理が重くならないよう、このスレッドだけ 0 に丸める
	const unsigned int old_csr = _mm_getcsr();
	_mm_setcsr(old_csr | 0x8040);
#endif
	for (int done = 0; done < p_frames; done += CHUNK) {
		render_chunk(p_out + (size_t)done * 2, std::min(CHUNK, p_frames - done));
	}
#ifdef SFX_HAS_SSE
	_mm_setcsr(old_csr);
#endif
}

void EngineCore::render_chunk(float *p_out, int p_frames) {
	std::fill(track_buf.begin(), track_buf.end(), 0.0f);
	std::fill(track_has_signal, track_has_signal + MAX_TRACKS, false);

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
			if (pending_graph) {
				retired_graph = std::move(graph);
				graph = std::move(pending_graph);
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

	render_voices(p_frames);
	mix_tracks(p_out, p_frames);
}

void EngineCore::mix_tracks(float *p_out, int p_frames) {
	std::copy(track_buf.begin(), track_buf.end(), key_buf.begin());
	ProcessContext ctx;
	ctx.rate = mix_rate.load();
	ctx.bpm = bpm.load();
	ctx.key_l = key_l_ptr;
	ctx.key_r = key_r_ptr;
	ctx.track_count = MAX_TRACKS;
	const MixerGraph &g = *graph;

	// インサート → マスターの順に処理する（マスターを最後に）
	for (int i = 1; i <= MAX_TRACKS; ++i) {
		const int t = i % MAX_TRACKS;
		Track &tr = tracks[t];
		float *L = buf_l(t);
		float *R = buf_r(t);
		const auto &chain = g.chains[t];
		const float gain = tr.muted.load() ? 0.0f : tr.gain.load();
		const float pan = tr.pan.load();
		const float tl = gain * std::min(1.0f, 1.0f - pan);
		const float trr = gain * std::min(1.0f, 1.0f + pan);
		if (tr.cur_l < 0.0f) {
			tr.cur_l = tl;
			tr.cur_r = trr;
		}
		if (t != 0 && chain.empty() && !track_has_signal[t]) {
			tr.cur_l = tl;
			tr.cur_r = trr;
			continue;
		}
		for (const EffectPtr &fx : chain) {
			if (fx->is_enabled()) {
				fx->process(L, R, p_frames, ctx);
			}
		}
		// 倍率はブロック内で直線的に変える（フェーダーを動かしたときのクリック防止）
		const float dl = (tl - tr.cur_l) / (float)p_frames;
		const float dr = (trr - tr.cur_r) / (float)p_frames;
		float pk_l = 0.0f, pk_r = 0.0f;
		for (int f = 0; f < p_frames; ++f) {
			tr.cur_l += dl;
			tr.cur_r += dr;
			L[f] *= tr.cur_l;
			R[f] *= tr.cur_r;
			pk_l = std::max(pk_l, std::fabs(L[f]));
			pk_r = std::max(pk_r, std::fabs(R[f]));
		}
		tr.cur_l = tl;
		tr.cur_r = trr;
		if (pk_l > tr.peak_l.load(std::memory_order_relaxed)) {
			tr.peak_l.store(pk_l, std::memory_order_relaxed);
		}
		if (pk_r > tr.peak_r.load(std::memory_order_relaxed)) {
			tr.peak_r.store(pk_r, std::memory_order_relaxed);
		}
		if (t != 0) {
			float *ML = buf_l(0);
			float *MR = buf_r(0);
			for (int f = 0; f < p_frames; ++f) {
				ML[f] += L[f];
				MR[f] += R[f];
			}
		}
	}

	const float *ML = buf_l(0);
	const float *MR = buf_r(0);
	for (int f = 0; f < p_frames; ++f) {
		p_out[f * 2 + 0] = ML[f];
		p_out[f * 2 + 1] = MR[f];
	}
}

} // namespace sfx
