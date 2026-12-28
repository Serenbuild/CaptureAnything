#include "Stitch.h"
#include <stdio.h>
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#define W 320
#define H 400
typedef uint32_t Frame[H][W];
static Frame f;
static uint32_t pixel(unsigned x,unsigned y){
    unsigned v=(y*2654435761u)^(x*2246822519u);
    v=(v^(v>>16))*0x7feb352du;
    return 0xff000000|(v&0xffffff);
}
static void render(int top,int mode){
    for(int y=0;y<H;y++)for(int x=0;x<W;x++){
        int row=top+y;
        if(mode==1) row%=33;
        f[y][x]=mode==2?0xffffffff:pixel(x,row);
        if(y<38) f[y][x]=0xff123456;
        if(y>=H-33) f[y][x]=0xff654321;
    }
}
static int add(SAStitch *s){return sa_push(s,(uint8_t*)f,sizeof(f));}

/* Pages the coarse samples cannot see moving, and still pages with something
   moving on them. */
typedef uint32_t (*Page)(int x,int y,int top);
static int coin(int x,int y){return pixel(x,y)>>9&1;}
static uint32_t red_blue(int x,int y,int top){return coin(x,y+top)?0xffff0000:0xff0000ff;}
static uint32_t magenta_green(int x,int y,int top){return coin(x,y+top)?0xffff00ff:0xff00ff00;}
static uint32_t faint(int x,int y,int top){return coin(x,y+top)?0xffeeeeee:0xfff8f8f8;}
static uint32_t words(int x,int row){return row%22<14 && coin(x/3,row/2)?0xff202020:0xffffffff;}
static uint32_t narrow(int x,int y,int top){return x>=200 && x<330?words(x,y+top):0xffffffff;}
static uint32_t narrow_header(int x,int y,int top){return y<38?0xff123456:narrow(x,y,top);}
static uint32_t icon(int x,int y,int top){ /* bobs up and down on a blank page */
    return x>=200 && x<240 && y+top>=180 && y+top<220?words(x,y+top):0xffffffff;
}
static uint32_t ticker(int x,int y,int top){ /* scrolls beside a still page */
    return x<700?(y%22<14 && coin(x/3,y/2)?0xff202020:0xffffffff):x>=800 && x<830?words(x,y+top):0xffffffff;
}
static uint32_t shimmer(int x,int y,int top){return 0xff000000|(0x010101u*(240+pixel(x+top*7,y)%6));}
static uint32_t dense(int x,int y,int top){return pixel(x,y+top);}
static int show(SAStitch *s,uint32_t *buffer,int w,int h,Page page,int top){
    for(int y=0;y<h;y++)for(int x=0;x<w;x++) buffer[y*w+x]=page(x,y,top);
    return sa_push(s,(uint8_t*)buffer,(size_t)w*h*4);
}
static void follows(Page page,int w,int h){
    uint32_t *buffer=malloc((size_t)w*h*4);
    SAStitch *s=sa_new(w,h);
    assert(show(s,buffer,w,h,page,0)==h && show(s,buffer,w,h,page,0)==0);
    int top=0,steps[]={80,33,120,7,61};
    for(size_t i=0;i<sizeof(steps)/sizeof(*steps);i++){
        top+=steps[i];
        assert(show(s,buffer,w,h,page,top)==steps[i] && show(s,buffer,w,h,page,top)==0);
    }
    assert(show(s,buffer,w,h,page,top-50)==-3 && sa_height(s)==h+top);
    uint32_t *out=(uint32_t*)sa_take(s);
    for(int y=0;y<h+top;y++)for(int x=0;x<w;x++) assert(out[y*w+x]==page(x,y,0));
    free(out); sa_free(s); free(buffer);
}
static void stays(Page page,int w,int h){
    uint32_t *buffer=malloc((size_t)w*h*4);
    SAStitch *s=sa_new(w,h);
    assert(show(s,buffer,w,h,page,0)==h);
    for(int i=1;i<=24;i++) assert(show(s,buffer,w,h,page,(i%12)*5)==0);
    assert(sa_height(s)==h);
    sa_free(s); free(buffer);
}
/* The end of a page: blank above the first line of one screen and below the last
   line of the next. The two blanks match each other, yet the text settles it. */
