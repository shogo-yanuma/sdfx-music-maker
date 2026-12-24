#include "sf2.h"

#include <vorbis/vorbisfile.h>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace sfx {

namespace {

// SF2 の generator の番号（使うものだけ）
enum GenOper : int {
	G_START_OFS = 0,
	G_END_OFS = 1,
	G_LOOP_START_OFS = 2,
	G_LOOP_END_OFS = 3,
	G_START_COARSE = 4,
	G_END_COARSE = 12,
	G_PAN = 17,
	G_DELAY_VOL = 33,
	G_ATTACK_VOL = 34,
	G_HOLD_VOL = 35,
	G_DECAY_VOL = 36,
	G_SUSTAIN_VOL = 37,
	G_RELEASE_VOL = 38,
	G_KEY_TO_HOLD = 39,
	G_KEY_TO_DECAY = 40,
	G_INSTRUMENT = 41,
	G_KEY_RANGE = 43,
	G_VEL_RANGE = 44,
	G_LOOP_START_COARSE = 45,
	G_ATTENUATION = 48,
	G_LOOP_END_COARSE = 50,
	G_COARSE_TUNE = 51,
	G_FINE_TUNE = 52,
	G_SAMPLE_ID = 53,
	G_SAMPLE_MODES = 54,
	G_SCALE_TUNING = 56,
	G_EXCLUSIVE = 57,
	G_ROOT_KEY = 58,
	G_COUNT = 61,
};

constexpr uint16_t TYPE_ROM = 0x8000;
constexpr uint16_t TYPE_VORBIS = 0x10; // SF3: 録音が Ogg Vorbis

uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }

std::string rd_name(const uint8_t *p) {
	size_t n = 0;
	while (n < 20 && p[n] != 0) {
		++n;
	}
	std::string s((const char *)p, n);
	while (!s.empty() && s.back() == ' ') {
		s.pop_back();
	}
	return s;
}

// 時間（timecents）→ 秒。-12000 以下は 0（SF2 の既定値は「ほぼ 0」）
float tc_to_sec(int p_tc) {
	if (p_tc <= -12000) {
		return 0.0f;
	}
	return (float)std::pow(2.0, std::min(p_tc, 8000) / 1200.0);
}

struct GenSet {
	int16_t v[G_COUNT] = {};
	bool set[G_COUNT] = {};
	void put(uint16_t p_oper, int16_t p_amount) {
		if (p_oper < G_COUNT) {
			v[p_oper] = p_amount;
			set[p_oper] = true;
		}
	}
	int lo(int p_oper) const { return set[p_oper] ? (uint16_t)v[p_oper] & 0xff : 0; }
	int hi(int p_oper) const { return set[p_oper] ? ((uint16_t)v[p_oper] >> 8) & 0xff : 127; }
};

// 区画の既定値（楽器の側）
GenSet instrument_defaults() {
	GenSet g;
	for (int o : { G_DELAY_VOL, G_ATTACK_VOL, G_HOLD_VOL, G_DECAY_VOL, G_RELEASE_VOL }) {
		g.v[o] = -12000;
	}
	g.v[G_SCALE_TUNING] = 100;
	g.v[G_ROOT_KEY] = -1;
	return g;
}

// プリセットの側では足し算にしない（使わない）generator
bool preset_additive(int p_oper) {
	switch (p_oper) {
		case G_START_OFS:
		case G_END_OFS:
		case G_LOOP_START_OFS:
		case G_LOOP_END_OFS:
		case G_START_COARSE:
		case G_END_COARSE:
		case G_LOOP_START_COARSE:
		case G_LOOP_END_COARSE:
		case 46: // keynum
		case 47: // velocity
		case G_SAMPLE_MODES:
		case G_EXCLUSIVE:
		case G_ROOT_KEY:
		case G_KEY_RANGE:
		case G_VEL_RANGE:
		case G_INSTRUMENT:
		case G_SAMPLE_ID:
			return false;
		default:
			return true;
	}
}

struct MemReader {
	const uint8_t *data;
	size_t size;
	size_t pos;
};

