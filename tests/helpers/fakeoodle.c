/* Stand-in for Oodle, for tests/regression.sh: Oodle's framing (one 256 KB block, header 8C + decoder type +
   sizes) around a run-length code. The payload carries the compressor id and the level, so a stream comes back
   the same only with its own compressor; the decoder type is the one Oodle writes (Mermaid and Selkie share 0A,
   Hydra uses Kraken's or Mermaid's). Not Oodle's format and no code of it. */
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
typedef uint8_t u8;
int Oodle_CheckVersion(uint32_t v, uint32_t *o){ if(o)*o=0x2E090000u; return 1; }
static int opt[64]; void *OodleLZ_CompressOptions_GetDefault(void){ opt[6]=256; return opt; }
size_t OodleLZ_GetCompressedBufferSizeNeeded(int c,size_t n){ return n*2+4096; }
size_t OodleLZ_GetCompressScratchMemBound(int c,int l,size_t n,void*o){ return 0; }
static int type(int c,size_t n){ return c==8?6:c==9||c==11?10:c==13?12:(n%2?6:10); }
size_t OodleLZ_Compress(int c,const u8*r,size_t n,u8*o,int l,const void*op,const void*d,void*lrm,void*s,size_t sn){
  if(n>262144) return 0; int t=type(c,n); int real=c==12?(t==6?8:9):c; u8*p=o; *p++=0x8C; *p++=t; u8*h=p; p+=3;
  u8*q=p; p+=3; *p++=real; *p++=l; *p++=n; *p++=n>>8; *p++=n>>16;
  for(size_t i=0;i<n;){ size_t k=1; while(i+k<n&&r[i+k]==r[i]&&k<255)k++; *p++=k; *p++=r[i]; i+=k; }
  size_t w=p-q-3; q[0]=w>>16; q[1]=w>>8; q[2]=w;
  size_t b=p-o-6; h[0]=b>>16; h[1]=b>>8; h[2]=b; 
  return p-o; }
size_t OodleLZ_Decompress(const u8*c,size_t cn,u8*r,size_t rn,int a,int b,int v,void*x,size_t y,void*f,void*u,void*m,size_t mn,int tp){
  size_t n=c[10]|c[11]<<8|c[12]<<16; if(cn<15) return 0; const u8*p=c+13,*e=c+cn; size_t i=0;
  while(p+1<e&&i<rn){ size_t k=*p++; u8 z=*p++; while(k--&&i<rn) r[i++]=z; } return (n==rn&&i==n)?n:0; }
