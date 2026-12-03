/* One-channel 8 kHz little-endian float PCM -> position of dry-track zero in video seconds. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <float.h>
#include <string.h>
#define B 7
#define H 160
typedef struct { float band[B]; } Frame;
typedef struct { Frame *f; int n; } Track;

static Track features(const char *path) {
    Track t = {0}; FILE *file = fopen(path, "rb"); if (!file) return t;
    fseek(file,0,SEEK_END); long bytes=ftell(file); rewind(file);
    if (bytes < 20*H*4 || bytes > 8000L*4*60*90) { fclose(file); return t; }
    t.n=(int)(bytes/(4*H)); t.f=calloc((size_t)t.n,sizeof(Frame));
    if (!t.f) { fclose(file); t.n=0; return t; }
    const float freq[B]={160,290,490,780,1180,1790,2780};
    double low[B]={0}, a[B], prev[B]={0}, avg[B]={0}, var[B]={0};
    for(int b=0;b<B;b++) a[b]=1-exp(-6.2831853*freq[b]/8000.);
    for(int i=0;i<t.n;i++) {
        float pcm[H]; double energy[B]={0};
        if(fread(pcm,4,H,file)!=H){t.n=i;break;}
        for(int j=0;j<H;j++) {
            double last=0, s=isfinite(pcm[j])?pcm[j]:0;
            for(int b=0;b<B;b++) {
                low[b]+=a[b]*(s-low[b]); double v=low[b]-last; last=low[b]; energy[b]+=v*v;
            }
        }
        for(int b=0;b<B;b++) {
            double x=log(energy[b]/H+1e-9), diff=i?x-prev[b]:0; prev[b]=x;
            double value=fmax(-3.,fmin(3.,diff)); t.f[i].band[b]=(float)value;
            avg[b]+=value; var[b]+=value*value;
        }
    }
    fclose(file);
    for(int b=0;b<B;b++) {
        double mean=avg[b]/t.n, sd=sqrt(fmax(.0001,var[b]/t.n-mean*mean));
        for(int i=0;i<t.n;i++) t.f[i].band[b]=(float)fmax(-3.,fmin(3.,(t.f[i].band[b]-mean)/sd));
    }
    return t;
}
static double match(const Track *phone,const Track *dry,int lag,int start,int end,int step) {
    int from=start> -lag?start:-lag, to=end<phone->n-lag?end:phone->n-lag;
    if(to-from<40)return -1;
    double xy=0,xx=0,yy=0;
    for(int i=from;i<to;i+=step)for(int b=0;b<B;b++){
        double x=phone->f[i+lag].band[b],y=dry->f[i].band[b]; xy+=x*y; xx+=x*x; yy+=y*y;
    }
    return xy/sqrt(fmax(.000001,xx*yy));
}
int main(int argc,char **argv) {
    if(argc!=3)return 2; Track p=features(argv[1]), d=features(argv[2]);
    if(!p.n || !d.n){free(p.f);free(d.f);return 3;}
    int shorter=p.n<d.n?p.n:d.n, min=shorter<100?shorter*8/10:shorter/2;
    if(min<100 && shorter>=100)min=100;
    if(min>250)min=250;
    int lo=min-d.n,hi=p.n-min,n=hi-lo+1;
    double *scores=malloc(sizeof(double)*(size_t)n); if(!scores)return 4;
    double top=-2, second=-2; int pos=0;
    for(int lag=lo;lag<=hi;lag++) {
        int a=lag<0?-lag:0, z=(p.n-lag<d.n?p.n-lag:d.n);
        int stride=(z-a)/160; if(stride<1)stride=1;
        double s=match(&p,&d,lag,a,z,stride);
        /* Longer overlap supplies stronger evidence, without penalizing a standalone chorus. */
        if(z-a<shorter/3 && z-a<500)s*=.88;
        scores[lag-lo]=s;
        if(s>top){top=s;pos=lag;}
    }
    for(int k=0;k<n;k++)if(abs(lo+k-pos)>16 && scores[k]>second)second=scores[k];
    int a=pos<0?-pos:0,z=p.n-pos<d.n?p.n-pos:d.n;
    int half=(a+z)/2, shift[2]={0,0}; double local[2]={0,0};
    for(int h=0;h<2;h++){double best=-2;for(int j=-6;j<=6;j++){
        double s=match(&p,&d,pos+j,h?half:a,h?z:half,1);
        if(s>best){best=s;shift[h]=j;}
    }local[h]=best;}
    int reliable=shorter>=100 && top>.19 && top-second>.065 && local[0]>.13 && local[1]>.13 && abs(shift[0]-shift[1])<=2;
    printf("{\"offset\":%.6f,\"score\":%.4f,\"gap\":%.4f,\"reliable\":%s}\n",pos*.02,top,top-second,reliable?"true":"false");
    free(scores);free(d.f);free(p.f);return 0;
}