size_t mem_read(void *p_ptr, size_t p_size, size_t p_n, void *p_src) {
	MemReader *m = (MemReader *)p_src;
	const size_t want = p_size * p_n;
	const size_t left = m->size - m->pos;
	const size_t n = std::min(want, left);
	std::memcpy(p_ptr, m->data + m->pos, n);
	m->pos += n;
	return p_size > 0 ? n / p_size : 0;
}

int mem_seek(void *p_src, ogg_int64_t p_ofs, int p_whence) {
	MemReader *m = (MemReader *)p_src;
	int64_t base = p_whence == SEEK_SET ? 0 : p_whence == SEEK_CUR ? (int64_t)m->pos : (int64_t)m->size;
	const int64_t to = base + p_ofs;
	if (to < 0 || to > (int64_t)m->size) {
		return -1;
	}
	m->pos = (size_t)to;
	return 0;
}

long mem_tell(void *p_src) {
	return (long)((MemReader *)p_src)->pos;
}

} // namespace

bool decode_vorbis(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error) {
	MemReader m{ p_data, p_size, 0 };
	ov_callbacks cb{ mem_read, mem_seek, nullptr, mem_tell };
	OggVorbis_File vf;
	if (ov_open_callbacks(&m, &vf, nullptr, 0, cb) != 0) {
		r_error = "not an Ogg Vorbis stream";
		return false;
	}
	vorbis_info *vi = ov_info(&vf, -1);
	const int ch = vi ? vi->channels : 1;
	r_out.rate = vi ? (double)vi->rate : 44100.0;
	r_out.left.clear();
	r_out.right.clear();
	const ogg_int64_t total = ov_pcm_total(&vf, -1);
	if (total > 0) {
		r_out.left.reserve((size_t)total);
		if (ch > 1) {
			r_out.right.reserve((size_t)total);
		}
	}
	int section = 0;
	for (;;) {
		float **pcm = nullptr;
		const long n = ov_read_float(&vf, &pcm, 4096, &section);
		if (n <= 0) {
			break;
		}
		r_out.left.insert(r_out.left.end(), pcm[0], pcm[0] + n);
		if (ch > 1) {
			r_out.right.insert(r_out.right.end(), pcm[1], pcm[1] + n);
		}
	}
	ov_clear(&vf);
	if (r_out.left.empty()) {
		r_error = "empty Ogg Vorbis stream";
		return false;
	}
	return true;
}

