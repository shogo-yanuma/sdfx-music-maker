#include "engine_core.h"

#include <algorithm>
#include <cmath>

#if defined(_M_X64) || defined(__x86_64__) || defined(__SSE__)
#include <xmmintrin.h>
#define SFX_HAS_SSE 1
#elif (defined(__aarch64__) || defined(__arm64__)) && !defined(_MSC_VER)
#include <cstdint>
#define SFX_HAS_ARM64_FPCR 1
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
	std::fill(chan_gain, chan_gain + MAX_CHANNEL_SLOTS, 1.0f);
	std::fill(chan_bend, chan_bend + MAX_CHANNEL_SLOTS, 0.0f);
	pending_commands.reserve(256);
	command_work.reserve(256);
}

// ------------------------------------------------------------
// メインスレッド側
// ------------------------------------------------------------

void EngineCore::set_synth(int32_t p_id, SynthPtr p_synth) {
	auto table = std::make_shared<SampleTable>(*main_samples);
	if (p_synth) {
		(*table)[p_id] = Instrument{ nullptr, std::move(p_synth), nullptr };
	} else {
		table->erase(p_id);
		main_arps.erase(p_id); // 外した楽器の設定は残さない（同じ id を別の楽器が使うことがある）
	}
	publish_samples(table);
}

void EngineCore::set_multi(int32_t p_id, MultiPtr p_multi) {
	auto table = std::make_shared<SampleTable>(*main_samples);
	if (p_multi) {
		(*table)[p_id] = Instrument{ nullptr, nullptr, std::move(p_multi) };
	} else {
		table->erase(p_id);
		main_arps.erase(p_id); // 外した楽器の設定は残さない（同じ id を別の楽器が使うことがある）
	}
	publish_samples(table);
}

void EngineCore::set_sample(int32_t p_id, SamplePtr p_sample) {
	auto table = std::make_shared<SampleTable>(*main_samples);
	if (p_sample) {
		(*table)[p_id] = Instrument{ std::move(p_sample), nullptr, nullptr };
	} else {
		table->erase(p_id);
		main_arps.erase(p_id); // 外した楽器の設定は残さない（同じ id を別の楽器が使うことがある）
	}
	publish_samples(table);
}

void EngineCore::set_arp(int32_t p_id, const ArpSettings &p_arp) {
	main_arps[p_id] = p_arp;
	publish_samples(std::make_shared<SampleTable>(*main_samples));
}

