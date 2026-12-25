#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include "../contrib/plugin-sdk/ytool_plugin.h"
/* Test plugin of regression.sh (0.9.9ah), codec resy. :i<n> adds n resources in
   Init, :f1 adds them by file name (res<n>.bin), :r1 reads 20 MB
   ahead of each block.
   streams: "RSY1" + n(4) + n bytes; each adds a resource (its own number), read back in decode */
static int byname, ninit, ahead;
YT_EXPORT const char *YT_CALL PrecompCodec(int32_t i){return i==0?"resy":NULL;}
YT_EXPORT bool YT_CALL PrecompInit(const char*c,int32_t n,yt_funcs*F){(void)n;yt_str k=F->GetParam(c,0,"f");byname=k.s[0]!=0;k=F->GetParam(c,0,"r");ahead=k.s[0]!=0;k=F->GetParam(c,0,"i");ninit=atoi(k.s);
 for(int i=0;i<ninit;i++){int v=1000000+i;F->AddResourceEx(&v,4);}return true;}
YT_EXPORT void YT_CALL PrecompScan1(int32_t I,void*In,intptr_t S,intptr_t SE,yt_output O,yt_add A,yt_funcs*F){uint8_t*in=In;
 if(ahead){static char b[65536];F->ReadFuture(I,20000000,b,sizeof b);}
 for(intptr_t p=0;p+8<=S;p++){if(memcmp(in+p,"RSY1",4))continue;int32_t n;memcpy(&n,in+p+4,4);if(n<=4||p+8+n>SE)continue;O(I,in+p+8,n);yt_strinfo1 s={p,8+n,n,0,0};A(I,&s,"resy",NULL);p+=7+n;}}
YT_EXPORT bool YT_CALL PrecompProcess(int32_t I,void*Old,void*New,yt_strinfo2*S,yt_output O,yt_funcs*F){(void)I;(void)Old;(void)O;int v;memcpy(&v,New,4);char nm[64];int r;
 if(byname){sprintf(nm,"res%d.bin",v);r=F->AddResource(nm);}else r=F->AddResourceEx(&v,4);if(r<0)return false;S->Resource=r;return true;}
YT_EXPORT bool YT_CALL PrecompRestore(int32_t I,void*In,void*Ext,yt_strinfo3 S,yt_output O,yt_funcs*F){(void)Ext;int32_t z=0;if(!F->GetResource(S.Resource,NULL,&z)||z<4){fprintf(stderr,"res %d falta\n",S.Resource);return false;}
 char*b=malloc(z);F->GetResource(S.Resource,b,&z);int v;memcpy(&v,In,4);int ok=!memcmp(b,&v,4);free(b);if(!ok){fprintf(stderr,"res %d otro\n",S.Resource);return false;}
 uint8_t*o=F->Allocator(I,8+S.NewSize);memcpy(o,"RSY1",4);memcpy(o+4,&S.NewSize,4);memcpy(o+8,In,S.NewSize);O(I,o,8+S.NewSize);return true;}
