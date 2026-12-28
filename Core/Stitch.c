#include "Stitch.h"
#include <stdlib.h>
#include <string.h>
#include <limits.h>

#define COLS 80
/* Largest single frame, and the tallest image a session will build. */
#define MAX_PIXELS (16*1024*1024)
#define MAX_ROWS 80000
/* Wide captures reach this before the row limit. Annotating and encoding the
   result needs a few times as much again. */
#define MAX_BYTES (512L*1024*1024)
struct SAStitch {
    int w,h,length,capacity;
    uint8_t *pixels,*prior,*sample,*last;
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
    s->last=malloc((size_t)w*h*4);
    if(!s->prior || !s->sample || !s->last){sa_free(s);return NULL;}
    return s;
}
int sa_height(const SAStitch *s){return s?s->length:0;}
void sa_free(SAStitch *s){
    if(s){ free(s->pixels); free(s->prior); free(s->sample); free(s->last); free(s); }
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
static int row_cost(const uint8_t *a,const uint8_t *b,const int *cols,int n,int step){
    int sum=0;
    for(int i=0;i<n;i+=step) sum+=min_i(40,abs(a[cols[i]]-b[cols[i]]));
    return sum;
}
typedef struct { int shift,cost; } Match;

/* Columns that never change (fixed sidebars, page margins) would outvote the
   scrolling content, so matching only looks at the ones that moved. */
static int moving_columns(const uint8_t *a,const uint8_t *b,int h,int *cols){
    int n=0;
    for(int x=0;x<COLS;x++){
        int changed=0;
        for(int y=0;y<h;y++) changed+=abs(a[y*COLS+x]-b[y*COLS+x])>12;
        if(changed>h/50) cols[n++]=x;
    }
    return n;
}
/* Rows that stay put at the top or bottom: browser chrome, sticky headers and
   footers. At most two fifths of the frame from either edge. */
static int still_rows(const uint8_t *a,const uint8_t *b,int h,const int *cols,int n,int from,int direction){
    int count=0;
    for(int y=from;count<h*2/5;y+=direction,count++)
        if(row_cost(a+y*COLS,b+y*COLS,cols,n,1)>n) break;
    return count;
}
/* An overlap whose rows are all alike, such as blank space, fits anywhere. It
   cannot be the answer, only cast doubt on a weak one. The edge of something may
   show at one end, so either end may set what "alike" means. */
static int alike(const uint8_t *b,int lo,int hi,int to,const int *cols,int n){
    int most=max_i(4,(hi-lo)/45),step=max_i(1,(hi-lo)/160),differ=0;
    for(int y=lo;y<hi;y+=step)
        if(row_cost(b+to*COLS,b+y*COLS,cols,n,1)>n && (differ+=step)>=most) return 0;
    return 1;
}
static int plain(const uint8_t *b,int lo,int hi,const int *cols,int n){
    return alike(b,lo,hi,lo,cols,n) || alike(b,lo,hi,hi-1,cols,n);
}
/* Score the overlap of the moving band in both directions. A coarse pass finds
   candidates, then a full pass verifies the winner. */
static int offset(const uint8_t *a,const uint8_t *b,int h,int *top_out,int *bottom_out,int *shift){
    int changed=0;
    for(int i=0;i<h*COLS;i++) changed+=abs(a[i]-b[i])>12;
    if(changed<max_i(4,h*COLS/2500)) return 0;

    int cols[COLS],n=moving_columns(a,b,h,cols);
    if(n<4) return 0;
    int top=still_rows(a,b,h,cols,n,0,1),bottom=still_rows(a,b,h,cols,n,h-1,-1);
    int band=h-top-bottom;
    if(band<h/4) return -1;
    *top_out=top; *bottom_out=bottom;

    int limit=band-max_i(48,h/8);
    if(limit<1) return -1;
    int *costs=malloc(sizeof(int)*(size_t)(2*limit+1));
    if(!costs) return -5;
    Match best={0,INT_MAX};
    int blank=INT_MAX;
    for(int d=-limit;d<=limit;d++){
        int lo=top+max_i(0,-d),hi=h-bottom-max_i(d,0);
        int step=max_i(1,(hi-lo)/160),cost=0,rows=0;
        for(int y=lo;y<hi;y+=step){
            cost+=row_cost(a+(y+d)*COLS,b+y*COLS,cols,n,1);
            rows++;
        }
        cost=cost*100/(rows*n);
        /* Only good scores matter below, so only those need the closer look. */
        if(d && cost<=310 && plain(b,lo,hi,cols,n)){blank=min_i(blank,cost);cost=INT_MAX;}
        costs[d+limit]=cost;
        if(cost<best.cost) best=(Match){d,cost};
    }
    /* Neighbouring shifts of soft edges look alike; only a distant rival makes
       the answer ambiguous. */
    int rival=INT_MAX;
    for(int d=-limit;d<=limit;d++)
        if(abs(d-best.shift)>2 && costs[d+limit]<rival) rival=costs[d+limit];
    free(costs);
    if(!best.shift) return best.cost<35?0:-1;
    int margin=best.cost+max_i(3,best.cost/6);
    if(best.cost>260 || rival<=margin) return -1;

    /* The coarse pass skips rows, so where rows repeat in pairs it can settle a
       row or two off. Compare the immediate neighbours in full. */
    int d=best.shift;
    long closest=LONG_MAX;
    for(int i=0;i<5;i++){
        int near=best.shift+(i&1?-(i+1)/2:i/2);
        if(!near || abs(near)>limit) continue;
        int from=top+max_i(0,-near),to=h-bottom-max_i(near,0);
        long cost=0;
        for(int y=from;y<to;y++) cost+=row_cost(a+(y+near)*COLS,b+y*COLS,cols,n,1);
        cost=cost*100/(to-from);
        if(cost<closest){closest=cost;d=near;}
    }
    int lo=top+max_i(0,-d),hi=h-bottom-max_i(d,0);
    long residual=0,signal=0;
    int evidence=0,poor=0,detail=0,missed=0;
    for(int y=lo;y<hi;y++){
        int fitted=row_cost(a+(y+d)*COLS,b+y*COLS,cols,n,1);
        int raw=row_cost(a+y*COLS,b+y*COLS,cols,n,1);
        residual+=fitted; signal+=raw;
        evidence+=raw>fitted+n;
        poor+=fitted>6*n;
        missed+=fitted>n;
        detail+=y>lo && row_cost(b+(y-1)*COLS,b+y*COLS,cols,n,1)>n;
    }
    /* The true overlap may be the blank one. Rule that out only when there is
       plenty to compare and practically all of it agrees. */
    if(blank<=margin && (detail<12 || missed*8>detail)) return -1;
    if(evidence<max_i(4,(hi-lo)/45) || poor*10>hi-lo ||
       residual*3>signal || residual>3L*(hi-lo)*n) return -1;
    *shift=d;
    return d<0?-3:d;
}
static int gap(const uint8_t *p,const uint8_t *q){
    return max_i(abs(p[0]-q[0]),max_i(abs(p[1]-q[1]),abs(p[2]-q[2])));
}
/* Brightness and two colour differences: any two colours differ in one of them. */
static int tone(const uint8_t *p,int kind){
    int b=p[0],g=p[1],r=p[2];
    return kind==0?(b+2*g+r)/4:kind==1?(r-b)/2+128:(r+b-2*g)/4+128;
}
/* Second look when the coarse samples show no movement: they miss text narrower
   than a few of their columns, faint text, and colours of equal brightness. Only
   the pixel columns that changed are sampled, in the tone that changed most, with
   the contrast raised. The shift must then hold for whole rows of real pixels, so
   an animation beside or on top of a still page is not taken for scrolling. */
static int refine(const SAStitch *s,const uint8_t *data,int *top,int *bottom,int *shift){
    int w=s->w,h=s->h,n=0,first=-1,final=-1,parts=0,result=0;
    size_t stride=(size_t)w*4;
    if(!memcmp(s->last,data,stride*h)) return 0;
    int *cols=calloc((size_t)w,sizeof(int));
    uint8_t *a=malloc((size_t)h*COLS),*b=malloc((size_t)h*COLS);
    if(!cols || !a || !b){result=-5;goto done;}
    for(int y=0;y<h;y++){
        const uint8_t *p=s->last+y*stride,*q=data+y*stride;
        if(!memcmp(p,q,stride)) continue;
        int changed=0;
        for(int x=0;x<w;x++) if(gap(p+4*x,q+4*x)>3){cols[x]++;changed++;}
        if(changed<4) continue;
        if(first<0) first=y;
        final=y; parts|=1<<(y*8/h);
    }
    for(int x=0;x<w;x++) if(cols[x]>h/50) cols[n++]=x;
    int spread=0;
    for(int i=0;i<8;i++) spread+=parts>>i&1;
    /* A caret, spinner or bouncing icon covers a small part of the height. */
    if(n<8 || spread<4 || final-first<h/2) goto done;

    long total[3]={0,0,0};
    int low[3]={255,255,255},high[3]={0,0,0},kind=0;
    for(int y=0;y<h;y++) for(int i=0;i<COLS;i++){
        size_t at=y*stride+4*(size_t)cols[(long)i*n/COLS];
        for(int k=0;k<3;k++){
            int u=tone(s->last+at,k),v=tone(data+at,k);
            total[k]+=abs(u-v);
            low[k]=min_i(low[k],min_i(u,v)); high[k]=max_i(high[k],max_i(u,v));
        }
    }
    for(int k=1;k<3;k++) if(total[k]>total[kind]) kind=k;
    int span=high[kind]-low[kind],middle=(high[kind]+low[kind])/2;
    if(span<4) goto done;
    int gain=max_i(1,min_i(8,120/span));
    for(int y=0;y<h;y++) for(int i=0;i<COLS;i++){
        size_t at=y*stride+4*(size_t)cols[(long)i*n/COLS];
        a[y*COLS+i]=(uint8_t)max_i(0,min_i(255,128+(tone(s->last+at,kind)-middle)*gain));
        b[y*COLS+i]=(uint8_t)max_i(0,min_i(255,128+(tone(data+at,kind)-middle)*gain));
    }
    int found=offset(a,b,h,top,bottom,shift);
    if(found==-5) result=-5;
    if(found<=0 && found!=-3) goto done;

    int d=*shift,lo=*top+max_i(0,-d),hi=h-*bottom-max_i(d,0),poor=0;
    int slack=max_i(24,n/8),tolerance=max_i(3,span/8);
    for(int y=lo;y<hi;y++){
        const uint8_t *p=s->last+(y+d)*stride,*q=data+y*stride;
        if(!memcmp(p,q,stride)) continue;
        int missed=0;
        for(int x=0;x<w;x++) missed+=gap(p+4*x,q+4*x)>tolerance;
        poor+=missed>slack;
    }
    if(poor*10<=hi-lo) result=found;
done:
    free(cols); free(a); free(b);
    return result;
}
int sa_push(SAStitch *s,const uint8_t *p,size_t count){
    if(!s || !p || count!=(size_t)s->w*s->h*4) return -4;
    sample_rows(s,p);
    int top=0,bottom=0,shift=0,d=s->h;
    if(s->length){
        d=offset(s->prior,s->sample,s->h,&top,&bottom,&shift);
        if(!d){top=bottom=0;d=refine(s,p,&top,&bottom,&shift);}
    }
    if(d<=0) return d;
    size_t stride=(size_t)s->w*4;
    int next=s->length+d,maximum=min_i(MAX_ROWS,(int)(MAX_BYTES/(long)stride));
    if(next>maximum) return -2;
    if(s->capacity<next){
        int rows=min_i(maximum,max_i(next,s->capacity+s->capacity/2));
        uint8_t *new_pixels=realloc(s->pixels,rows*stride);
        if(!new_pixels) return -5;
        s->capacity=rows; s->pixels=new_pixels;
    }
    /* Overwrite the trailing half of the overlap inside the moving band. This
       keeps a sticky header only once and replaces the previous footer. */
    int cut=s->length?top+(s->h-top-bottom-d)/2:0;
    memcpy(s->pixels+(next-s->h+cut)*stride,p+cut*stride,(s->h-cut)*stride);
    s->length=next;
    uint8_t *t=s->prior; s->prior=s->sample; s->sample=t;
    memcpy(s->last,p,s->h*stride);
    return d;
}
/* In small blocks, so both sides stay in the cache. */
void sa_transpose(const uint32_t *in,int w,int h,uint32_t *out){
    enum {B=32};
    for(int top=0;top<h;top+=B) for(int left=0;left<w;left+=B)
        for(int y=top;y<min_i(top+B,h);y++) for(int x=left;x<min_i(left+B,w);x++)
            out[(size_t)x*h+y]=in[(size_t)y*w+x];
}