// アルペジエーターの設定を楽器に写してから、オーディオスレッドへ渡す
void EngineCore::publish_samples(std::shared_ptr<SampleTable> p_table) {
	for (auto &kv : *p_table) {
		auto a = main_arps.find(kv.first);
		kv.second.arp = a != main_arps.end() ? a->second : ArpSettings();
	}
	main_samples = p_table;
	std::lock_guard<std::mutex> lock(shared_mutex);
	retired_samples.reset();
	pending_samples = p_table;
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

void EngineCore::set_loop(int64_t p_start, int64_t p_end, bool p_enabled, bool p_cut) {
	auto seq = std::make_shared<Sequence>(*main_sequence);
	seq->loop_start = p_start;
	seq->loop_end = p_end;
	seq->loop_enabled = p_enabled;
	seq->cut_at_loop = p_cut;
	publish_sequence(seq);
}

void EngineCore::set_tempo_map(std::vector<TempoPoint> p_points) {
	p_points.erase(std::remove_if(p_points.begin(), p_points.end(),
						   [](const TempoPoint &t) { return t.tick <= 0 || t.bpm <= 1.0; }),
			p_points.end());
	std::stable_sort(p_points.begin(), p_points.end(),
			[](const TempoPoint &a, const TempoPoint &b) { return a.tick < b.tick; });
	auto seq = std::make_shared<Sequence>(*main_sequence);
	seq->tempos = std::move(p_points);
	publish_sequence(seq);
}

double EngineCore::bpm_at(const Sequence &p_seq, double p_tick) const {
	double b = bpm.load();
	for (const TempoPoint &t : p_seq.tempos) {
		if ((double)t.tick > p_tick) {
			break;
		}
		b = t.bpm;
	}
	return b;
}

const TempoPoint *EngineCore::next_tempo(const Sequence &p_seq, double p_tick) {
	for (const TempoPoint &t : p_seq.tempos) {
		if ((double)t.tick > p_tick) {
			return &t;
		}
	}
	return nullptr;
}

double EngineCore::frames_between(const Sequence &p_seq, double p_from, double p_to) const {
	double frames = 0.0;
	double t = p_from;
	double b = bpm_at(p_seq, t);
	while (t < p_to) {
		const TempoPoint *n = next_tempo(p_seq, t);
		const double seg_end = n ? std::min(p_to, (double)n->tick) : p_to;
		frames += (seg_end - t) / tpf_of(b);
		t = seg_end;
		if (n) {
			b = n->bpm;
		}
	}
	return frames;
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

void EngineCore::set_automation(std::vector<AutoLane> p_lanes, std::unordered_map<int32_t, int> p_slots) {
	auto seq = std::make_shared<Sequence>(*main_sequence);
	seq->lanes = std::move(p_lanes);
	seq->channel_slots = std::move(p_slots);
	publish_sequence(seq);
}

float AutoLane::eval(double p_tick) const {
	if (ticks.empty()) {
		return 0.0f;
	}
	if (p_tick <= ticks.front()) {
		return values.front();
	}
	if (p_tick >= ticks.back()) {
		return values.back();
	}
	const size_t i = (size_t)(std::upper_bound(ticks.begin(), ticks.end(), p_tick) - ticks.begin());
	const double t0 = ticks[i - 1], t1 = ticks[i];
	const float f = t1 > t0 ? (float)((p_tick - t0) / (t1 - t0)) : 1.0f;
	return values[i - 1] + (values[i] - values[i - 1]) * f;
}

float AutoLane::to_real(float p_norm) const {
	const float n = std::clamp(p_norm, 0.0f, 1.0f);
	switch (map) {
		case LOG:
			return min > 0.0f ? min * std::pow(max / min, n) : min + (max - min) * n;
		case GAIN:
			return max * n * n * n;
		default:
			return min + (max - min) * n;
	}
}

void EngineCore::apply_automation(const Sequence &p_seq, double p_tick) {
	for (const AutoLane &l : p_seq.lanes) {
		const float v = l.to_real(l.eval(p_tick));
		switch (l.target) {
			case AutoLane::TRACK_GAIN:
				if (l.index >= 0 && l.index < MAX_TRACKS) {
					tracks[l.index].gain.store(std::max(0.0f, v));
				}
				break;
			case AutoLane::TRACK_PAN:
				if (l.index >= 0 && l.index < MAX_TRACKS) {
					tracks[l.index].pan.store(std::clamp(v, -1.0f, 1.0f));
				}
				break;
			case AutoLane::EFFECT_PARAM:
				if (l.fx) {
					l.fx->set_param(l.param, v);
				}
				break;
			case AutoLane::SYNTH_PARAM:
				if (l.synth) {
					l.synth->set_param(l.param, v);
				}
				break;
			case AutoLane::CHANNEL_VOLUME:
				if (l.index >= 0 && l.index < MAX_CHANNEL_SLOTS) {
					chan_gain[l.index] = std::max(0.0f, v);
					chan_dirty = true;
				}
				break;
			case AutoLane::CHANNEL_PITCH:
				if (l.index >= 0 && l.index < MAX_CHANNEL_SLOTS) {
					chan_bend[l.index] = v;
					chan_dirty = true;
				}
				break;
		}
	}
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
				arp_clear();
				fade_out_all();
				break;
			case CommandType::SEEK:
				// 負の位置はカウントイン（その間はシーケンスに何も無く、メトロノームだけ鳴る）
				reanchor(frame_pos, cmd.tick, sequence ? tpf_of(bpm_at(*sequence, cmd.tick)) : tpf);
				position_tick.store(anchor_tick);
				arp_clear();
				break;
			case CommandType::PREVIEW:
				trigger(cmd.note, 0, tpf);
				break;
			case CommandType::NOTE_OFF:
				arp_release(cmd.note.channel, cmd.note.key);
				for (Voice &v : voices) {
					if (v.active && v.held_key == cmd.note.key && v.channel == cmd.note.channel) {
						// held_key はシンセとワンショットでないサンプルにだけ付く。ゲートを 0 にしてリリースへ
						v.held_key = -1;
						v.gate_remaining = 0;
						v.gate_from = 0;
					}
				}
				break;
			case CommandType::ALL_NOTES_OFF:
				arp_clear();
				fade_out_all();
				break;
		}
	}
	command_work.clear();
}

// 鳴っている音を、まだ消え始めていなければ RELEASE_SEC で消す（停止・全音停止。クリックを出さない）
void EngineCore::fade_out_all() {
	const float step = quick_release_step();
	for (Voice &v : voices) {
		if (v.active && v.release_step <= 0.0f) {
			v.release_step = step;
		}
	}
}

void EngineCore::trigger(const NoteEvent &p_note, int p_offset, double p_ticks_per_frame) {
	auto it = samples->find(p_note.sample_id);
	if (it == samples->end()) {
		return;
	}
	const Instrument &inst = it->second;
	if (inst.arp.on && !arp_bypass) {
		arp_add(p_note, inst.arp, p_offset, p_ticks_per_frame);
		return;
	}
	if (inst.synth) {
		trigger_synth(p_note, inst.synth, p_offset, p_ticks_per_frame);
		return;
	}
	if (inst.multi) {
		trigger_multi(p_note, *inst.multi, p_offset, p_ticks_per_frame);
		return;
	}
	if (!inst.sample) {
		return;
	}
	SampleZone z;
	z.sample = inst.sample;
	z.keycenter = inst.sample->root_key;
	z.tune = inst.sample->tune;
	z.one_shot = inst.sample->one_shot;
	z.release_sec = inst.sample->release_sec;
	trigger_sample(p_note, z, p_offset, p_ticks_per_frame);
}

