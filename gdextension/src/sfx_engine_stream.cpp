#include "sfx_engine_stream.h"
#include "sample_edit.h"
#include "sf2.h"
#include "ogg_writer.h"
#include "wav_loader.h"

#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <list>
#include <mutex>
#include <vector>

namespace godot {

SfxEngineStream::SfxEngineStream() {
	core = std::make_shared<sfx::EngineCore>();
}

void SfxEngineStream::_bind_methods() {
	ClassDB::bind_method(D_METHOD("load_sample", "id", "path", "root_key", "one_shot", "release_sec"), &SfxEngineStream::load_sample, DEFVAL(60), DEFVAL(true), DEFVAL(0.005));
	ClassDB::bind_method(D_METHOD("unload_sample", "id"), &SfxEngineStream::unload_sample);
	ClassDB::bind_method(D_METHOD("load_multisample", "id", "zones"), &SfxEngineStream::load_multisample);
	ClassDB::bind_static_method("SfxEngineStream", D_METHOD("soundfont_presets", "path"), &SfxEngineStream::soundfont_presets);
	ClassDB::bind_method(D_METHOD("load_soundfont", "id", "path", "bank", "program"), &SfxEngineStream::load_soundfont);
	ClassDB::bind_static_method("SfxEngineStream", D_METHOD("prepare_soundfont", "path", "bank", "program"), &SfxEngineStream::prepare_soundfont);
	ClassDB::bind_method(D_METHOD("load_sample_edit", "id", "path", "opts"), &SfxEngineStream::load_sample_edit);
	ClassDB::bind_method(D_METHOD("get_sample_info", "path"), &SfxEngineStream::get_sample_info);
	ClassDB::bind_method(D_METHOD("get_waveform", "path", "from", "to", "buckets"), &SfxEngineStream::get_waveform);
	ClassDB::bind_method(D_METHOD("detect_onsets", "path", "sensitivity"), &SfxEngineStream::detect_onsets, DEFVAL(0.5));
	ClassDB::bind_method(D_METHOD("get_pitch", "path"), &SfxEngineStream::get_pitch);
	ClassDB::bind_method(D_METHOD("set_arp", "id", "settings"), &SfxEngineStream::set_arp);
	ClassDB::bind_method(D_METHOD("get_voice_notes", "path"), &SfxEngineStream::get_voice_notes);
	ClassDB::bind_method(D_METHOD("guess_major_key", "path"), &SfxEngineStream::guess_major_key);
	ClassDB::bind_method(D_METHOD("get_synth_catalog"), &SfxEngineStream::get_synth_catalog);
	ClassDB::bind_method(D_METHOD("set_synth", "id", "params"), &SfxEngineStream::set_synth);
	ClassDB::bind_method(D_METHOD("set_synth_param", "id", "name", "value"), &SfxEngineStream::set_synth_param);

	ClassDB::bind_method(D_METHOD("set_tempo", "bpm"), &SfxEngineStream::set_tempo);
	ClassDB::bind_method(D_METHOD("get_tempo"), &SfxEngineStream::get_tempo);
	ClassDB::bind_method(D_METHOD("set_ppq", "ppq"), &SfxEngineStream::set_ppq);
	ClassDB::bind_method(D_METHOD("set_metronome", "on"), &SfxEngineStream::set_metronome);
	ClassDB::bind_method(D_METHOD("get_metronome"), &SfxEngineStream::get_metronome);
	ClassDB::bind_method(D_METHOD("set_meter", "beats_per_bar", "ticks_per_beat"), &SfxEngineStream::set_meter);
	ClassDB::bind_method(D_METHOD("set_metronome_volume", "volume"), &SfxEngineStream::set_metronome_volume);
	ClassDB::bind_method(D_METHOD("get_ppq"), &SfxEngineStream::get_ppq);
	ClassDB::bind_method(D_METHOD("set_sequence", "events"), &SfxEngineStream::set_sequence);
	ClassDB::bind_method(D_METHOD("set_loop", "start_tick", "end_tick", "enabled", "cut"), &SfxEngineStream::set_loop, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("set_automation", "lanes"), &SfxEngineStream::set_automation);
	ClassDB::bind_method(D_METHOD("set_tempo_map", "points"), &SfxEngineStream::set_tempo_map);

	ClassDB::bind_method(D_METHOD("transport_play"), &SfxEngineStream::transport_play);
	ClassDB::bind_method(D_METHOD("transport_stop"), &SfxEngineStream::transport_stop);
	ClassDB::bind_method(D_METHOD("transport_seek", "tick"), &SfxEngineStream::transport_seek);
	ClassDB::bind_method(D_METHOD("is_transport_playing"), &SfxEngineStream::is_transport_playing);
	ClassDB::bind_method(D_METHOD("get_position_tick"), &SfxEngineStream::get_position_tick);

	ClassDB::bind_method(D_METHOD("live_note_on", "sample_id", "key", "velocity", "track", "layer_velocity"), &SfxEngineStream::live_note_on, DEFVAL(1.0), DEFVAL(0), DEFVAL(-1.0));
	ClassDB::bind_method(D_METHOD("live_note_off", "sample_id", "key"), &SfxEngineStream::live_note_off);
	ClassDB::bind_method(D_METHOD("preview_note", "sample_id", "key", "velocity", "length_ticks", "track", "layer_velocity", "reverse"), &SfxEngineStream::preview_note, DEFVAL(60), DEFVAL(1.0), DEFVAL(0), DEFVAL(0), DEFVAL(-1.0), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("all_notes_off"), &SfxEngineStream::all_notes_off);
	ClassDB::bind_method(D_METHOD("get_active_voice_count"), &SfxEngineStream::get_active_voice_count);

	ClassDB::bind_method(D_METHOD("get_mixer_track_count"), &SfxEngineStream::get_mixer_track_count);
	ClassDB::bind_method(D_METHOD("get_max_effects"), &SfxEngineStream::get_max_effects);
	ClassDB::bind_method(D_METHOD("get_effect_catalog"), &SfxEngineStream::get_effect_catalog);
	ClassDB::bind_method(D_METHOD("set_track_params", "track", "gain", "pan", "muted"), &SfxEngineStream::set_track_params);
	ClassDB::bind_method(D_METHOD("set_track_effects", "track", "effects"), &SfxEngineStream::set_track_effects);
	ClassDB::bind_method(D_METHOD("set_effect_param", "effect_id", "name", "value"), &SfxEngineStream::set_effect_param);
	ClassDB::bind_method(D_METHOD("set_effect_enabled", "effect_id", "enabled"), &SfxEngineStream::set_effect_enabled);
	ClassDB::bind_method(D_METHOD("get_track_peak", "track"), &SfxEngineStream::get_track_peak);

	ClassDB::bind_method(D_METHOD("encode_ogg", "frames", "mix_rate", "quality"), &SfxEngineStream::encode_ogg, DEFVAL(44100), DEFVAL(0.6));
	ClassDB::bind_method(D_METHOD("encode_wav16", "frames", "mix_rate"), &SfxEngineStream::encode_wav16, DEFVAL(44100));
	ClassDB::bind_method(D_METHOD("peak", "frames", "from", "to"), &SfxEngineStream::peak);
	ClassDB::bind_method(D_METHOD("render_offline", "frames", "mix_rate"), &SfxEngineStream::render_offline, DEFVAL(44100.0));

	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "tempo"), "set_tempo", "get_tempo");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "ppq"), "set_ppq", "get_ppq");
}

