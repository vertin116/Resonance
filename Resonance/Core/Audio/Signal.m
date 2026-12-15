#import <AVFoundation/AVFoundation.h>
#import <MediaToolbox/MediaToolbox.h>
#import <stdatomic.h>
#import <Accelerate/Accelerate.h>

// Analysis thread only. Normalize coherent amplitude for the periodic Hann window.
void rs_fft(const float *input,float *out) {
    float samples[2048], window[2048], real[1024], imag[1024];
    FFTSetup setup=vDSP_create_fftsetup(11,kFFTRadix2);
    if (!setup) return;
    vDSP_hann_window(window,2048,vDSP_HANN_DENORM);
    vDSP_vmul(input,1,window,1,samples,1,2048);
    DSPSplitComplex z={real,imag};
    vDSP_ctoz((const DSPComplex *)samples,2,&z,1,1024);
    vDSP_fft_zrip(setup,&z,1,11,FFT_FORWARD);
    imag[0]=0;
    vDSP_zvabs(&z,1,out,1,1024);
    float scale=1.0f/1024;
    vDSP_vsmul(out,1,&scale,out,1,1024);
    out[0]*=.5;
    vDSP_destroy_fftsetup(setup);
}
#import "Signal.h"

#include <stdbool.h>
#include "FilterBank.h"
RSUnit *rs_unit(void) {
    RSUnit *u = calloc(1,sizeof(*u));
    if (u) { u->refs = 1; u->dirty = true; }
    return u;
}
void rs_release(RSUnit *u) {
    if (atomic_fetch_sub(&u->refs,1)==1) free(u);
}
void rs_gain(RSUnit *u,float db) { float p[40]={0}; rs_config(u,p,db,0,0,0); }
float rs_status(RSUnit *u,int field) { return u->status[field]; }
static void initializeTap(MTAudioProcessingTapRef tap,void *context,void **storage) {
    RSUnit *u = context;
    atomic_fetch_add(&u->refs,1);
    *storage = context;
}
static void finalizeTap(MTAudioProcessingTapRef tap) { rs_release(MTAudioProcessingTapGetStorage(tap)); }
static void prepareTap(MTAudioProcessingTapRef tap,CMItemCount frames,const AudioStreamBasicDescription *fmt) {
    RSUnit *u = MTAudioProcessingTapGetStorage(tap);
    memset(u->z,0,sizeof(u->z)); u->ready=0;
    u->channels = fmt->mChannelsPerFrame;
    u->planar = !!(fmt->mFormatFlags & kAudioFormatFlagIsNonInterleaved);
    u->status[0] = fmt->mFormatID == kAudioFormatLinearPCM && fmt->mBitsPerChannel == 32 &&
        (fmt->mFormatFlags & kAudioFormatFlagIsFloat) && u->channels >= 1 && u->channels <= 2 ? fmt->mSampleRate : -1;
    u->status[4] = u->channels;
}
static void unprepareTap(MTAudioProcessingTapRef tap) {
    RSUnit *u = MTAudioProcessingTapGetStorage(tap);
    u->status[0] = 0;
}
static void processTap(MTAudioProcessingTapRef tap,CMItemCount requested,MTAudioProcessingTapFlags flags,
                       AudioBufferList *list,CMItemCount *count,MTAudioProcessingTapFlags *outFlags) {
    if (MTAudioProcessingTapGetSourceAudio(tap,requested,list,outFlags,NULL,count) != noErr) { *count = 0; return; }
    RSUnit *u = MTAudioProcessingTapGetStorage(tap);
    if (*count <= 0 || u->status[0] <= 0) return;
    int expected=u->planar?u->channels:1;
    int step=u->planar?1:u->channels;
    if(list->mNumberBuffers!=expected) { u->status[0]=-1; return; }
    for(int b=0;b<expected;b++) {
        AudioBuffer buffer=list->mBuffers[b];
        if(!buffer.mData || buffer.mDataByteSize<*count*step*sizeof(float)) return;
    }
    if (*outFlags & kMTAudioProcessingTapFlag_StartOfStream) memset(u->z,0,sizeof(u->z));
    float *left=list->mBuffers[0].mData;
    float *right=u->channels==1 ? NULL : (u->planar ? list->mBuffers[1].mData : left+1);
    renderBank(u,left,right,step,(int)*count);
}
int rs_attach(RSUnit *u,AVPlayerItem *item,AVAssetTrack *track) {
    MTAudioProcessingTapCallbacks callbacks = {kMTAudioProcessingTapCallbacksVersion_0,u,initializeTap,finalizeTap,prepareTap,unprepareTap,processTap};
    MTAudioProcessingTapRef tap = NULL;
    if (MTAudioProcessingTapCreate(NULL,&callbacks,kMTAudioProcessingTapCreationFlag_PostEffects,&tap) != noErr) return 0;
    AVMutableAudioMixInputParameters *params = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    params.audioTapProcessor = tap;
    CFRelease(tap);
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[params];
    item.audioMix = mix;
    return 1;
}
