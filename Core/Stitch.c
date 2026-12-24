#include "Stitch.h"
#include <stdlib.h>
#include <string.h>
#include <limits.h>

#define COLS 80
/* Largest single frame, and the tallest image a session will build. */
#define MAX_PIXELS (16*1024*1024)
#define MAX_ROWS 80000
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
static int row_cost(const uint8_t *a,const uint8_t *b,const int *cols,int n,int step){
    int sum=0;
    for(int i=0;i<n;i+=step) sum+=min_i(40,abs(a[cols[i]]-b[cols[i]]));
    return sum;
}
typedef struct { int shift,cost; } Match;

/* Columns that never change (fixed sidebars, page margins) would outvote the
   scrolling content, so matching only looks at the ones that moved. */
static int moving_columns(const SAStitch *s,int *cols){
    int n=0;
    for(int x=0;x<COLS;x++){
        int changed=0;
        for(int y=0;y<s->h;y++) changed+=abs(s->prior[y*COLS+x]-s->sample[y*COLS+x])>12;
        if(changed>s->h/50) cols[n++]=x;
    }
    return n;
}
/* Rows that stay put at the top or bottom: browser chrome, sticky headers and
   footers. At most two fifths of the frame from either edge. */
static int still_rows(const SAStitch *s,const int *cols,int n,int from,int direction){
    int count=0;
    for(int y=from;count<s->h*2/5;y+=direction,count++)
        if(row_cost(s->prior+y*COLS,s->sample+y*COLS,cols,n,1)>n) break;
    return count;
}
/* Score the overlap of the moving band in both directions. A coarse pass finds
   candidates, then a full pass verifies the winner. */
static int offset(SAStitch *s,int *top_out,int *bottom_out){
    const uint8_t *a=s->prior,*b=s->sample;
    int h=s->h,changed=0;
    for(int i=0;i<h*COLS;i++) changed+=abs(a[i]-b[i])>12;
    if(changed<max_i(4,h*COLS/2500)) return 0;

    int cols[COLS],n=moving_columns(s,cols);
    if(n<4) return 0;
    int top=still_rows(s,cols,n,0,1),bottom=still_rows(s,cols,n,h-1,-1);
    int band=h-top-bottom;
    if(band<h/4) return -1;
    *top_out=top; *bottom_out=bottom;

    int limit=band-max_i(48,h/8);
    if(limit<1) return -1;
    int *costs=malloc(sizeof(int)*(size_t)(2*limit+1));
    if(!costs) return -4;
    Match best={0,INT_MAX};
    for(int d=-limit;d<=limit;d++){
        int lo=top+max_i(0,-d),hi=h-bottom-max_i(d,0);
        int step=max_i(1,(hi-lo)/160),cost=0,rows=0;
        for(int y=lo;y<hi;y+=step){
            cost+=row_cost(a+(y+d)*COLS,b+y*COLS,cols,n,1);
            rows++;
        }
        cost=cost*100/(rows*n);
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
    if(best.cost>260 || rival<=best.cost+max_i(3,best.cost/6)) return -1;

    int d=best.shift,lo=top+max_i(0,-d),hi=h-bottom-max_i(d,0);
    long residual=0,signal=0;
    int evidence=0,poor=0;
    for(int y=lo;y<hi;y++){
        int fitted=row_cost(a+(y+d)*COLS,b+y*COLS,cols,n,1);
        int raw=row_cost(a+y*COLS,b+y*COLS,cols,n,1);
        residual+=fitted; signal+=raw;
        evidence+=raw>fitted+n;
        poor+=fitted>6*n;
    }
    if(evidence<max_i(4,(hi-lo)/45) || poor*10>hi-lo ||
       residual*3>signal || residual>3L*(hi-lo)*n) return -1;
    return d<0?-3:d;
}
int sa_push(SAStitch *s,const uint8_t *p,size_t count){
    if(!s || !p || count!=(size_t)s->w*s->h*4) return -4;
    sample_rows(s,p);
    int top=0,bottom=0;
    int d=s->length?offset(s,&top,&bottom):s->h;
    if(d<=0) return d;
    int next=s->length+d,maximum=MAX_ROWS;
    if(next>maximum) return -2;
    size_t stride=(size_t)s->w*4;
    if(s->capacity<next){
        int rows=min_i(maximum,max_i(next,s->capacity+s->capacity/2));
        uint8_t *new_pixels=realloc(s->pixels,rows*stride);
        if(!new_pixels) return -4;
        s->capacity=rows; s->pixels=new_pixels;
    }
    /* Overwrite the trailing half of the overlap inside the moving band. This
       keeps a sticky header only once and replaces the previous footer. */
    int cut=s->length?top+(s->h-top-bottom-d)/2:0;
    memcpy(s->pixels+(next-s->h+cut)*stride,p+cut*stride,(s->h-cut)*stride);
    s->length=next;
    uint8_t *t=s->prior; s->prior=s->sample; s->sample=t;
    return d;
}