void EngineCore::trigger_multi(const NoteEvent &p_note, const MultiSampleData &p_multi, int p_offset, double p_ticks_per_frame) {
	const float lv = p_note.layer_velocity >= 0.0f ? p_note.layer_velocity : p_note.velocity;
	const int vel = std::clamp((int)std::lround(lv * 127.0f), 1, 127);
	uint32_t &counter = rr_counter[(uint32_t)p_note.sample_id & 255u];
	rand_state = rand_state * 1664525u + 1013904223u;
	const float rnd = (float)(rand_state >> 8) / 16777216.0f;
	int played = 0;
	excl_serial_limit = voice_serial;
	for (const SampleZone &z : p_multi.zones) {
		if (p_note.key < z.lokey || p_note.key > z.hikey || vel < z.lovel || vel > z.hivel) {
			continue;
		}
		if (z.seq_length > 1 && (int)(counter % (uint32_t)z.seq_length) + 1 != z.seq_position) {
			continue;
		}
		if (rnd < z.lorand || rnd >= z.hirand) {
			continue;
		}
		trigger_sample(p_note, z, p_offset, p_ticks_per_frame);
		if (++played >= 6) {
			break; // 重なった区画は 6 つまで（SFZ の重ね鳴らし・SF2 のステレオの組）
		}
	}
	++counter;
}

void EngineCore::trigger_sample(const NoteEvent &p_note, const SampleZone &p_zone, int p_offset, double p_ticks_per_frame) {
	const SamplePtr &smp = p_zone.sample;
	if (!smp || smp->frames() == 0) {
		return;
	}
	const bool p_one_shot = p_zone.one_shot;
	const double rate = mix_rate.load();
	if (p_zone.exclusive != 0) {
		// 同じ楽器の同じ組の音（オープンハイハットなど）を素早く止める
		const float cut = quick_release_step();
		for (Voice &o : voices) {
			if (o.active && o.exclusive == p_zone.exclusive && o.inst_id == p_note.sample_id && o.channel == p_note.channel
					&& o.serial <= excl_serial_limit && o.release_step <= 0.0f) {
				o.release_step = cut;
			}
		}
	}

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
	v.synth.reset();
	v.slot = find_slot(p_note.channel);
	v.pos = 0.0;
	v.reverse = p_note.reverse;
	v.step = smp->rate / rate * std::pow(2.0, ((p_note.key - p_zone.keycenter) * (double)p_zone.scale + p_zone.tune) / 12.0);
	// velocity にはチャンネル音量も掛けて渡されるので、1 を超えてもよい
	const float vel = std::clamp(p_note.velocity, 0.0f, 4.0f) * p_zone.gain;
	const float pan = std::clamp(p_note.pan + p_zone.pan, -1.0f, 1.0f);
	v.gain_l = vel * std::min(1.0f, 1.0f - pan);
	v.gain_r = vel * std::min(1.0f, 1.0f + pan);
	v.start_offset = p_offset;
	if (p_one_shot || p_note.held) {
		v.gate_remaining = -1;
	} else if (p_note.length <= 0) {
		// 長さ 0（試聴など）。ループやサステインのある音は 0.3 秒で離す（そうでなければ最後まで）
		v.gate_remaining = (p_zone.env || p_zone.loop_mode != SampleZone::LOOP_NONE) ? (int64_t)(0.3 * rate) : -1;
	} else {
		v.gate_remaining = std::max<int64_t>(1, (int64_t)std::llround(p_note.length / p_ticks_per_frame));
	}
	v.release_gain = 1.0f;
	v.release_step = 0.0f;
	v.release_rate = (float)(1.0 / (std::max(RELEASE_SEC, p_zone.release_sec) * rate));
	v.serial = ++voice_serial;
	v.channel = p_note.channel;
	v.track = std::clamp(p_note.track, 0, MAX_TRACKS - 1);
	v.held_key = (p_note.held && !p_one_shot) ? p_note.key : -1;
	v.inst_id = p_note.sample_id;
	v.exclusive = p_zone.exclusive;
	v.released = false;
	const int64_t n = smp->frames();
	const bool loop_ok = !p_note.reverse && p_zone.loop_end > p_zone.loop_start + 1 && p_zone.loop_end <= n && p_zone.loop_start >= 0;
	v.loop_mode = loop_ok ? p_zone.loop_mode : SampleZone::LOOP_NONE;
	v.loop_start = (double)p_zone.loop_start;
	v.loop_end = (double)p_zone.loop_end;
	v.env_on = p_zone.env;
	if (v.env_on) {
		// SF2 の音量のエンベロープ。アタックは倍率で直線、ディケイ・リリースは dB で直線（100 dB 下がるまでの時間）
		v.env_count = (int64_t)(p_zone.env_delay * rate);
		v.env_stage = v.env_count > 0 ? ENV_DELAY : ENV_ATTACK;
		v.env_amp = 0.0f;
		const double att = p_zone.env_attack * rate;
		v.env_attack_step = att >= 1.0 ? (float)(1.0 / att) : 1.0f;
		v.env_hold_frames = (int64_t)(p_zone.env_hold * rate);
		const double dec = std::max(1.0, p_zone.env_decay * rate);
		v.env_decay_mul = (float)std::pow(10.0, -5.0 / dec);
		const double rel = std::max(RELEASE_SEC, p_zone.release_sec) * rate;
		v.env_release_mul = (float)std::pow(10.0, -5.0 / rel);
		v.env_sustain = std::clamp(p_zone.env_sustain, 0.0f, 1.0f);
	}
}