Ref<AudioStreamPlayback> SfxEngineStream::_instantiate_playback() const {
	core->set_mix_rate(AudioServer::get_singleton()->get_mix_rate());
	Ref<SfxEngineStreamPlayback> pb;
	pb.instantiate();
	pb->set_core(core);
	return pb;
}

String SfxEngineStream::_get_stream_name() const {
	return "SfxEngineStream";
}

bool SfxEngineStream::load_sample(int p_id, const String &p_path, int p_root_key, bool p_one_shot, double p_release_sec) {
	PackedByteArray bytes = FileAccess::get_file_as_bytes(p_path);
	if (bytes.is_empty()) {
		UtilityFunctions::push_error("SfxEngineStream: cannot read ", p_path);
		return false;
	}
	auto smp = std::make_shared<sfx::SampleData>();
	std::string err;
	if (!sfx::decode_audio(bytes.ptr(), (size_t)bytes.size(), *smp, err)) {
		UtilityFunctions::push_error("SfxEngineStream: ", p_path, ": ", String(err.c_str()));
		return false;
	}
	smp->root_key = p_root_key;
	smp->one_shot = p_one_shot;
	smp->release_sec = p_release_sec;
	synths.erase(p_id);
	core->set_sample(p_id, smp);
	return true;
}

sfx::SamplePtr SfxEngineStream::load_wav_cached(const String &p_path, String &r_error) {
	const std::string key = p_path.utf8().get_data();
	auto it = sample_cache.find(key);
	if (it != sample_cache.end()) {
		if (sfx::SamplePtr s = it->second.lock()) {
			return s;
		}
	}
	PackedByteArray bytes = FileAccess::get_file_as_bytes(p_path);
	if (bytes.is_empty()) {
		r_error = String("cannot read ") + p_path;
		return nullptr;
	}
	auto smp = std::make_shared<sfx::SampleData>();
	std::string err;
	if (!sfx::decode_audio(bytes.ptr(), (size_t)bytes.size(), *smp, err)) {
		r_error = p_path + String(": ") + String(err.c_str());
		return nullptr;
	}
	sfx::SamplePtr out = smp;
	sample_cache[key] = out;
	return out;
}

