#ifndef RESONANCE_OGG_READER_H
#define RESONANCE_OGG_READER_H
#include <stdint.h>
#include "Signal.h"

typedef struct RSReader RSReader;
RSReader *rs_open(const char *path, int opus, int channels, int rate);
int rs_read(RSReader *reader, int16_t *samples, int frames);
void rs_close(RSReader *reader);
#endif
