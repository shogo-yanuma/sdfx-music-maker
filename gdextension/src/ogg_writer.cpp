#include "ogg_writer.h"

#include <vorbis/vorbisenc.h>

#include <algorithm>
#include <cstdlib>
#include <ctime>

namespace sfx {

namespace {

void append_page(const ogg_page &p_page, std::vector<uint8_t> &r_out) {
	r_out.insert(r_out.end(), p_page.header, p_page.header + p_page.header_len);
	r_out.insert(r_out.end(), p_page.body, p_page.body + p_page.body_len);
}

} // namespace

bool encode_ogg_vorbis(const float *p_interleaved, int64_t p_frames, int p_rate, float p_quality,
		std::vector<uint8_t> &r_out, std::string &r_error) {
	r_out.clear();
	vorbis_info vi;
	vorbis_info_init(&vi);
	if (vorbis_encode_init_vbr(&vi, 2, p_rate, std::clamp(p_quality, -0.1f, 1.0f)) != 0) {
		vorbis_info_clear(&vi);
		r_error = "vorbis_encode_init_vbr failed";
		return false;
	}
	vorbis_comment vc;
	vorbis_comment_init(&vc);
	vorbis_comment_add_tag(&vc, "ENCODER", "SDFX Music Maker");

	vorbis_dsp_state vd;
	vorbis_block vb;
	vorbis_analysis_init(&vd, &vi);
	vorbis_block_init(&vd, &vb);

	ogg_stream_state os;
	// シリアル番号は任意（1 ファイルに 1 ストリームなので衝突しない）
	ogg_stream_init(&os, (int)(std::time(nullptr) & 0x7fffffff));

	ogg_packet header, header_comm, header_code;
	vorbis_analysis_headerout(&vd, &vc, &header, &header_comm, &header_code);
	ogg_stream_packetin(&os, &header);
	ogg_stream_packetin(&os, &header_comm);
	ogg_stream_packetin(&os, &header_code);
	ogg_page og;
	while (ogg_stream_flush(&os, &og) != 0) {
		append_page(og, r_out);
	}

	constexpr int64_t BLOCK = 4096;
	ogg_packet op;
	bool eos = false;
	int64_t pos = 0;
	while (!eos) {
		const int64_t n = std::min(BLOCK, p_frames - pos);
		if (n <= 0) {
			vorbis_analysis_wrote(&vd, 0); // 終わり
		} else {
			float **buf = vorbis_analysis_buffer(&vd, (int)n);
			for (int64_t i = 0; i < n; ++i) {
				buf[0][i] = p_interleaved[(pos + i) * 2];
				buf[1][i] = p_interleaved[(pos + i) * 2 + 1];
			}
			vorbis_analysis_wrote(&vd, (int)n);
			pos += n;
		}
		while (vorbis_analysis_blockout(&vd, &vb) == 1) {
			vorbis_analysis(&vb, nullptr);
			vorbis_bitrate_addblock(&vb);
			while (vorbis_bitrate_flushpacket(&vd, &op)) {
				ogg_stream_packetin(&os, &op);
				while (!eos && ogg_stream_pageout(&os, &og) != 0) {
					append_page(og, r_out);
					if (ogg_page_eos(&og)) {
						eos = true;
					}
				}
			}
		}
		if (n <= 0 && !eos) {
			// 残りのページを出し切る
			while (ogg_stream_flush(&os, &og) != 0) {
				append_page(og, r_out);
			}
			eos = true;
		}
	}

	ogg_stream_clear(&os);
	vorbis_block_clear(&vb);
	vorbis_dsp_clear(&vd);
	vorbis_comment_clear(&vc);
	vorbis_info_clear(&vi);
	return true;
}

} // namespace sfx
