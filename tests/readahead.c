#include <stdlib.h>
#include <string.h>
#include "../contrib/plugin-sdk/ytool_plugin.h"
/* Test plugin of regression.sh (0.9.9au), codec raf: streams "RAF1" + n(4) + n
   bytes; Process reads ahead, past the memory, as the plugin SDK lets it. */
YT_EXPORT const char *YT_CALL PrecompCodec(int32_t i){return i==0?"raf":NULL;}
YT_EXPORT bool YT_CALL PrecompInit(const char*c,int32_t n,yt_funcs*F){return true;}
YT_EXPORT void YT_CALL PrecompScan1(int32_t I,void*In,intptr_t S,intptr_t SE,yt_output O,yt_add A,yt_funcs*F){uint8_t*in=In;
 for(intptr_t p=0;p+8<=S;p++){if(memcmp(in+p,"RAF1",4))continue;int32_t n;memcpy(&n,in+p+4,4);if(n<=4||p+8+n>SE)continue;O(I,in+p+8,n);yt_strinfo1 s={p,8+n,n,0,0};A(I,&s,"raf",NULL);p+=7+n;}}
YT_EXPORT bool YT_CALL PrecompProcess(int32_t I,void*Old,void*New,yt_strinfo2*S,yt_output O,yt_funcs*F){
 static __thread char b[65536]; for(int k=0;k<40;k++)F->ReadFuture(I,(intptr_t)(7<<20)+k*65536,b,sizeof b); return true;}
YT_EXPORT bool YT_CALL PrecompRestore(int32_t I,void*In,void*Ext,yt_strinfo3 S,yt_output O,yt_funcs*F){
 uint8_t*o=F->Allocator(I,8+S.NewSize);memcpy(o,"RAF1",4);memcpy(o+4,&S.NewSize,4);memcpy(o+8,In,S.NewSize);O(I,o,8+S.NewSize);return true;}