float EngineCore::env_next(Voice &v) {
	switch (v.env_stage) {
		case ENV_DELAY:
			if (--v.env_count <= 0) {
				v.env_stage = ENV_ATTACK;
			}
			return 0.0f;
		case ENV_ATTACK:
			v.env_amp += v.env_attack_step;
			if (v.env_amp >= 1.0f) {
				v.env_amp = 1.0f;
				v.env_count = v.env_hold_frames;
				v.env_stage = v.env_count > 0 ? ENV_HOLD : ENV_DECAY;
			}
			return v.env_amp;
		case ENV_HOLD:
			if (--v.env_count <= 0) {
				v.env_stage = ENV_DECAY;
			}
			return 1.0f;
		case ENV_DECAY:
			v.env_amp *= v.env_decay_mul;
			if (v.env_amp <= v.env_sustain) {
				v.env_amp = v.env_sustain;
				v.env_stage = ENV_SUSTAIN;
				if (v.env_amp < 1e-4f) {
					v.active = false; // 鳴り終わった（サステインが無音）
				}
			}
			return v.env_amp;
		case ENV_SUSTAIN:
			return v.env_amp;
		default: // ENV_RELEASE
			v.env_amp *= v.env_release_mul;
			if (v.env_amp < 1e-4f) {
				v.active = false;
			}
			return v.env_amp;
	}
}

EngineCore::Voice *EngineCore::alloc_voice() {
	Voice *oldest = &voices[0];
	for (Voice &v : voices) {
		if (!v.active) {
			return &v;
		}
		if (v.serial < oldest->serial) {
			oldest = &v;
		}
	}
	return oldest;
}

void EngineCore::trigger_synth(const NoteEvent &p_note, const SynthPtr &p_synth, int p_offset, double p_ticks_per_frame) {
	const double rate = mix_rate.load();
	const bool mono = p_synth->get(SP_MONO) >= 0.5f;
	// ゲート長。長さ 0（試聴など）は 0.3 秒
	const int64_t gate = p_note.held ? -1
			: p_note.length > 0
			? std::max<int64_t>(1, (int64_t)std::llround(p_note.length / p_ticks_per_frame))
			: (int64_t)(0.3 * rate);
	const float vel = std::clamp(p_note.velocity, 0.0f, 4.0f);
	const float pan = std::clamp(p_note.pan, -1.0f, 1.0f);

	Voice *target = nullptr;
	bool legato = false;
	if (mono) {
		// 同じチャンネルで鳴っている声があれば、それを引き継ぐ（グライド・レガート）
		for (Voice &v : voices) {
			if (v.active && v.synth == p_synth && v.channel == p_note.channel && v.release_step <= 0.0f) {
				if (!target || v.serial > target->serial) {
					target = &v;
				}
			}
		}
		if (target) {
			legato = !target->sv.is_released() && !target->sv.is_finished();
			// ほかに同じチャンネルの声が残っていれば離す
			for (Voice &v : voices) {
				if (&v != target && v.active && v.synth == p_synth && v.channel == p_note.channel) {
					v.sv.note_off();
					v.gate_remaining = -1;
				}
			}
		}
	}
	const bool continuing = target != nullptr;
	if (!target) {
		target = alloc_voice();
	}
	Voice &v = *target;
	if (!continuing) {
		v.sample.reset();
		v.synth = p_synth;
		v.sv = SynthVoice();
		v.release_gain = 1.0f;
		v.release_step = 0.0f;
		v.start_offset = p_offset;
	}
	v.active = true;
	v.gain_l = vel * std::min(1.0f, 1.0f - pan);
	v.gain_r = vel * std::min(1.0f, 1.0f + pan);
	v.note_on_offset = p_offset;
	v.pending_key = p_note.key;
	v.pending_legato = legato;
	v.pending_note_on = true;
	v.gate_remaining = gate;
	v.gate_from = p_offset;
	v.serial = ++voice_serial;
	v.channel = p_note.channel;
	v.track = std::clamp(p_note.track, 0, MAX_TRACKS - 1);
	synth_seed = synth_seed * 1664525u + 1013904223u;
	v.seed = synth_seed;
	v.slot = find_slot(p_note.channel);
	v.held_key = p_note.held ? p_note.key : -1;
}