static uint32_t ending(int x,int y,int top){return y+top>=70 && y+top<460?words(x,y+top):0xffffffff;}
/* Two passages far apart: all that two screens share is the blank between. */
static uint32_t apart(int x,int y,int top){return y+top<380 || y+top>=800?words(x,y+top):0xffffffff;}
static void blanks(void){
    int w=800,h=480;
    uint32_t *buffer=malloc((size_t)w*h*4);
    for(int step=74;step<=110;step+=4){
        SAStitch *s=sa_new(w,h);
        assert(show(s,buffer,w,h,ending,0)==h && show(s,buffer,w,h,ending,step)==step);
        sa_free(s);
        s=sa_new(w,h);
        assert(show(s,buffer,w,h,apart,0)==h && show(s,buffer,w,h,apart,320+step)==-1 && sa_height(s)==h);
        sa_free(s);
    }
    free(buffer);
}
/* A wide capture stops on memory, not rows, and keeps what it has. */
static void budget(void){
    int w=4000,h=1200,top=0,added;
    uint32_t *buffer=malloc((size_t)w*h*4);
    SAStitch *s=sa_new(w,h);
    assert(show(s,buffer,w,h,dense,0)==h);
    while((added=show(s,buffer,w,h,dense,top+950))>0) top+=950;
    long bytes=(long)sa_height(s)*w*4,limit=512L*1024*1024;
    assert(added==-2 && bytes<=limit && bytes>limit-950L*w*4);
    sa_free(s); free(buffer);
}
static void turning(void){
    enum {w=131,h=67};
    static uint32_t a[w*h],b[w*h],c[w*h];
    for(int i=0;i<w*h;i++) a[i]=pixel(i,i/7);
    sa_transpose(a,w,h,b);
    for(int y=0;y<h;y++)for(int x=0;x<w;x++) assert(b[x*h+y]==a[y*w+x]);
    sa_transpose(b,h,w,c);
    assert(!memcmp(a,c,sizeof(a)));
}
int main(void){
    turning();
    assert(!sa_new(0,0) && !sa_new(20000,2000) && !sa_new(5000,5000));
    SAStitch *s=sa_new(W,H);
    assert(sa_push(s,(uint8_t*)f,sizeof(f)-1)==-4);
    int y=0,steps[]={1,3,22,80,128,237,5,75,156};
    render(0,0); assert(add(s)==H); assert(add(s)==0);
    for(size_t i=0;i<sizeof(steps)/sizeof(*steps);i++){
        y+=steps[i]; render(y,0); assert(add(s)==steps[i]); assert(add(s)==0);
    }
    render(y-100,0); assert(add(s)==-3);
    render(y+H,0); assert(add(s)==-1);
    assert(sa_height(s)==H+y);
    render(y+30,0); assert(add(s)==30); y+=30;
    uint32_t *out=(uint32_t*)sa_take(s);
    for(int j=0;j<H+y;j++)for(int i=0;i<W;i++){
        uint32_t expected=j<38?0xff123456:j>=H+y-33?0xff654321:pixel(i,j);
        assert(out[j*W+i]==expected);
    }
    free(out); sa_free(s);
    s=sa_new(W,H); render(0,1); assert(add(s)==H);
    render(10,1); assert(add(s)==-1); sa_free(s);
    s=sa_new(W,H); render(0,2); assert(add(s)==H); assert(add(s)==0); sa_free(s);
    s=sa_new(W,H); render(0,0); assert(add(s)==H);
    for(int i=1;i<400;i++){render(i*200,0);assert(add(s)==(i<=398?200:-2));}
    assert(sa_height(s)==80000); sa_free(s);
    follows(red_blue,W,H); follows(magenta_green,W,H); follows(faint,W,H);
    follows(narrow,3400,H); follows(narrow_header,3400,H);
    stays(icon,3400,H); stays(ticker,3400,H); stays(shimmer,W,H);
    blanks();
    budget();
    puts("PASS: BGRA pixels, sticky bars, duplicate, reverse, jump, recovery, ambiguity, bounds");
    puts("PASS: equal brightness, faint and narrow text, animations on still pages, blank page ends, memory budget");
}