// zones: [{path, lokey, hikey, lovel, hivel, keycenter, volume (dB), tune (cent), seq_length, seq_position, lorand, hirand, release (秒)}]
int SfxEngineStream::load_multisample(int p_id, const Array &p_zones) {
	auto multi = std::make_shared<sfx::MultiSampleData>();
	int failed = 0;
	String first_error;
	for (int64_t i = 0; i < p_zones.size(); ++i) {
		Dictionary d = p_zones[i];
		String err;
		sfx::SamplePtr smp = load_wav_cached(d.get("path", ""), err);
		if (!smp) {
			if (failed++ == 0) {
				first_error = err;
			}
			continue;
		}
		sfx::SampleZone z;
		z.sample = smp;
		z.lokey = (int)(int64_t)d.get("lokey", 0);
		z.hikey = (int)(int64_t)d.get("hikey", 127);
		z.lovel = (int)(int64_t)d.get("lovel", 0);
		z.hivel = (int)(int64_t)d.get("hivel", 127);
		z.keycenter = (int)(int64_t)d.get("keycenter", 60);
		z.gain = std::pow(10.0f, (float)(double)d.get("volume", 0.0) / 20.0f);
		z.tune = (float)(double)d.get("tune", 0.0) / 100.0f;
		z.seq_length = std::max(1, (int)(int64_t)d.get("seq_length", 1));
		z.seq_position = std::max(1, (int)(int64_t)d.get("seq_position", 1));
		z.lorand = (float)(double)d.get("lorand", 0.0);
		z.hirand = (float)(double)d.get("hirand", 1.0);
		z.release_sec = std::max(0.005, (double)d.get("release", 0.3));
		multi->zones.push_back(z);
	}
	if (failed > 0) {
		UtilityFunctions::push_warning("SfxEngineStream: ", failed, " sample(s) could not be loaded. first: ", first_error);
	}
	synths.erase(p_id);
	if (multi->zones.empty()) {
		core->set_multi(p_id, nullptr);
		return 0;
	}
	const int n = (int)multi->zones.size();
	core->set_multi(p_id, multi);
	return n;
}

// 読んだ SoundFont（再生と書き出しのエンジンで共有する。ファイルが更新されたら読み直す）
namespace {
struct SoundFontEntry {
	uint64_t modified = 0;
	std::shared_ptr<sfx::SoundFont> font;
};
std::unordered_map<std::string, SoundFontEntry> soundfont_cache;
std::mutex soundfont_mutex; // soundfont_cache と prepared（試聴の先読みは別のスレッドから）
// 先読みしたプリセット（最近のものだけ。録音を放さないために持つ）
constexpr size_t MAX_PREPARED = 8;
std::list<std::vector<sfx::SampleZone>> prepared;

std::shared_ptr<sfx::SoundFont> soundfont_cached(const String &p_path, String &r_error) {
	std::lock_guard<std::mutex> lock(soundfont_mutex);
	const std::string key = p_path.utf8().get_data();
	const uint64_t modified = FileAccess::get_modified_time(p_path);
	auto it = soundfont_cache.find(key);
	if (it != soundfont_cache.end() && it->second.modified == modified) {
		return it->second.font;
	}
	PackedByteArray bytes = FileAccess::get_file_as_bytes(p_path);
	if (bytes.is_empty()) {
		r_error = String("cannot read ") + p_path;
		return nullptr;
	}
	auto font = std::make_shared<sfx::SoundFont>();
	std::string err;
	if (!font->parse(bytes.ptr(), (size_t)bytes.size(), err)) {
		r_error = p_path + String(": ") + String(err.c_str());
		return nullptr;
	}
	soundfont_cache[key] = SoundFontEntry{ modified, font };
	return font;
}
} // namespace

Array SfxEngineStream::soundfont_presets(const String &p_path) {
	Array out;
	String err;
	std::shared_ptr<sfx::SoundFont> font = soundfont_cached(p_path, err);
	if (!font) {
		UtilityFunctions::push_warning("SfxEngineStream: ", err);
		return out;
	}
	for (const sfx::Sf2PresetInfo &p : font->presets()) {
		Dictionary d;
		d["bank"] = p.bank;
		d["program"] = p.program;
		d["name"] = String::utf8(p.name.c_str());
		out.push_back(d);
	}
	return out;
}

int SfxEngineStream::prepare_soundfont(const String &p_path, int p_bank, int p_program) {
	String err;
	std::shared_ptr<sfx::SoundFont> font = soundfont_cached(p_path, err);
	if (!font) {
		return 0;
	}
	std::vector<sfx::SampleZone> zones = font->preset_zones(p_bank, p_program, p_bank == 128);
	const int n = (int)zones.size();
	std::lock_guard<std::mutex> lock(soundfont_mutex);
	prepared.push_front(std::move(zones));
	while (prepared.size() > MAX_PREPARED) {
		prepared.pop_back();
	}
	return n;
}

int SfxEngineStream::load_soundfont(int p_id, const String &p_path, int p_bank, int p_program) {
	String err;
	std::shared_ptr<sfx::SoundFont> font = soundfont_cached(p_path, err);
	synths.erase(p_id);
	if (!font) {
		UtilityFunctions::push_warning("SfxEngineStream: ", err);
		core->set_multi(p_id, nullptr);
		return 0;
	}
	auto multi = std::make_shared<sfx::MultiSampleData>();
	multi->zones = font->preset_zones(p_bank, p_program, p_bank == 128);
	if (multi->zones.empty()) {
		core->set_multi(p_id, nullptr);
		return 0;
	}
	const int n = (int)multi->zones.size();
	core->set_multi(p_id, multi);
	return n;
}