void EngineCore::render_synth_voice(Voice &v, int p_frames) {
	SynthPatch &patch = *v.synth;
	std::fill(synth_tmp_l, synth_tmp_l + p_frames, 0.0f);
	std::fill(synth_tmp_r, synth_tmp_r + p_frames, 0.0f);
	int from = v.start_offset;
	if (v.pending_note_on) {
		// 引き継いだ声は、新しいノートの位置までは前の音程のまま鳴らす
		if (v.note_on_offset > from && !v.sv.is_finished()) {
			v.sv.render(patch, synth_tmp_l, synth_tmp_r, from, v.note_on_offset, v.gain_l * v.chan_gain, v.gain_r * v.chan_gain, synth_ctx);
		}
		from = std::max(from, v.note_on_offset);
		v.sv.note_on(patch, v.pending_key, synth_ctx.rate, v.seed, v.pending_legato);
		v.pending_note_on = false;
	}
	// ゲートが切れる位置で note_off する
	int to_gate = p_frames;
	if (v.gate_remaining >= 0) {
		const int64_t gate_end = (int64_t)std::max(from, v.gate_from) + v.gate_remaining;
		if (gate_end < p_frames) {
			to_gate = (int)std::max<int64_t>(from, gate_end);
		}
	}
	v.sv.render(patch, synth_tmp_l, synth_tmp_r, from, to_gate, v.gain_l * v.chan_gain, v.gain_r * v.chan_gain, synth_ctx);
	if (to_gate < p_frames) {
		v.sv.note_off();
		v.gate_remaining = -1;
		v.sv.render(patch, synth_tmp_l, synth_tmp_r, to_gate, p_frames, v.gain_l * v.chan_gain, v.gain_r * v.chan_gain, synth_ctx);
	} else if (v.gate_remaining >= 0) {
		v.gate_remaining = std::max<int64_t>(0, v.gate_remaining - ((int64_t)p_frames - std::max(from, v.gate_from)));
	}
	v.gate_from = 0;

	float *out_l = buf_l(v.track);
	float *out_r = buf_r(v.track);
	const float cut_rate = quick_release_step();
	for (int f = v.start_offset; f < p_frames; ++f) {
		if (v.cut_at >= 0 && f >= v.cut_at && v.release_step <= 0.0f) {
			v.release_step = cut_rate;
		}
		const float g = v.release_gain;
		if (v.release_step > 0.0f) {
			v.release_gain -= v.release_step;
			if (v.release_gain <= 0.0f) {
				v.active = false;
				break;
			}
		}
		out_l[f] += synth_tmp_l[f] * g;
		out_r[f] += synth_tmp_r[f] * g;
	}
	if (v.sv.is_finished()) {
		v.active = false;
	}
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
		double tpf = anchor_tpf;
		if (!p_seq.tempos.empty() && it->length > 0) {
			// 途中でテンポが変わるノートは、変わった後のテンポで長さを数える
			const TempoPoint *n = next_tempo(p_seq, (double)it->tick);
			if (n && (double)n->tick < (double)(it->tick + it->length)) {
				const double fr = frames_between(p_seq, (double)it->tick, (double)(it->tick + it->length));
				if (fr > 0.0) {
					tpf = (double)it->length / fr;
				}
			}
		}
		trigger(*it, (int)(f - p_block_begin), tpf);
	}
}

