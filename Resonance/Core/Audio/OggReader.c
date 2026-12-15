#include "OggReader.h"
#include <stdlib.h>
#include <ogg/ogg.h>
#include <vorbis/vorbisfile.h>
#include <opus/opusfile.h>

struct RSReader {
    OggVorbis_File vf;
    OggOpusFile *opus;
    int channels;
};

RSReader *rs_open(const char *path, int opus, int channels, int rate) {
    if (!path || channels < 1 || channels > 2) return NULL;
    RSReader *r = calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->channels = channels;
    if (opus) {
        r->opus = op_open_file(path, NULL);
        if (!r->opus) { free(r); return NULL; }
        if (op_link_count(r->opus) != 1 || op_channel_count(r->opus, 0) != channels) {
            rs_close(r);
            return NULL;
        }
    } else {
        if (ov_fopen(path, &r->vf) != 0) { free(r); return NULL; }
        vorbis_info *info = ov_info(&r->vf, 0);
        if (!info || ov_streams(&r->vf) != 1 || info->channels != channels || info->rate != rate) {
            rs_close(r);
            return NULL;
        }
    }
    return r;
}

int rs_read(RSReader *r, int16_t *samples, int frames) {
    if (!r || !samples || frames < 1 || frames > 8192) return -1;
    if (r->opus) return op_read(r->opus, samples, frames * r->channels, NULL);
    int stride = r->channels * 2;
    long bytes = ov_read(&r->vf, (char *)samples, frames * stride, 0, 2, 1, NULL);
    return bytes < 0 ? -1 : (int)(bytes / stride);
}

void rs_close(RSReader *r) {
    if (!r) return;
    if (r->opus) op_free(r->opus);
    else ov_clear(&r->vf);
    free(r);
}
