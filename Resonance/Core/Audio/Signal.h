#pragma once
#ifdef __OBJC__
@class AVPlayerItem, AVAssetTrack;
typedef struct RSUnit RSUnit;
RSUnit *rs_unit(void);
void rs_release(RSUnit *unit);
int rs_attach(RSUnit *unit, AVPlayerItem *item, AVAssetTrack *track);
void rs_gain(RSUnit *unit, float db);
float rs_status(RSUnit *unit, int field);
void rs_config(RSUnit *,const float *,float,float,int,int);
double rs_response(const float *,double,double);
void rs_capture(RSUnit *,int);
void rs_copy(RSUnit *,float *);
void rs_offline(RSUnit *,float *,int,float);
void rs_fft(const float *,float *);
#endif