SfxEngineStream::TuneCache *SfxEngineStream::analyze_cached(const String &p_path, String &r_error) {
	const std::string key = p_path.utf8().get_data();
	const uint64_t modified = FileAccess::get_modified_time(p_path);
	for (auto it = tune_cache.begin(); it != tune_cache.end(); ++it) {
		if (it->key == key) {
			if (it->modified != modified) {
				tune_cache.erase(it); // 古い音を放してから読み直す
				break;
			}
			tune_cache.splice(tune_cache.begin(), tune_cache, it);
			return &tune_cache.front();
		}
	}
	sfx::SamplePtr src = load_wav_cached(p_path, r_error);
	if (!src) {
		return nullptr;
	}
	TuneCache c;
	c.key = key;
	c.modified = modified;
	c.source = src;
	c.track = sfx::analyze_pitch(*src);
	tune_cache.push_front(std::move(c));
	while (tune_cache.size() > 4) {
		tune_cache.pop_back();
	}
	return &tune_cache.front();
}

PackedFloat32Array SfxEngineStream::get_pitch(const String &p_path) {
	PackedFloat32Array out;
	String err;
	if (TuneCache *c = analyze_cached(p_path, err)) {
		for (float v : c->track.note) {
			out.push_back(v);
		}
	}
	return out;
}

Array SfxEngineStream::get_voice_notes(const String &p_path) {
	Array out;
	String err;
	if (TuneCache *c = analyze_cached(p_path, err)) {
		for (const sfx::VoiceNote &n : sfx::find_voice_notes(c->track)) {
			Dictionary d;
			d["start"] = n.start;
			d["end"] = n.end;
			d["key"] = n.key;
			out.push_back(d);
		}
	}
	return out;
}

int SfxEngineStream::guess_major_key(const String &p_path) {
	String err;
	TuneCache *c = analyze_cached(p_path, err);
	return c ? sfx::guess_major_key(c->track) : -1;
}

static sfx::SampleEdit edit_from(const Dictionary &d, double p_start, double p_end, bool p_reverse) {
	sfx::SampleEdit e;
	e.start = p_start;
	e.end = p_end;
	e.reverse = p_reverse;
	e.fade_in_sec = (double)d.get("fade_in", 0.0) * 0.001;
	e.fade_out_sec = (double)d.get("fade_out", 0.0) * 0.001;
	e.gain = std::pow(10.0f, (float)(double)d.get("gain", 0.0) / 20.0f);
	return e;
}

bool SfxEngineStream::load_sample_edit(int p_id, const String &p_path, const Dictionary &p_opts) {
	String err;
	sfx::SamplePtr src = load_wav_cached(p_path, err);
	if (!src) {
		UtilityFunctions::push_error("SfxEngineStream: ", err);
		return false;
	}
	const Dictionary at = p_opts.get("autotune", Dictionary());
	const Dictionary warp = p_opts.get("warp", Dictionary());
	const Array notes = p_opts.get("notes", Array());
	if (!at.is_empty() || !warp.is_empty() || !notes.is_empty()) {
		sfx::TuneSettings ts;
		ts.scale_mask = at.is_empty() ? 0 : (uint16_t)(int64_t)at.get("scale_mask", 0x0fff);
		ts.speed_ms = (double)at.get("speed", 0.0);
		ts.mix = (float)(double)at.get("mix", 1.0);
		ts.semitones = (double)warp.get("semitones", 0.0);
		ts.stretch = (double)warp.get("stretch", 1.0);
		for (int64_t i = 0; i < notes.size(); ++i) {
			const Dictionary n = notes[i];
			ts.notes.push_back({ (double)n.get("start", 0.0), (double)n.get("end", 0.0), (double)n.get("to_start", 0.0), (double)n.get("to_end", 0.0), (double)n.get("shift", 0.0) });
		}
		TuneCache *c = analyze_cached(p_path, err);
		if (c) {
			if (!c->tuned || !(c->settings == ts)) {
				c->tuned = sfx::tune_pitch(*c->source, c->track, ts);
				c->settings = ts;
			}
			src = c->tuned;
		}
	}
	const float tune = (float)(double)p_opts.get("tune", 0.0);
	const double release = std::max(0.005, (double)p_opts.get("release", 0.005));
	const bool one_shot = (bool)p_opts.get("one_shot", true);
	const int root_key = (int)(int64_t)p_opts.get("root_key", 60);
	Array slices = p_opts.get("slices", Array());
	synths.erase(p_id);
	if (slices.is_empty()) {
		sfx::SampleEdit e = edit_from(p_opts, (double)p_opts.get("start", 0.0), (double)p_opts.get("end", 1.0), (bool)p_opts.get("reverse", false));
		auto smp = std::const_pointer_cast<sfx::SampleData>(sfx::make_edited_sample(*src, e));
		smp->root_key = root_key;
		smp->one_shot = one_shot;
		smp->release_sec = release;
		smp->tune = tune;
		core->set_sample(p_id, smp);
		return true;
	}
	// チョップ: 断片ごとに鍵盤を 1 つ割り当てる（元の高さ＋ピッチで鳴らす）
	auto multi = std::make_shared<sfx::MultiSampleData>();
	const int key0 = (int)(int64_t)p_opts.get("slice_key", 60);
	for (int64_t i = 0; i < slices.size() && key0 + i <= 127; ++i) {
		Dictionary sd = slices[i];
		sfx::SampleEdit e = edit_from(p_opts, (double)sd.get("start", 0.0), (double)sd.get("end", 1.0), (bool)sd.get("reverse", false));
		sfx::SampleZone z;
		z.sample = sfx::make_edited_sample(*src, e);
		z.lokey = z.hikey = z.keycenter = key0 + (int)i;
		z.tune = tune;
		z.release_sec = release;
		z.one_shot = one_shot;
		multi->zones.push_back(z);
	}
	core->set_multi(p_id, multi);
	return true;
}