bool SoundFont::parse(const uint8_t *p_data, size_t p_size, std::string &r_error) {
	if (p_size < 12 || std::memcmp(p_data, "RIFF", 4) != 0 || std::memcmp(p_data + 8, "sfbk", 4) != 0) {
		r_error = "not a SoundFont (RIFF sfbk)";
		return false;
	}
	const uint8_t *pdta[9] = {};
	uint32_t pdta_size[9] = {};
	static const char *PDTA_IDS[9] = { "phdr", "pbag", "pmod", "pgen", "inst", "ibag", "imod", "igen", "shdr" };
	const size_t riff_end = std::min<size_t>(p_size, 8 + (size_t)rd32(p_data + 4));
	size_t pos = 12;
	bool have_smpl = false;
	while (pos + 8 <= riff_end) {
		const uint32_t sz = rd32(p_data + pos + 4);
		if (std::memcmp(p_data + pos, "LIST", 4) == 0 && pos + 12 <= riff_end) {
			const bool is_sdta = std::memcmp(p_data + pos + 8, "sdta", 4) == 0;
			const bool is_pdta = std::memcmp(p_data + pos + 8, "pdta", 4) == 0;
			const size_t list_end = std::min(riff_end, pos + 8 + (size_t)sz);
			size_t sub = pos + 12;
			while ((is_sdta || is_pdta) && sub + 8 <= list_end) {
				const uint32_t ssz = rd32(p_data + sub + 4);
				const uint8_t *body = p_data + sub + 8;
				const uint32_t avail = (uint32_t)std::min<size_t>(ssz, list_end - (sub + 8));
				if (is_sdta && std::memcmp(p_data + sub, "smpl", 4) == 0) {
					smpl.assign(body, body + avail);
					have_smpl = true;
				}
				if (is_pdta) {
					for (int i = 0; i < 9; ++i) {
						if (std::memcmp(p_data + sub, PDTA_IDS[i], 4) == 0) {
							pdta[i] = body;
							pdta_size[i] = avail;
						}
					}
				}
				sub += 8 + (size_t)ssz + (ssz & 1);
			}
		}
		pos += 8 + (size_t)sz + (sz & 1);
	}
	if (!have_smpl || !pdta[0] || !pdta[1] || !pdta[3] || !pdta[4] || !pdta[5] || !pdta[7] || !pdta[8]) {
		r_error = "SoundFont is missing chunks";
		return false;
	}
	for (uint32_t i = 0; i + 38 <= pdta_size[0]; i += 38) {
		const uint8_t *p = pdta[0] + i;
		Header h;
		h.name = rd_name(p);
		h.program = rd16(p + 20);
		h.bank = rd16(p + 22);
		h.bag = rd16(p + 24);
		phdr.push_back(h);
	}
	for (uint32_t i = 0; i + 22 <= pdta_size[4]; i += 22) {
		Header h;
		h.name = rd_name(pdta[4] + i);
		h.bag = rd16(pdta[4] + i + 20);
		inst.push_back(h);
	}
	for (uint32_t i = 0; i + 4 <= pdta_size[1]; i += 4) {
		pbag.push_back(Bag{ rd16(pdta[1] + i) });
	}
	for (uint32_t i = 0; i + 4 <= pdta_size[5]; i += 4) {
		ibag.push_back(Bag{ rd16(pdta[5] + i) });
	}
	for (uint32_t i = 0; i + 4 <= pdta_size[3]; i += 4) {
		pgen.push_back(Gen{ rd16(pdta[3] + i), (int16_t)rd16(pdta[3] + i + 2) });
	}
	for (uint32_t i = 0; i + 4 <= pdta_size[7]; i += 4) {
		igen.push_back(Gen{ rd16(pdta[7] + i), (int16_t)rd16(pdta[7] + i + 2) });
	}
	for (uint32_t i = 0; i + 46 <= pdta_size[8]; i += 46) {
		const uint8_t *p = pdta[8] + i;
		SampleHeader s;
		s.name = rd_name(p);
		s.start = rd32(p + 20);
		s.end = rd32(p + 24);
		s.loop_start = rd32(p + 28);
		s.loop_end = rd32(p + 32);
		s.rate = std::max<uint32_t>(1, rd32(p + 36));
		s.original_pitch = p[40];
		s.pitch_correction = (int8_t)p[41];
		s.type = rd16(p + 44);
		if (s.type & TYPE_VORBIS) {
			compressed = true;
		}
		shdr.push_back(s);
	}
	if (phdr.size() < 2 || inst.size() < 2 || shdr.empty()) {
		r_error = "SoundFont has no presets";
		return false;
	}
	// 最後の 1 つは終わりの印（EOP / EOI / EOS）
	for (size_t i = 0; i + 1 < phdr.size(); ++i) {
		preset_infos.push_back(Sf2PresetInfo{ phdr[i].name, phdr[i].bank, phdr[i].program });
	}
	std::sort(preset_infos.begin(), preset_infos.end(), [](const Sf2PresetInfo &a, const Sf2PresetInfo &b) {
		return a.bank != b.bank ? a.bank < b.bank : a.program < b.program;
	});
	return true;
}

