// FLAC の読み込み（dr_flac: パブリックドメイン / MIT-0、thirdparty/dr_libs/dr_flac.h）
#include "wav_loader.h"

#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_STDIO
#define DR_FLAC_NO_OGG
#if defined(_MSC_VER)
#pragma warning(push, 0)
#endif
#include "../thirdparty/dr_libs/dr_flac.h"
#if defined(_MSC_VER)
#pragma warning(pop)
#endif

#include <cstring>

namespace sfx {

bool decode_flac(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error) {
	unsigned int channels = 0;
	unsigned int rate = 0;
	drflac_uint64 frames = 0;
	float *pcm = drflac_open_memory_and_read_pcm_frames_f32(p_data, p_size, &channels, &rate, &frames, nullptr);
	if (pcm == nullptr) {
		r_error = "FLAC を読めません";
		return false;
	}
	if (channels == 0 || rate == 0 || frames == 0) {
		drflac_free(pcm, nullptr);
		r_error = "FLAC に音がありません";
		return false;
	}
	r_out.rate = (double)rate;
	r_out.left.resize((size_t)frames);
	if (channels >= 2) {
		r_out.right.resize((size_t)frames);
	} else {
		r_out.right.clear(); // モノラルは left だけ（再生側で両方に使う）
	}
	for (size_t i = 0; i < (size_t)frames; ++i) {
		const float *f = pcm + i * channels;
		r_out.left[i] = f[0];
		if (channels >= 2) {
			r_out.right[i] = f[1];
		}
	}
	drflac_free(pcm, nullptr);
	return true;
}

bool decode_audio(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error) {
	if (p_size >= 4 && std::memcmp(p_data, "fLaC", 4) == 0) {
		return decode_flac(p_data, p_size, r_out, r_error);
	}
	return decode_wav(p_data, p_size, r_out, r_error);
}

} // namespace sfx