Dictionary SfxEngineStream::get_sample_info(const String &p_path) {
	Dictionary d;
	String err;
	sfx::SamplePtr src = load_wav_cached(p_path, err);
	if (!src) {
		return d;
	}
	d["frames"] = (int64_t)src->frames();
	d["rate"] = src->rate;
	d["channels"] = src->right.empty() ? 1 : 2;
	d["seconds"] = (double)src->frames() / std::max(1.0, src->rate);
	return d;
}

PackedFloat32Array SfxEngineStream::get_waveform(const String &p_path, double p_from, double p_to, int p_buckets) {
	PackedFloat32Array out;
	String err;
	sfx::SamplePtr src = load_wav_cached(p_path, err);
	if (!src) {
		return out;
	}
	std::vector<float> v = sfx::waveform_peaks(*src, p_from, p_to, p_buckets);
	out.resize((int64_t)v.size());
	for (size_t i = 0; i < v.size(); ++i) {
		out[(int64_t)i] = v[i];
	}
	return out;
}

PackedFloat64Array SfxEngineStream::detect_onsets(const String &p_path, double p_sensitivity) {
	PackedFloat64Array out;
	String err;
	sfx::SamplePtr src = load_wav_cached(p_path, err);
	if (!src) {
		return out;
	}
	for (double p : sfx::detect_onsets(*src, p_sensitivity)) {
		out.push_back(p);
	}
	return out;
}

void SfxEngineStream::set_arp(int p_id, const Dictionary &p_arp) {
	sfx::ArpSettings a;
	a.on = (bool)p_arp.get("on", false);
	a.mode = (int)(int64_t)p_arp.get("mode", 0);
	a.beats = std::max(1.0 / 64.0, (double)p_arp.get("beats", 0.25));
	a.gate = (float)(double)p_arp.get("gate", 0.5);
	a.octaves = (int)(int64_t)p_arp.get("octaves", 1);
	core->set_arp(p_id, a);
}

void SfxEngineStream::unload_sample(int p_id) {
	synths.erase(p_id);
	core->set_sample(p_id, nullptr);
}

static Dictionary param_to_dict(const sfx::ParamInfo &pi) {
	Dictionary pd;
	pd["name"] = String::utf8(pi.name.c_str());
	pd["label"] = String::utf8(pi.label.c_str());
	pd["min"] = pi.min;
	pd["max"] = pi.max;
	pd["default"] = pi.def;
	pd["unit"] = String::utf8(pi.unit.c_str());
	pd["steps"] = pi.steps;
	pd["log"] = pi.log;
	pd["group"] = String::utf8(pi.group.c_str());
	PackedStringArray choices;
	for (const std::string &c : pi.choices) {
		choices.push_back(String::utf8(c.c_str()));
	}
	pd["choices"] = choices;
	return pd;
}

Array SfxEngineStream::get_synth_catalog() const {
	Array out;
	for (const sfx::ParamInfo &pi : sfx::synth_params()) {
		out.push_back(param_to_dict(pi));
	}
	return out;
}

void SfxEngineStream::set_synth(int p_id, const Dictionary &p_params) {
	sfx::SynthPtr patch;
	auto it = synths.find(p_id);
	const bool created = it == synths.end();
	if (created) {
		patch = std::make_shared<sfx::SynthPatch>();
		synths[p_id] = patch;
	} else {
		patch = it->second;
	}
	Array keys = p_params.keys();
	for (int64_t k = 0; k < keys.size(); ++k) {
		const String key = keys[k];
		patch->set_param(sfx::synth_param_index(key.utf8().get_data()), (float)(double)p_params[key]);
	}
	if (created) {
		core->set_synth(p_id, patch);
	}
}

void SfxEngineStream::set_synth_param(int p_id, const String &p_name, float p_value) {
	auto it = synths.find(p_id);
	if (it != synths.end()) {
		it->second->set_param(sfx::synth_param_index(p_name.utf8().get_data()), p_value);
	}
}

void SfxEngineStream::set_tempo(double p_bpm) {
	core->set_tempo(p_bpm);
}

double SfxEngineStream::get_tempo() const {
	return core->get_tempo();
}

void SfxEngineStream::set_ppq(int p_ppq) {
	core->set_ppq(p_ppq);
}