SamplePtr SoundFont::sample(int p_index, int32_t p_start_ofs, int32_t p_end_ofs, std::string &r_error) {
	const uint64_t key = ((uint64_t)(uint32_t)p_index << 40) ^ ((uint64_t)(uint32_t)p_start_ofs << 20) ^ (uint64_t)(uint32_t)p_end_ofs;
	auto it = sample_cache.find(key);
	if (it != sample_cache.end()) {
		if (SamplePtr s = it->second.lock()) {
			return s;
		}
	}
	const SampleHeader &h = shdr[(size_t)p_index];
	auto out = std::make_shared<SampleData>();
	if (h.type & TYPE_VORBIS) {
		if (h.start >= h.end || h.end > smpl.size()) {
			r_error = "bad compressed sample range: " + h.name;
			return nullptr;
		}
		if (!decode_vorbis(smpl.data() + h.start, h.end - h.start, *out, r_error)) {
			r_error += ": " + h.name;
			return nullptr;
		}
		out->right.clear(); // SF2 の録音は 1 つずつモノラル（ステレオは左右の区画を組にする）
	} else {
		const size_t frames = smpl.size() / 2;
		if (h.start >= h.end || h.end > frames) {
			r_error = "bad sample range: " + h.name;
			return nullptr;
		}
		out->left.resize(h.end - h.start);
		const uint8_t *src = smpl.data() + (size_t)h.start * 2;
		for (size_t i = 0; i < out->left.size(); ++i) {
			out->left[i] = (float)(int16_t)rd16(src + i * 2) / 32768.0f;
		}
		out->rate = (double)h.rate;
	}
	// 区画の開始・終了のずらし
	const int64_t n = (int64_t)out->left.size();
	const int64_t a = std::clamp<int64_t>(p_start_ofs, 0, n - 1);
	const int64_t b = std::clamp<int64_t>(n + p_end_ofs, a + 1, n);
	if (a > 0 || b < n) {
		out->left = std::vector<float>(out->left.begin() + a, out->left.begin() + b);
	}
	SamplePtr ptr = out;
	sample_cache[key] = ptr;
	return ptr;
}

