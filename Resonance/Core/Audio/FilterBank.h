#pragma once
#include <math.h>
#include <string.h>
#include <stdatomic.h>

// Ten normalized second-order sections. Controls publish one coherent snapshot.
// Only the audio consumer touches filter state and interpolation counters.
typedef struct { double b0,b1,b2,a1,a2; } SectionEQ;
typedef struct { double x1,x2,y1,y2; } DelayEQ;
typedef struct { float values[40],db,pan,mono,protect; } Controls;
typedef struct {
    SectionEQ eq[10];
    double gain, left, right, mono, safe;
} Shape;
struct RSUnit {
    atomic_int refs;
    _Atomic(float) status[16];
    int channels,planar;
    atomic_bool busy, dirty, capture;
    Controls published,settings;
    DelayEQ z[2][10];
    Shape current,target;
    int ramp,ready;
    _Atomic(float) ring[4096];
    atomic_uint cursor;
};

static SectionEQ design(double rate,const float *v) {
    int type = (int)v[0];
    double hz=v[1],g=v[2],q=v[3];
    if (type<1 || type>5 || hz<10 || hz>=rate*.5 || q<.1 || q>12 ||
        (type<=3 && fabs(g)<.0001)) return (SectionEQ){1};
    double w=2*M_PI*hz/rate,c=cos(w),a=sin(w)/(2*q),A=pow(10,g/40),p=A+1,m=A-1,k=2*sqrt(A)*a;
    double d=1+a;
    if (type==1) {
        d=1+a/A;
        return (SectionEQ){(1+a*A)/d,-2*c/d,(1-a*A)/d,-2*c/d,(1-a/A)/d};
    }
    if (type==2) {
        d=p+m*c+k;
        return (SectionEQ){A*(p-m*c+k)/d,2*A*(m-p*c)/d,A*(p-m*c-k)/d,-2*(m+p*c)/d,(p+m*c-k)/d};
    }
    if (type==3) {
        d=p-m*c+k;
        return (SectionEQ){A*(p+m*c+k)/d,-2*A*(m+p*c)/d,A*(p+m*c-k)/d,2*(m-p*c)/d,(p-m*c-k)/d};
    }
    double b=(1+(type==4?-c:c))/(2*d);
    return (SectionEQ){b,type==4?2*b:-2*b,b,-2*c/d,(1-a)/d};
}

double rs_response(const float *params,double rate,double hz) {
    double w=2*M_PI*hz/rate,c=cos(w),s=sin(w),d=cos(2*w),t=sin(2*w),sum=0;
    for(int i=0;i<10;i++) {
        SectionEQ f=design(rate,params+i*4);
        double num=hypot(f.b0+f.b1*c+f.b2*d,f.b1*s+f.b2*t);
        double den=hypot(1+f.a1*c+f.a2*d,f.a1*s+f.a2*t);
        sum+=20*log10(fmax(1e-10,num/den));
    }
    return sum;
}
void rs_config(RSUnit *u,const float *p,float db,float pan,int mono,int protect) {
    while(atomic_exchange(&u->busy,true)) {} // control thread only
    memcpy(u->published.values,p,40*sizeof(float));
    u->published.db=db; u->published.pan=pan;
    u->published.mono=mono; u->published.protect=protect;
    u->dirty=true;
    u->busy=false;
}
void rs_capture(RSUnit *u,int on) { u->capture=on; }
void rs_copy(RSUnit *u,float *samples) {
    unsigned end=atomic_load(&u->cursor);
    for(unsigned i=0;i<2048;i++) samples[i]=atomic_load_explicit(&u->ring[(end-2048+i)&4095],memory_order_relaxed);
}
static void syncBank(RSUnit *u,double rate) {
    if (u->ready && !u->dirty) return;
    if (atomic_exchange(&u->busy,true)) return;
    u->settings=u->published; u->dirty=false; u->busy=false;
    Controls v=u->settings;
    Shape *s=&u->target;
    s->gain=pow(10,v.db/20);
    s->left=1-fmax(0,v.pan); s->right=1+fmin(0,v.pan);
    s->mono=v.mono; s->safe=v.protect;
    for(int i=0;i<10;i++) s->eq[i]=design(rate,v.values+i*4);
    if (!u->ready) { u->current=*s; u->ready=1; u->ramp=0; }
    else u->ramp=(int)(rate*.025);
    u->status[11]=v.db;
}
static inline double filterSample(DelayEQ *z,SectionEQ f,double x) {
    double y=f.b0*x+f.b1*z->x1+f.b2*z->x2-f.a1*z->y1-f.a2*z->y2;
    z->x2=z->x1; z->x1=x; z->y2=z->y1; z->y1=fabs(y)<1e-24?0:y;
    return y;
}
static void renderBank(RSUnit *u,float *l,float *r,int step,int count) {
    syncBank(u,u->status[0]);
    if (!u->ready) return;
    Shape *s=&u->current;
    float before=0,after=0,raw=0,peak[2]={0};
    double energy[2]={0};
    int capture=u->capture;
    unsigned pos=u->cursor;
    for(int i=0;i<count;i++) {
        if (u->ramp>0) {
            double f=1.0/u->ramp--;
#define MORPH(x) s->x+=(u->target.x-s->x)*f
            MORPH(gain); MORPH(left); MORPH(right); MORPH(mono); MORPH(safe);
            for(int j=0;j<10;j++) {
                MORPH(eq[j].b0); MORPH(eq[j].b1); MORPH(eq[j].b2); MORPH(eq[j].a1); MORPH(eq[j].a2);
            }
#undef MORPH
        }
        double x[2]={l[i*step],r?r[i*step]:0};
        if(r) {
            double mix=(x[0]+x[1])*.5;
            x[0]+=(mix-x[0])*s->mono; x[1]+=(mix-x[1])*s->mono;
        }
        for(int ch=0;ch<(r?2:1);ch++) {
            before=fmax(before,fabs(x[ch]));
            double y=x[ch]*s->gain;
            for(int j=0;j<10;j++) y=filterSample(&u->z[ch][j],s->eq[j],y);
            if(r) y*=ch?s->right:s->left;
            raw=fmax(raw,fabs(y));
            if(s->safe>0 && fabs(y)>.88) {
                double soft=copysign(.88+.11*tanh((fabs(y)-.88)/.11),y);
                y+=(soft-y)*s->safe;
            }
            x[ch]=y;
            peak[ch]=fmax(peak[ch],fabs(y)); energy[ch]+=y*y;
            after=fmax(after,fabs(y));
            (ch?r:l)[i*step]=y;
        }
        if(capture) atomic_store_explicit(&u->ring[pos++&4095],r?(x[0]+x[1])*.5:x[0],memory_order_relaxed);
    }
    if(capture) u->cursor=pos;
    u->status[1]=before; u->status[2]=after; u->status[3]=u->status[3]+count;
    u->status[5]=peak[0]; u->status[6]=peak[1];
    u->status[7]=sqrt(energy[0]/count); u->status[8]=sqrt(energy[1]/count);
    u->status[9]=raw; if(raw>1) u->status[10]=1;
}
void rs_offline(RSUnit *u,float *samples,int count,float rate) {
    u->status[0]=rate; renderBank(u,samples,NULL,1,count);
}