void SfxEngineStream::set_metronome(bool p_on) {
	core->set_metronome(p_on);
}

bool SfxEngineStream::get_metronome() const {
	return core->get_metronome();
}

void SfxEngineStream::set_meter(int p_beats_per_bar, int p_ticks_per_beat) {
	core->set_meter(p_beats_per_bar, p_ticks_per_beat);
}

void SfxEngineStream::set_metronome_volume(float p_volume) {
	core->set_metronome_volume(p_volume);
}

int SfxEngineStream::get_ppq() const {
	return core->get_ppq();
}

// events: Array[Dictionary] { tick, length, sample, key, velocity, pan, channel }
void SfxEngineStream::set_sequence(const Array &p_events) {
	std::vector<sfx::NoteEvent> events;
	events.reserve(p_events.size());
	for (int64_t i = 0; i < p_events.size(); ++i) {
		Dictionary d = p_events[i];
		sfx::NoteEvent e;
		e.tick = (int64_t)d.get("tick", 0);
		e.length = (int64_t)d.get("length", 0);
		e.sample_id = (int32_t)(int64_t)d.get("sample", 0);
		e.key = (int32_t)(int64_t)d.get("key", 60);
		e.velocity = (float)(double)d.get("velocity", 1.0);
		e.pan = (float)(double)d.get("pan", 0.0);
		e.channel = (int32_t)(int64_t)d.get("channel", 0);
		e.track = (int32_t)(int64_t)d.get("track", 0);
		e.layer_velocity = (float)(double)d.get("note_velocity", -1.0);
		e.reverse = (bool)d.get("reverse", false);
		events.push_back(e);
	}
	core->set_sequence(std::move(events));
}

void SfxEngineStream::set_loop(int64_t p_start_tick, int64_t p_end_tick, bool p_enabled, bool p_cut) {
	core->set_loop(p_start_tick, p_end_tick, p_enabled, p_cut);
}

// points: [tick, bpm, tick, bpm, ...]（曲の途中のテンポの切り替え。tick > 0）
void SfxEngineStream::set_tempo_map(const PackedFloat64Array &p_points) {
	std::vector<sfx::TempoPoint> pts;
	for (int64_t k = 0; k + 1 < p_points.size(); k += 2) {
		sfx::TempoPoint t;
		t.tick = (int64_t)std::llround(p_points[k]);
		t.bpm = p_points[k + 1];
		pts.push_back(t);
	}
	core->set_tempo_map(std::move(pts));
}

void SfxEngineStream::set_automation(const Array &p_lanes) {
	std::vector<sfx::AutoLane> lanes;
	std::unordered_map<int32_t, int> slots;
	for (int64_t i = 0; i < p_lanes.size(); ++i) {
		Dictionary d = p_lanes[i];
		sfx::AutoLane l;
		const String target = d.get("target", "");
		const String param = d.get("param", "");
		const std::string pname = param.utf8().get_data();
		if (target == "track_gain") {
			l.target = sfx::AutoLane::TRACK_GAIN;
			l.index = (int)(int64_t)d.get("track", 0);
		} else if (target == "track_pan") {
			l.target = sfx::AutoLane::TRACK_PAN;
			l.index = (int)(int64_t)d.get("track", 0);
		} else if (target == "effect") {
			auto it = effects_by_id.find((int64_t)d.get("effect_id", 0));
			if (it == effects_by_id.end()) {
				continue;
			}
			l.target = sfx::AutoLane::EFFECT_PARAM;
			l.fx = it->second;
			l.param = l.fx->param_index(pname);
		} else if (target == "synth") {
			auto it = synths.find((int64_t)d.get("channel", 0));
			if (it == synths.end()) {
				continue;
			}
			l.target = sfx::AutoLane::SYNTH_PARAM;
			l.synth = it->second;
			l.param = sfx::synth_param_index(pname);
		} else if (target == "channel_volume" || target == "channel_pitch") {
			const int32_t ch = (int32_t)(int64_t)d.get("channel", 0);
			auto it = slots.find(ch);
			int slot;
			if (it != slots.end()) {
				slot = it->second;
			} else {
				slot = (int)slots.size();
				if (slot >= sfx::EngineCore::MAX_CHANNEL_SLOTS) {
					continue;
				}
				slots[ch] = slot;
			}
			l.target = target == "channel_volume" ? sfx::AutoLane::CHANNEL_VOLUME : sfx::AutoLane::CHANNEL_PITCH;
			l.index = slot;
		} else {
			continue;
		}
		if ((l.target == sfx::AutoLane::EFFECT_PARAM || l.target == sfx::AutoLane::SYNTH_PARAM) && l.param < 0) {
			continue;
		}
		const String map = d.get("map", "linear");
		l.map = map == "log" ? sfx::AutoLane::LOG : (map == "gain" ? sfx::AutoLane::GAIN : sfx::AutoLane::LINEAR);
		l.min = (float)(double)d.get("min", 0.0);
		l.max = (float)(double)d.get("max", 1.0);
		PackedFloat64Array pts = d.get("points", PackedFloat64Array());
		for (int64_t k = 0; k + 1 < pts.size(); k += 2) {
			l.ticks.push_back(pts[k]);
			l.values.push_back((float)pts[k + 1]);
		}
		if (l.ticks.empty()) {
			continue;
		}
		lanes.push_back(std::move(l));
	}
	core->set_automation(std::move(lanes), std::move(slots));
}