std::vector<SampleZone> SoundFont::preset_zones(int p_bank, int p_program, bool p_one_shot_drums) {
	std::lock_guard<std::mutex> lock(mutex);
	std::vector<SampleZone> zones;
	size_t pi = phdr.size();
	for (size_t i = 0; i + 1 < phdr.size(); ++i) {
		if (phdr[i].bank == p_bank && phdr[i].program == p_program) {
			pi = i;
			break;
		}
	}
	if (pi >= phdr.size()) {
		return zones;
	}
	auto gens_of = [](const std::vector<Bag> &p_bags, const std::vector<Gen> &p_gens, size_t p_bag, GenSet &r_set) {
		const size_t g0 = p_bags[p_bag].gen;
		const size_t g1 = p_bag + 1 < p_bags.size() ? p_bags[p_bag + 1].gen : p_gens.size();
		for (size_t g = g0; g < g1 && g < p_gens.size(); ++g) {
			r_set.put(p_gens[g].oper, p_gens[g].amount);
		}
	};
	std::string err;
	GenSet pglobal;
	const size_t pb0 = phdr[pi].bag, pb1 = std::min<size_t>(phdr[pi + 1].bag, pbag.size());
	for (size_t pb = pb0; pb < pb1; ++pb) {
		GenSet pz;
		gens_of(pbag, pgen, pb, pz);
		if (!pz.set[G_INSTRUMENT]) {
			if (pb == pb0) {
				pglobal = pz; // プリセット全体の値
			}
			continue;
		}
		GenSet p = pglobal;
		for (int o = 0; o < G_COUNT; ++o) {
			if (pz.set[o]) {
				p.put((uint16_t)o, pz.v[o]);
			}
		}
		const size_t ii = (size_t)(uint16_t)p.v[G_INSTRUMENT];
		if (ii + 1 >= inst.size()) {
			continue;
		}
		GenSet iglobal = instrument_defaults();
		const size_t ib0 = inst[ii].bag, ib1 = std::min<size_t>(inst[ii + 1].bag, ibag.size());
		for (size_t ib = ib0; ib < ib1; ++ib) {
			GenSet iz;
			gens_of(ibag, igen, ib, iz);
			if (!iz.set[G_SAMPLE_ID]) {
				if (ib == ib0) {
					for (int o = 0; o < G_COUNT; ++o) {
						if (iz.set[o]) {
							iglobal.put((uint16_t)o, iz.v[o]);
						}
					}
				}
				continue;
			}
			GenSet g = iglobal;
			for (int o = 0; o < G_COUNT; ++o) {
				if (iz.set[o]) {
					g.put((uint16_t)o, iz.v[o]);
				}
			}
			const int si = (int)(uint16_t)g.v[G_SAMPLE_ID];
			if (si < 0 || si >= (int)shdr.size() || (shdr[si].type & TYPE_ROM)) {
				continue;
			}
			SampleZone z;
			z.lokey = std::max(g.lo(G_KEY_RANGE), p.lo(G_KEY_RANGE));
			z.hikey = std::min(g.hi(G_KEY_RANGE), p.hi(G_KEY_RANGE));
			z.lovel = std::max(g.lo(G_VEL_RANGE), p.lo(G_VEL_RANGE));
			z.hivel = std::min(g.hi(G_VEL_RANGE), p.hi(G_VEL_RANGE));
			if (z.lokey > z.hikey || z.lovel > z.hivel) {
				continue;
			}
			// プリセットの値は楽器の値に足す
			int v[G_COUNT];
			for (int o = 0; o < G_COUNT; ++o) {
				v[o] = g.v[o] + (preset_additive(o) && p.set[o] ? p.v[o] : 0);
			}
			const SampleHeader &h = shdr[si];
			const int32_t start_ofs = v[G_START_OFS] + v[G_START_COARSE] * 32768;
			const int32_t end_ofs = v[G_END_OFS] + v[G_END_COARSE] * 32768;
			z.sample = sample(si, start_ofs, end_ofs, err);
			if (!z.sample) {
				continue;
			}
			const int root = v[G_ROOT_KEY] >= 0 ? v[G_ROOT_KEY] : (h.original_pitch <= 127 ? h.original_pitch : 60);
			z.keycenter = root;
			z.tune = (float)v[G_COARSE_TUNE] + (float)(v[G_FINE_TUNE] + h.pitch_correction) / 100.0f;
			z.scale = (float)v[G_SCALE_TUNING] / 100.0f;
			// 音量（cB）。FluidSynth と同じく 0.4 倍して使う（多くの SF2 がその鳴り方に合わせて作られている）
			const double att = std::clamp(v[G_ATTENUATION] * 0.4, 0.0, 1440.0);
			z.gain = (float)std::pow(10.0, -att / 200.0);
			z.pan = std::clamp((float)v[G_PAN] / 500.0f, -1.0f, 1.0f);
			const int mode = v[G_SAMPLE_MODES] & 3;
			z.loop_mode = mode == 1 ? SampleZone::LOOP_ON : mode == 3 ? SampleZone::LOOP_UNTIL_RELEASE : SampleZone::LOOP_NONE;
			// ループの位置: SF2 は smpl 全体での位置、SF3 は録音の先頭からの位置
			const int64_t base = (h.type & TYPE_VORBIS) ? 0 : (int64_t)h.start;
			z.loop_start = (int64_t)h.loop_start - base + v[G_LOOP_START_OFS] + v[G_LOOP_START_COARSE] * 32768 - start_ofs;
			z.loop_end = (int64_t)h.loop_end - base + v[G_LOOP_END_OFS] + v[G_LOOP_END_COARSE] * 32768 - start_ofs;
			if (z.loop_end <= z.loop_start + 1 || z.loop_start < 0 || z.loop_end > z.sample->frames()) {
				z.loop_mode = SampleZone::LOOP_NONE;
			}
			// 鍵盤で変わるホールド・ディケイは、区画の真ん中の鍵盤で決める
			const int mid_key = (z.lokey + z.hikey) / 2;
			z.env = true;
			z.env_delay = tc_to_sec(v[G_DELAY_VOL]);
			z.env_attack = tc_to_sec(v[G_ATTACK_VOL]);
			z.env_hold = tc_to_sec(v[G_HOLD_VOL] + (60 - mid_key) * v[G_KEY_TO_HOLD]);
			z.env_decay = tc_to_sec(v[G_DECAY_VOL] + (60 - mid_key) * v[G_KEY_TO_DECAY]);
			z.env_sustain = (float)std::pow(10.0, -std::clamp(v[G_SUSTAIN_VOL], 0, 1440) / 200.0);
			z.release_sec = std::max(0.005f, tc_to_sec(v[G_RELEASE_VOL]));
			z.exclusive = v[G_EXCLUSIVE];
			z.one_shot = p_one_shot_drums && z.loop_mode == SampleZone::LOOP_NONE;
			zones.push_back(z);
		}
	}
	return zones;
}

} // namespace sfx
