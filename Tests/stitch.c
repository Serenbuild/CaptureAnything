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
int main(void){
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
    for(int i=1;i<150;i++){render(i*200,0);assert(add(s)==(i<=148?200:-2));}
    assert(sa_height(s)==30000); sa_free(s);
    puts("PASS: BGRA pixels, sticky bars, duplicate, reverse, jump, recovery, ambiguity, bounds");
}