void SfxEngineStream::transport_play() {
	sfx::Command c;
	c.type = sfx::CommandType::PLAY;
	core->push_command(c);
}

void SfxEngineStream::transport_stop() {
	sfx::Command c;
	c.type = sfx::CommandType::STOP;
	core->push_command(c);
}

void SfxEngineStream::transport_seek(double p_tick) {
	sfx::Command c;
	c.type = sfx::CommandType::SEEK;
	c.tick = p_tick;
	core->push_command(c);
}

bool SfxEngineStream::is_transport_playing() const {
	return core->is_playing();
}

double SfxEngineStream::get_position_tick() const {
	return core->get_position_tick();
}

void SfxEngineStream::preview_note(int p_sample_id, int p_key, float p_velocity, int64_t p_length_ticks, int p_track, float p_layer_velocity, bool p_reverse) {
	sfx::Command c;
	c.type = sfx::CommandType::PREVIEW;
	c.note.sample_id = p_sample_id;
	c.note.key = p_key;
	c.note.velocity = p_velocity;
	c.note.layer_velocity = p_layer_velocity;
	c.note.reverse = p_reverse;
	c.note.length = p_length_ticks;
	c.note.track = p_track;
	core->push_command(c);
}

void SfxEngineStream::live_note_on(int p_sample_id, int p_key, float p_velocity, int p_track, float p_layer_velocity) {
	sfx::Command c;
	c.type = sfx::CommandType::PREVIEW;
	c.note.sample_id = p_sample_id;
	c.note.channel = p_sample_id;
	c.note.key = p_key;
	c.note.velocity = p_velocity;
	c.note.layer_velocity = p_layer_velocity;
	c.note.track = p_track;
	c.note.held = true;
	core->push_command(c);
}

void SfxEngineStream::live_note_off(int p_sample_id, int p_key) {
	sfx::Command c;
	c.type = sfx::CommandType::NOTE_OFF;
	c.note.channel = p_sample_id;
	c.note.key = p_key;
	core->push_command(c);
}

void SfxEngineStream::all_notes_off() {
	sfx::Command c;
	c.type = sfx::CommandType::ALL_NOTES_OFF;
	core->push_command(c);
}

int SfxEngineStream::get_active_voice_count() const {
	return core->get_active_voice_count();
}

Array SfxEngineStream::get_effect_catalog() const {
	Array out;
	for (const sfx::EffectInfo &e : sfx::effect_catalog()) {
		Dictionary d;
		d["type"] = String::utf8(e.type.c_str());
		d["label"] = String::utf8(e.label.c_str());
		Array params;
		for (const sfx::ParamInfo &pi : e.params) {
			params.push_back(param_to_dict(pi));
		}
		d["params"] = params;
		out.push_back(d);
	}
	return out;
}

void SfxEngineStream::set_track_params(int p_track, float p_gain, float p_pan, bool p_muted) {
	core->set_track_params(p_track, p_gain, p_pan, p_muted);
}

void SfxEngineStream::set_track_effects(int p_track, const Array &p_effects) {
	if (p_track < 0 || p_track >= sfx::EngineCore::MAX_TRACKS) {
		return;
	}
	std::vector<sfx::EffectPtr> chain;
	std::vector<int64_t> ids;
	for (int64_t i = 0; i < p_effects.size(); ++i) {
		Dictionary d = p_effects[i];
		const int64_t id = (int64_t)d.get("id", 0);
		const std::string type = String(d.get("type", "")).utf8().get_data();
		sfx::EffectPtr fx;
		auto it = effects_by_id.find(id);
		if (it != effects_by_id.end() && it->second && it->second->info().type == type) {
			fx = it->second;
		} else {
			fx = sfx::create_effect(type, core->get_mix_rate());
			if (!fx) {
				UtilityFunctions::push_warning("SfxEngineStream: unknown effect type ", String::utf8(type.c_str()));
				continue;
			}
			effects_by_id[id] = fx;
		}
		fx->set_enabled((bool)d.get("enabled", true));
		Dictionary params = d.get("params", Dictionary());
		Array keys = params.keys();
		for (int64_t k = 0; k < keys.size(); ++k) {
			const String key = keys[k];
			fx->set_param(fx->param_index(key.utf8().get_data()), (float)(double)params[key]);
		}
		chain.push_back(fx);
		ids.push_back(id);
	}
	track_effect_ids[p_track] = ids;
	core->set_track_effects(p_track, std::move(chain));

	// どのトラックにも無くなったエフェクトを捨てる
	for (auto it = effects_by_id.begin(); it != effects_by_id.end();) {
		bool used = false;
		for (const auto &tids : track_effect_ids) {
			if (std::find(tids.begin(), tids.end(), it->first) != tids.end()) {
				used = true;
				break;
			}
		}
		it = used ? std::next(it) : effects_by_id.erase(it);
	}
}