void EngineCore::render_voices(int p_frames) {
	int active = 0;
	for (Voice &v : voices) {
		if (!v.active) {
			continue;
		}
		const float cg = v.slot >= 0 ? chan_gain[v.slot] : 1.0f;
		const double bend = v.slot >= 0 ? (double)chan_bend[v.slot] : 0.0;
		if (v.synth) {
			track_has_signal[v.track] = true;
			v.sv.set_bend(bend);
			v.chan_gain = cg;
			render_synth_voice(v, p_frames);
			v.start_offset = 0;
			v.cut_at = -1;
			if (v.active) {
				++active;
			}
			continue;
		}
		const SampleData &s = *v.sample;
		const int64_t n = s.frames();
		const float *L = s.left.data();
		const float *R = s.right.empty() ? L : s.right.data();
		float *out_l = buf_l(v.track);
		float *out_r = buf_r(v.track);
		track_has_signal[v.track] = true;
		const double step = bend != 0.0 ? v.step * std::pow(2.0, bend / 12.0) : v.step;
		const float gl = v.gain_l * cg;
		const float gr = v.gain_r * cg;
		const float cut_rate = quick_release_step();
		for (int f = v.start_offset; f < p_frames; ++f) {
			if (v.cut_at >= 0 && f >= v.cut_at && v.release_step <= 0.0f) {
				v.release_step = cut_rate;
			}
			if (v.gate_remaining == 0 && !v.released) {
				v.released = true;
				if (v.env_on) {
					v.env_stage = ENV_RELEASE;
				} else if (v.release_step <= 0.0f) {
					v.release_step = v.release_rate;
				}
			}
			if (v.gate_remaining > 0) {
				--v.gate_remaining;
			}
			const int64_t ip = (int64_t)v.pos;
			if (ip >= n) {
				v.active = false;
				break;
			}
			const bool looping = v.loop_mode == SampleZone::LOOP_ON || (v.loop_mode == SampleZone::LOOP_UNTIL_RELEASE && !v.released);
			const float frac = (float)(v.pos - (double)ip);
			// 逆再生は後ろから読む（pos は進む方向のまま、読む位置だけ反転）
			const int64_t a = v.reverse ? n - 1 - ip : ip;
			int64_t b = v.reverse ? (a > 0 ? a - 1 : a) : (ip + 1 < n ? ip + 1 : ip);
			if (looping && ip + 1 >= (int64_t)v.loop_end) {
				b = (int64_t)v.loop_start; // ループの継ぎ目は先頭とつないで補間する
			}
			const float l = L[a] + (L[b] - L[a]) * frac;
			const float r = R[a] + (R[b] - R[a]) * frac;
			float g = v.release_gain;
			if (v.env_on) {
				g *= env_next(v);
				if (!v.active) {
					break;
				}
			}
			if (v.release_step > 0.0f) {
				v.release_gain -= v.release_step;
				if (v.release_gain <= 0.0f) {
					v.active = false;
					break;
				}
			}
			out_l[f] += l * gl * g;
			out_r[f] += r * gr * g;
			v.pos += step;
			if (looping && v.pos >= v.loop_end) {
				v.pos -= v.loop_end - v.loop_start;
			}
		}
		v.start_offset = 0;
		v.cut_at = -1;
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
#elif defined(SFX_HAS_ARM64_FPCR)
	// Apple Silicon など: FPCR の FZ ビット（24）で同じくデノーマルを 0 に丸める
	uint64_t old_fpcr;
	__asm__ __volatile__("mrs %0, fpcr" : "=r"(old_fpcr));
	__asm__ __volatile__("msr fpcr, %0" : : "r"(old_fpcr | (uint64_t(1) << 24)));
#endif
	for (int done = 0; done < p_frames; done += CHUNK) {
		render_chunk(p_out + (size_t)done * 2, std::min(CHUNK, p_frames - done));
	}
#ifdef SFX_HAS_SSE
	_mm_setcsr(old_csr);
#elif defined(SFX_HAS_ARM64_FPCR)
	__asm__ __volatile__("msr fpcr, %0" : : "r"(old_fpcr));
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

	cur_bpm = bpm.load();
	if (playing.load() && sequence) {
		cur_bpm = bpm_at(*sequence, tick_at(frame_pos));
		const double tpf = tpf_of(cur_bpm);
		if (tpf != anchor_tpf) {
			// テンポ変更（ツールバーの BPM）: 現在位置を基準点にして新しい tpf で数え直す
			reanchor(frame_pos, tick_at(frame_pos), tpf);
		}
	}

	synth_ctx.rate = mix_rate.load();
	synth_ctx.bpm = cur_bpm;
	synth_ctx.ppq = ppq.load();
	synth_ctx.playing = playing.load();
	synth_ctx.free_beats = free_beats;
	free_beats += (double)p_frames * synth_ctx.bpm / 60.0 / synth_ctx.rate;
	synth_ctx.block_tick = tick_at(frame_pos);
	synth_ctx.ticks_per_frame = anchor_tpf;

	if (playing.load() && sequence && !sequence->lanes.empty()) {
		apply_automation(*sequence, tick_at(frame_pos));
	} else if (chan_dirty) {
		std::fill(chan_gain, chan_gain + MAX_CHANNEL_SLOTS, 1.0f);
		std::fill(chan_bend, chan_bend + MAX_CHANNEL_SLOTS, 0.0f);
		chan_dirty = false;
	}

	if (playing.load() && sequence) {
		const Sequence &seq = *sequence;
		const int64_t block_begin = frame_pos;
		const int64_t block_end = frame_pos + p_frames;
		click_count = 0;
		while (frame_pos < block_end) {
			const double now_tick = tick_at(frame_pos);
			const bool looping = seq.loop_enabled && seq.loop_end > seq.loop_start && now_tick < (double)seq.loop_end;
			const int64_t loop_end_frame = looping ? std::max(frame_pos + 1, frame_of((double)seq.loop_end)) : INT64_MAX;
			// 曲の途中のテンポの切り替え: その位置で区切り、新しいテンポで数え直す
			const TempoPoint *next = next_tempo(seq, now_tick);
			if (next && (!looping || next->tick < seq.loop_end)) {
				const int64_t tf = frame_of((double)next->tick);
				if (tf <= frame_pos) {
					reanchor(frame_pos, (double)next->tick, tpf_of(next->bpm));
					continue;
				}
				if (tf < block_end && tf < loop_end_frame) {
					schedule_clicks(frame_pos, tf, block_begin);
					trigger_events(seq, frame_pos, tf, block_begin);
					arp_advance(frame_pos, tf, block_begin);
					frame_pos = tf;
					reanchor(frame_pos, (double)next->tick, tpf_of(next->bpm));
					continue;
				}
			}
			if (loop_end_frame <= block_end) {
				schedule_clicks(frame_pos, loop_end_frame, block_begin);
				trigger_events(seq, frame_pos, loop_end_frame, block_begin);
				arp_advance(frame_pos, loop_end_frame, block_begin);
				if (seq.cut_at_loop) {
					// ここまでに鳴っている音を、ループの切れ目から素早く消す（鍵盤で押さえている音は除く）
					const int at = (int)(loop_end_frame - block_begin);
					for (Voice &v : voices) {
						if (v.active && v.held_key < 0 && v.release_step <= 0.0f) {
							v.cut_at = at;
						}
					}
				}
				frame_pos = loop_end_frame;
				reanchor(frame_pos, (double)seq.loop_start, tpf_of(bpm_at(seq, (double)seq.loop_start)));
			} else {
				schedule_clicks(frame_pos, block_end, block_begin);
				trigger_events(seq, frame_pos, block_end, block_begin);
				arp_advance(frame_pos, block_end, block_begin);
				frame_pos = block_end;
			}
		}
		position_tick.store(tick_at(frame_pos));
	} else {
		arp_advance(0, p_frames, 0); // 止まっているとき（鍵盤の演奏・試聴）は、自分で刻む
	}

	render_voices(p_frames);
	arp_clock += p_frames;
	mix_tracks(p_out, p_frames);
	render_clicks(p_out, p_frames);
}

void EngineCore::schedule_clicks(int64_t p_seg_begin, int64_t p_seg_end, int64_t p_block_begin) {
	const bool on = metronome_on.load();
	const double tpb = (double)ticks_per_beat.load();
	const int bpb = beats_per_bar.load();
	const double t0 = tick_at(p_seg_begin);
	const double t1 = tick_at(p_seg_end);
	for (double b = std::ceil(t0 / tpb - 1e-9) * tpb; b < t1 - 1e-9; b += tpb) {
		if (!on && b >= 0.0) {
			break; // オフのときはカウントイン（負の位置）だけ
		}
		if (click_count >= MAX_CLICKS) {
			break;
		}
		const int64_t f = std::clamp<int64_t>(frame_of(b), p_seg_begin, p_seg_end - 1);
		const int64_t beat_index = (int64_t)std::llround(b / tpb);
		click_starts[click_count] = (int)(f - p_block_begin);
		click_accent[click_count] = ((beat_index % bpb) + bpb) % bpb == 0;
		++click_count;
	}
}

void EngineCore::render_clicks(float *p_out, int p_frames) {
	if (click_count == 0 && click_remaining <= 0) {
		return;
	}
	const double rate = mix_rate.load();
	const float vol = metronome_volume.load();
	int next = 0;
	for (int i = 0; i < p_frames; ++i) {
		while (next < click_count && click_starts[next] <= i) {
			// 小節の頭は高い音
			click_freq = click_accent[next] ? 1760.0 : 1100.0;
			click_len = (int)(0.035 * rate);
			click_remaining = click_len;
			click_phase = 0.0;
			++next;
		}
		if (click_remaining > 0) {
			const float env = (float)click_remaining / (float)click_len;
			const float s = vol * env * env * (float)std::sin(click_phase);
			click_phase += 2.0 * 3.14159265358979 * click_freq / rate;
			--click_remaining;
			p_out[i * 2] += s;
			p_out[i * 2 + 1] += s;
		}
	}
	click_count = 0;
}

void EngineCore::mix_tracks(float *p_out, int p_frames) {
	std::copy(track_buf.begin(), track_buf.end(), key_buf.begin());
	ProcessContext ctx;
	ctx.rate = mix_rate.load();
	ctx.bpm = cur_bpm;
	ctx.playing = playing.load();
	ctx.tick = synth_ctx.block_tick; // ブロックの先頭の位置
	ctx.ticks_per_frame = anchor_tpf;
	ctx.ppq = ppq.load();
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

// ------------------------------------------------------------
// アルペジエーター
// ------------------------------------------------------------

void EngineCore::arp_clear() {
	for (ArpState &a : arps) {
		a.count = 0;
	}
}

void EngineCore::arp_add(const NoteEvent &p_note, const ArpSettings &p_arp, int p_offset, double p_ticks_per_frame) {
	ArpState *st = nullptr;
	for (ArpState &a : arps) {
		if (a.id == p_note.sample_id) {
			st = &a;
			break;
		}
	}
	if (!st) {
		for (ArpState &a : arps) {
			if (a.count == 0) {
				st = &a;
				st->id = p_note.sample_id;
				break;
			}
		}
	}
	if (!st) {
		return; // 同時に使えるアルペジエーターの数を超えた
	}
	const int64_t start = arp_clock + p_offset;
	bool idle = true; // 押さえている音が無かった: 止まっているときは、ここから刻み始める
	for (int i = 0; i < st->count; ++i) {
		if (st->notes[i].end > start) {
			idle = false;
		}
	}
	if (idle) {
		st->count = 0;
		st->step = 0;
		st->next_free = start;
	}
	int64_t end = INT64_MAX;
	if (!p_note.held) {
		const double tpf = p_ticks_per_frame > 0.0 ? p_ticks_per_frame : free_tpf();
		end = start + std::max<int64_t>(1, p_note.length > 0 ? (int64_t)std::llround((double)p_note.length / tpf) : (int64_t)(0.3 * mix_rate.load()));
	}
	ArpNote *slot = nullptr;
	for (int i = 0; i < st->count; ++i) {
		if (st->notes[i].note.key == p_note.key) {
			slot = &st->notes[i]; // 同じ音をもう一度: 押さえ直したことにする
		}
	}
	if (!slot) {
		if (st->count >= MAX_ARP_NOTES) {
			return;
		}
		slot = &st->notes[st->count++];
	}
	slot->note = p_note;
	slot->start = start;
	slot->end = end;
	slot->order = ++st->order;
	(void)p_arp;
}

void EngineCore::arp_release(int32_t p_channel, int p_key) {
	for (ArpState &a : arps) {
		for (int i = 0; i < a.count; ++i) {
			if (a.notes[i].note.channel == p_channel && a.notes[i].note.key == p_key && a.notes[i].end == INT64_MAX) {
				a.notes[i].end = arp_clock;
			}
		}
	}
}

// [p_seg_begin, p_seg_end)（p_block_begin からのフレーム）にある刻みの位置で音を出す。
// 再生中は曲の拍にそろえ、止まっているときは押さえた所から数える
void EngineCore::arp_advance(int64_t p_seg_begin, int64_t p_seg_end, int64_t p_block_begin) {
	const bool synced = playing.load();
	for (ArpState &st : arps) {
		if (st.count == 0) {
			continue;
		}
		auto it = samples->find(st.id);
		if (it == samples->end() || !it->second.arp.on) {
			st.count = 0;
			continue;
		}
		const ArpSettings &arp = it->second.arp;
		const double step_ticks = std::max(1.0, arp.beats * (double)ppq.load());
		if (synced) {
			const double t0 = tick_at(p_seg_begin) - 0.5 * anchor_tpf;
			for (double t = std::ceil(t0 / step_ticks - 1e-9) * step_ticks;; t += step_ticks) {
				const int64_t f = frame_of(t);
				if (f >= p_seg_end) {
					break;
				}
				arp_fire(st, arp, (int)(std::max(f, p_seg_begin) - p_block_begin));
			}
		} else {
			const double step_frames = step_ticks / free_tpf();
			while (st.next_free < arp_clock + (p_seg_end - p_block_begin)) {
				arp_fire(st, arp, (int)std::max<int64_t>(0, st.next_free - arp_clock));
				st.next_free += std::max<int64_t>(1, (int64_t)std::llround(step_frames));
			}
		}
		// 離し終わった音を外す
		const int64_t now = arp_clock + (p_seg_end - p_block_begin);
		int keep = 0;
		for (int i = 0; i < st.count; ++i) {
			if (st.notes[i].end > now) {
				st.notes[keep++] = st.notes[i];
			}
		}
		st.count = keep;
	}
}

void EngineCore::arp_fire(ArpState &r_state, const ArpSettings &p_arp, int p_offset) {
	const int64_t at = arp_clock + p_offset;
	const ArpNote *held[MAX_ARP_NOTES];
	int n = 0;
	for (int i = 0; i < r_state.count; ++i) {
		if (r_state.notes[i].start <= at && r_state.notes[i].end > at) {
			held[n++] = &r_state.notes[i];
		}
	}
	if (n == 0) {
		return;
	}
	if (p_arp.mode == ArpSettings::PLAYED) {
		std::sort(held, held + n, [](const ArpNote *a, const ArpNote *b) { return a->order < b->order; });
	} else {
		std::sort(held, held + n, [](const ArpNote *a, const ArpNote *b) { return a->note.key < b->note.key; });
	}
	const int octaves = std::clamp(p_arp.octaves, 1, 4);
	const int total = n * octaves; // 押さえた音を 1 オクターブずつ上へ並べた列
	const double tpf = playing.load() ? anchor_tpf : free_tpf();
	const int64_t length = std::max<int64_t>(1, (int64_t)std::llround(p_arp.beats * ppq.load() * std::clamp(p_arp.gate, 0.05f, 1.0f)));
	auto play = [&](int p_index) {
		NoteEvent e = held[p_index % n]->note;
		e.key = std::clamp(e.key + 12 * (p_index / n), 0, 127);
		e.held = false;
		e.length = length;
		arp_bypass = true;
		trigger(e, p_offset, tpf);
		arp_bypass = false;
	};
	const int64_t s = r_state.step++;
	switch (p_arp.mode) {
		case ArpSettings::CHORD:
			for (int i = 0; i < n; ++i) {
				play(i + n * (int)(s % octaves));
			}
			return;
		case ArpSettings::DOWN:
			play(total - 1 - (int)(s % total));
			return;
		case ArpSettings::UP_DOWN: {
			const int period = std::max(1, total * 2 - 2);
			const int i = (int)(s % period);
			play(i < total ? i : period - i);
			return;
		}
		case ArpSettings::RANDOM:
			r_state.rnd = r_state.rnd * 1664525u + 1013904223u;
			play((int)((r_state.rnd >> 8) % (uint32_t)total));
			return;
		default: // UP・PLAYED
			play((int)(s % total));
			return;
	}
}

} // namespace sfx
