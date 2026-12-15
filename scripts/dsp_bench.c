#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <time.h>
typedef struct RSUnit RSUnit;
#include "../Resonance/Core/Audio/FilterBank.h"
static int check_controls(void) {
    RSUnit u = {0};
    float p[40] = {0}, x[1201];
    for (int i=0; i<1201; i++) x[i]=.25f;
    rs_config(&u,p,0,0,0,0);
    rs_offline(&u,x,1,48000);
    rs_config(&u,p,-6,0,0,0);
    rs_offline(&u,x,1201,48000);
    const double goal=.25*pow(10,-6.0/20);
    for (int i=0; i<1200; i++) {
        double expected=.25+(goal-.25)*(i+1)/1200;
        if (!isfinite(x[i]) || fabs(x[i]-expected)>1e-6) return 6;
    }
    if (x[1200]!=x[1199]) return 7;
    printf("48 kHz ramp 1200 frames: %.7f -> %.7f\n",x[0],x[1199]);

    RSUnit pair = {0};
    float stereo[] = {.75f,-.25f,.5f,.5f};
    pair.status[0]=44100;
    rs_config(&pair,p,0,.5f,1,0);
    renderBank(&pair,stereo,stereo+1,2,2);
    if (stereo[0]!=.125f || stereo[1]!=.25f || stereo[2]!=.25f || stereo[3]!=.5f) return 8;
    printf("mono and pan interleaved: %.3f %.3f %.3f %.3f\n",stereo[0],stereo[1],stereo[2],stereo[3]);

    RSUnit limited = {0};
    float hot[]={.95f,-.95f,0};
    rs_config(&limited,p,6,0,0,1);
    rs_offline(&limited,hot,3,48000);
    printf("soft guard raw %.7f output %.7f, clip flag %.0f\n",limited.status[9],hot[0],limited.status[10]);
    if (hot[0]<=.88f || hot[0]>=1 || hot[0]!=-hot[1] || hot[2]!=0 || limited.status[10]!=1) return 9;

    RSUnit lowRate = {0};
    p[0]=1; p[1]=16000; p[2]=12; p[3]=1;
    float pulse[]={1,0,0,0};
    rs_config(&lowRate,p,0,0,0,0);
    rs_offline(&lowRate,pulse,4,32000);
    if (pulse[0]!=1 || pulse[1]!=0 || pulse[2]!=0 || pulse[3]!=0) return 10;
    puts("Nyquist 16 kHz at 32 kHz: bypass");
    return 0;
}

static int compare(void) {
    RSUnit u={0};
    float p[40]={0},v[48000],orig[48000];
    for(int i=0;i<48000;i++)orig[i]=.08*(sin(2*M_PI*250*i/48000)+sin(2*M_PI*1000*i/48000)+sin(2*M_PI*4000*i/48000));
    for(int n=0;n<4;n++){
        p[20]=n==1;p[21]=1000;p[22]=6;p[23]=1.414;
        rs_config(&u,p,n==2?-4:0,0,0,0);
        memcpy(v,orig,sizeof(v));
        rs_offline(&u,v,48000,48000);
        if(n==0 && memcmp(orig,v,sizeof(v)))return 4;
        double origRMS=0,actual=0;
        for(int i=24000;i<48000;i++){
            origRMS+=orig[i]*orig[i];
            actual+=v[i]*v[i];
        }
        double db=10*log10(actual/origRMS);
        printf("A/B section %d rms change %.6f dB\n",n,db);
        if(fabs(db-(n==1?10*log10((2+pow(10,.6))/3):n==2?-4:0))>.1)return 5;
    }
    return 0;
}
int main(void) {
    RSUnit u={0},a={0},b={0};
    float p[40]={0},base[48000],tone[48000],out[48000];
    const double hz[]={31,62,125,250,500,1000,2000,4000,8000,16000};
    for(int j=0;j<10;j++){
        if(j) p[(j-1)*4]=0;
        p[j*4]=1;p[j*4+1]=hz[j];p[j*4+2]=6;p[j*4+3]=1.414;
        rs_config(&u,p,0,0,0,0);
        for(int i=0;i<48000;i++) base[i]=tone[i]=.1*sin(2*M_PI*i*hz[j]/48000);
        rs_offline(&u,tone,48000,48000);
        double x=0,y=0;
        for(int i=24000;i<48000;i++){x+=base[i]*base[i];y+=tone[i]*tone[i];}
        printf("center %.0f Hz gain %.8f dB\n",hz[j],10*log10(y/x));
        if(fabs(10*log10(y/x)-6)>.05) return 2;
    }
    for(int j=0;j<10;j++)p[j*4]=1;
    rs_config(&a,p,-6,0,0,1);rs_config(&b,p,-6,0,0,1);
    for(int i=0;i<48000;i++)base[i]=out[i]=tone[i]=.23*cos(2*M_PI*i*1001/48000);
    rs_offline(&a,tone,48000,48000);
    rs_offline(&b,out,23333,48000);rs_offline(&b,out+23333,24667,48000);
    printf("split PCM diff %d; state bytes %d; +6 all combined 1k %.6f\n",memcmp(tone,out,sizeof(out)),(int)sizeof(a),rs_response(p,48000,1000));
    if(memcmp(tone,out,sizeof(out))) return 3;
    clock_t start=clock();
    for(int n=0;n<60;n++){
        memcpy(tone,base,sizeof(base));
        memcpy(out,base,sizeof(base));
        renderBank(&a,tone,out,1,48000);
    }
    printf("60s stereo compute %.3fs\n",(double)(clock()-start)/CLOCKS_PER_SEC);
    for(int i=0;i<=4;i++){
        double t=i/4.0;
        printf("fade %.2f same-phase linear %.6f equal-power %.6f\n",t,(1-t)+t,cos(t*M_PI/2)+sin(t*M_PI/2));
    }
    int controls = check_controls();
    return controls ? controls : compare();
}