void SfxEngineStream::set_effect_param(int64_t p_effect_id, const String &p_name, float p_value) {
	auto it = effects_by_id.find(p_effect_id);
	if (it != effects_by_id.end()) {
		it->second->set_param(it->second->param_index(p_name.utf8().get_data()), p_value);
	}
}

void SfxEngineStream::set_effect_enabled(int64_t p_effect_id, bool p_enabled) {
	auto it = effects_by_id.find(p_effect_id);
	if (it != effects_by_id.end()) {
		it->second->set_enabled(p_enabled);
	}
}

Vector2 SfxEngineStream::get_track_peak(int p_track) {
	float l = 0.0f, r = 0.0f;
	core->take_track_peak(p_track, l, r);
	return Vector2(l, r);
}

PackedByteArray SfxEngineStream::encode_ogg(const PackedVector2Array &p_frames, int p_mix_rate, float p_quality) const {
	PackedByteArray out;
	static_assert(sizeof(Vector2) == sizeof(float) * 2, "Vector2 must be two floats (single precision build)");
	std::vector<uint8_t> bytes;
	std::string err;
	if (!sfx::encode_ogg_vorbis(reinterpret_cast<const float *>(p_frames.ptr()), p_frames.size(), p_mix_rate, p_quality, bytes, err)) {
		UtilityFunctions::push_error("SfxEngineStream.encode_ogg: ", String(err.c_str()));
		return out;
	}
	out.resize((int64_t)bytes.size());
	std::copy(bytes.begin(), bytes.end(), out.ptrw());
	return out;
}

PackedByteArray SfxEngineStream::encode_wav16(const PackedVector2Array &p_frames, int p_mix_rate) const {
	const int64_t n = p_frames.size();
	const uint32_t data_bytes = (uint32_t)(n * 4);
	PackedByteArray out;
	out.resize(44 + (int64_t)data_bytes);
	uint8_t *w = out.ptrw();
	auto u32 = [&](int at, uint32_t v) { for (int i = 0; i < 4; ++i) w[at + i] = (uint8_t)(v >> (8 * i)); };
	auto u16 = [&](int at, uint16_t v) { w[at] = (uint8_t)v; w[at + 1] = (uint8_t)(v >> 8); };
	std::memcpy(w, "RIFF", 4);
	u32(4, 36 + data_bytes);
	std::memcpy(w + 8, "WAVEfmt ", 8);
	u32(16, 16);
	u16(20, 1); // PCM
	u16(22, 2); // ステレオ
	u32(24, (uint32_t)p_mix_rate);
	u32(28, (uint32_t)p_mix_rate * 4);
	u16(32, 4);
	u16(34, 16);
	std::memcpy(w + 36, "data", 4);
	u32(40, data_bytes);
	const Vector2 *r = p_frames.ptr();
	for (int64_t i = 0; i < n; ++i) {
		const int16_t l = (int16_t)std::lround(std::clamp(r[i].x, -1.0f, 1.0f) * 32767.0f);
		const int16_t rr = (int16_t)std::lround(std::clamp(r[i].y, -1.0f, 1.0f) * 32767.0f);
		u16(44 + (int)(i * 4), (uint16_t)l);
		u16(44 + (int)(i * 4) + 2, (uint16_t)rr);
	}
	return out;
}

float SfxEngineStream::peak(const PackedVector2Array &p_frames, int64_t p_from, int64_t p_to) const {
	const int64_t to = std::min<int64_t>(p_to, p_frames.size());
	const Vector2 *r = p_frames.ptr();
	float pk = 0.0f;
	for (int64_t i = std::max<int64_t>(0, p_from); i < to; ++i) {
		pk = std::max(pk, std::max(std::fabs(r[i].x), std::fabs(r[i].y)));
	}
	return pk;
}

PackedVector2Array SfxEngineStream::render_offline(int p_frames, double p_mix_rate) {
	PackedVector2Array out;
	if (p_frames <= 0) {
		return out;
	}
	core->set_mix_rate(p_mix_rate);
	out.resize(p_frames);
	constexpr int BLOCK = 512;
	std::vector<float> buf(BLOCK * 2);
	Vector2 *w = out.ptrw();
	for (int done = 0; done < p_frames; done += BLOCK) {
		const int n = std::min(BLOCK, p_frames - done);
		core->render(buf.data(), n);
		for (int i = 0; i < n; ++i) {
			w[done + i] = Vector2(buf[i * 2], buf[i * 2 + 1]);
		}
	}
	return out;
}

int32_t SfxEngineStreamPlayback::_mix(AudioFrame *p_buffer, float p_rate_scale, int32_t p_frames) {
	if (!active || !core) {
		for (int i = 0; i < p_frames; ++i) {
			p_buffer[i].left = 0.0f;
			p_buffer[i].right = 0.0f;
		}
		return p_frames;
	}
	static_assert(sizeof(AudioFrame) == sizeof(float) * 2, "AudioFrame layout");
	core->render(reinterpret_cast<float *>(p_buffer), p_frames);
	return p_frames;
}

} // namespace godot
