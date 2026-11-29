#include "wav_loader.h"

#include <cstring>

namespace sfx {

namespace {

uint16_t rd16(const uint8_t *p) {
	return (uint16_t)(p[0] | (p[1] << 8));
}

uint32_t rd32(const uint8_t *p) {
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

float read_sample(const uint8_t *p, int p_bits, bool p_float) {
	if (p_float) {
		float f;
		std::memcpy(&f, p, 4);
		return f;
	}
	switch (p_bits) {
		case 8:
			return ((int)p[0] - 128) / 128.0f;
		case 16:
			return (int16_t)rd16(p) / 32768.0f;
		case 24: {
			int32_t v = (int32_t)((uint32_t)p[0] << 8 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 24) >> 8;
			return v / 8388608.0f;
		}
		case 32:
			return (int32_t)rd32(p) / 2147483648.0f;
	}
	return 0.0f;
}

} // namespace

bool decode_wav(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error) {
	if (p_size < 12 || std::memcmp(p_data, "RIFF", 4) != 0 || std::memcmp(p_data + 8, "WAVE", 4) != 0) {
		r_error = "not a RIFF/WAVE file";
		return false;
	}

	int format = 0, channels = 0, bits = 0;
	uint32_t rate = 0;
	const uint8_t *data = nullptr;
	size_t data_size = 0;

	size_t pos = 12;
	while (pos + 8 <= p_size) {
		const uint8_t *chunk = p_data + pos;
		const uint32_t size = rd32(chunk + 4);
		const uint8_t *body = chunk + 8;
		const size_t avail = p_size - (pos + 8);
		const size_t body_size = size <= avail ? size : avail;

		if (std::memcmp(chunk, "fmt ", 4) == 0 && body_size >= 16) {
			format = rd16(body);
			channels = rd16(body + 2);
			rate = rd32(body + 4);
			bits = rd16(body + 14);
			if (format == 0xFFFE && body_size >= 26) {
				format = rd16(body + 24); // SubFormat GUID の先頭 2byte
			}
		} else if (std::memcmp(chunk, "data", 4) == 0) {
			data = body;
			data_size = body_size;
		}
		pos += 8 + size + (size & 1);
	}

	if (!data || channels <= 0 || rate == 0) {
		r_error = "missing fmt or data chunk";
		return false;
	}
	const bool is_float = format == 3;
	if (!(format == 1 || is_float) || (is_float && bits != 32) ||
			(!is_float && bits != 8 && bits != 16 && bits != 24 && bits != 32)) {
		r_error = "unsupported format (format=" + std::to_string(format) + ", bits=" + std::to_string(bits) + ")";
		return false;
	}

	const int bytes = bits / 8;
	const size_t frame_bytes = (size_t)bytes * channels;
	const size_t frames = data_size / frame_bytes;

	r_out.rate = rate;
	r_out.left.resize(frames);
	if (channels >= 2) {
		r_out.right.resize(frames);
	} else {
		r_out.right.clear(); // モノラルは left だけ（再生側で両方に使う）
	}
	for (size_t i = 0; i < frames; ++i) {
		const uint8_t *f = data + i * frame_bytes;
		r_out.left[i] = read_sample(f, bits, is_float);
		if (channels >= 2) {
			r_out.right[i] = read_sample(f + bytes, bits, is_float);
		}
	}
	return true;
}

} // namespace sfx
