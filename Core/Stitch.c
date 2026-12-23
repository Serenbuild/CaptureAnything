#include "Stitch.h"
#include <stdlib.h>
#include <string.h>
#include <limits.h>

#define COLS 80
#define MAX_PIXELS (16*1024*1024)
struct SAStitch {
    int w,h,length,capacity;
    uint8_t *pixels,*prior,*sample;
};
static int min_i(int a,int b){return a<b?a:b;}
static int max_i(int a,int b){return a>b?a:b;}

SAStitch *sa_new(int w,int h){
    if(w<96 || h<128 || w>16384 || h>16384 || w>MAX_PIXELS/h) return NULL;
    SAStitch *s=calloc(1,sizeof(*s));
    if(!s) return NULL;
    s->w=w; s->h=h;
    s->prior=malloc((size_t)h*COLS);
    s->sample=malloc((size_t)h*COLS);
    if(!s->prior || !s->sample){sa_free(s);return NULL;}
    return s;
}
int sa_height(const SAStitch *s){return s?s->length:0;}
void sa_free(SAStitch *s){
    if(s){ free(s->pixels); free(s->prior); free(s->sample); free(s); }
}
uint8_t *sa_take(SAStitch *s){
    if(!s) return NULL;
    uint8_t *p=s->pixels;
    s->pixels=NULL; s->capacity=s->length=0;
    return p;
}
static void sample_rows(SAStitch *s,const uint8_t *data){
    for(int y=0;y<s->h;y++){
        for(int i=0;i<COLS;i++){
            int x=(2*i+3)*s->w/(2*COLS+4);
            const uint8_t *p=data+4*(y*s->w+x);
            s->sample[y*COLS+i]=(uint8_t)((p[0]+2*p[1]+p[2])/4);
        }
    }
}
/* Saturate outliers so a hovering link or blinking caret cannot dominate. */
static int row_cost(const uint8_t *a,const uint8_t *b,int step){
    int sum=0;
    for(int x=0;x<COLS;x+=step) sum+=min_i(40,abs(a[x]-b[x]));
    return sum;
}
typedef struct { int shift,cost; } Match;
/* Score the central overlap in both directions, leaving space for sticky UI.
   A coarse pass finds candidates, then a full-width pass verifies the winner. */
static int offset(SAStitch *s){
    const uint8_t *a=s->prior,*b=s->sample;
    int h=s->h,changed=0;
    for(int i=0;i<h*COLS;i++) changed+=abs(a[i]-b[i])>12;
    if(changed<max_i(4,h*COLS/2500)) return 0;

    Match best={0,INT_MAX},second={0,INT_MAX};
    int trim=h/7, limit=h*3/5;
    for(int d=-limit;d<=limit;d++){
        int lo=trim+max_i(0,-d),hi=h-trim-max_i(d,0);
        int step=max_i(1,(hi-lo)/100),cost=0,n=0;
        for(int y=lo;y<hi;y+=step){
            cost+=row_cost(a+(y+d)*COLS,b+y*COLS,2);
            n++;
        }
        cost=cost*100/(n*(COLS/2));
        if(cost<best.cost){second=best; best=(Match){d,cost};}
        else if(cost<second.cost) second=(Match){d,cost};
    }
    if(!best.shift) return best.cost<35?0:-1;
    if(best.cost>220 || second.cost<=best.cost+max_i(3,best.cost/6)) return -1;
    int d=best.shift,lo=trim+max_i(0,-d),hi=h-trim-max_i(d,0);
    int residual=0,signal=0,evidence=0,poor=0;
    for(int y=lo;y<hi;y++){
        int fitted=row_cost(a+(y+d)*COLS,b+y*COLS,1);
        int raw=row_cost(a+y*COLS,b+y*COLS,1);
        residual+=fitted; signal+=raw;
        evidence+=raw>fitted+COLS;
        poor+=fitted>6*COLS;
    }
    if(evidence<max_i(4,(hi-lo)/45) || poor*12>hi-lo ||
       residual*3>signal || residual>2*(hi-lo)*COLS) return -1;
    return d<0?-3:d;
}
int sa_push(SAStitch *s,const uint8_t *p,size_t count){
    if(!s || !p || count!=(size_t)s->w*s->h*4) return -4;
    sample_rows(s,p);
    int d=s->length?offset(s):s->h;
    if(d<=0) return d;
    int next=s->length+d,maximum=min_i(30000,MAX_PIXELS/s->w);
    if(next>maximum) return -2;
    size_t stride=(size_t)s->w*4;
    if(s->capacity<next){
        int rows=min_i(maximum,max_i(next,s->capacity+s->capacity/2));
        uint8_t *new_pixels=realloc(s->pixels,rows*stride);
        if(!new_pixels) return -4;
        s->capacity=rows; s->pixels=new_pixels;
    }
    /* Overwrite the trailing half of the overlap. This keeps the original
       header once and replaces the previous footer with actual content. */
    int cut=(s->h-d)/2;
    memcpy(s->pixels+(next-s->h+cut)*stride,p+cut*stride,(s->h-cut)*stride);
    s->length=next;
    uint8_t *t=s->prior; s->prior=s->sample; s->sample=t;
    return d;
}
