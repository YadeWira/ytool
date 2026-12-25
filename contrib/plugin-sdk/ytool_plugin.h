/* ytool_plugin.h - the library plugin API of ytool (and of xtool 0.7.9).
 *
 * A plugin is a shared library (.dll on Windows, .so on Linux, since ytool
 * 0.9.9t) in ytool's plugin folder: next to ytool, or the folder given with
 * -bd<dir>. ytool takes it if it exports PrecompInit and PrecompCodec, and
 * uses it when one of its codec names is in -m (ytool precomp -mxorblk ...).
 *
 * Build it for the same architecture as the ytool that loads it (x64 or x86).
 * Every function is cdecl. Strings are 8-bit (char), file names in UTF-8.
 * Try it with:  ytool plugin-test <plugin file> <sample file>
 *
 * The flow, for each block of the input, on several threads at once
 * (Instance is the thread's number, 0 .. Count-1; keep per-thread state in
 * arrays indexed by it):
 *
 *   PrecompScan1   finds streams in Input. For each one: decode it, write the
 *                  decoded bytes with Output(Instance, ...), then call Add
 *                  with its position, OldSize (its size in the input) and
 *                  NewSize (the bytes just written).
 *   PrecompProcess OldInput = the stream as it was, NewInput = what Scan1
 *                  decoded. Encode NewInput again and say whether it gives
 *                  OldInput exactly (true: ytool keeps NewInput; false: the
 *                  stream stays as it was). Anything written with Output here
 *                  is kept as the stream's extra data (InputExt in Restore).
 *   PrecompRestore at decode: Input = NewInput, InputExt = the extra data.
 *                  Write the original stream (OldSize bytes) with Output.
 *   PrecompScan2   optional: a stream another codec or a database found,
 *                  given at its position; decode it as in Scan1.
 *
 * Scan1's Size is the block; SizeEx is how much can be read from Input
 * (the block and what follows it): a stream starts inside Size and may end
 * past it, up to SizeEx.
 *
 * ytool checks every restored stream against a hash of the original, so a
 * plugin that gets one wrong gives an error at decode, never wrong data.
 * Still, PrecompProcess must say true only when the bytes match.
 *
 * Option: 16 bits that are the plugin's own (stored with the stream, given
 * back in Process and Restore): a variant, a level.
 */
#ifndef YTOOL_PLUGIN_H
#define YTOOL_PLUGIN_H

#include <stdint.h>
#include <stdbool.h>

#ifdef _WIN32
#  define YT_EXPORT __declspec(dllexport)
#  ifdef _M_IX86
#    define YT_CALL __cdecl
#  elif defined(__i386__)
#    define YT_CALL __attribute__((cdecl))
#  else
#    define YT_CALL
#  endif
#else
#  define YT_EXPORT __attribute__((visibility("default")))
#  if defined(__i386__)
#    define YT_CALL __attribute__((cdecl))
#  else
#    define YT_CALL
#  endif
#endif

#pragma pack(push, 1)
typedef struct {            /* Scan1 -> Add */
  int64_t  Position;        /* offset of the stream in Input */
  int32_t  OldSize;         /* its size there */
  int32_t  NewSize;         /* the bytes written with Output for it */
  int32_t  Resource;        /* 0, or an id from AddResource */
  uint16_t Option;          /* the plugin's own */
} yt_strinfo1;

typedef struct {            /* Scan2, Process */
  int32_t  OldSize, NewSize;
  int32_t  Resource;
  uint16_t Option;
} yt_strinfo2;

typedef struct {            /* Restore (passed by value) */
  int32_t  OldSize, NewSize, ExtSize;
  int32_t  Resource;
  uint16_t Option;
} yt_strinfo3;
#pragma pack(pop)

/* a string ytool returns by value (GetCodec, GetParam...) */
typedef struct { char s[256]; } yt_str;

#ifdef _WIN32
typedef intptr_t yt_handle;
#else
typedef int32_t yt_handle;
#endif

typedef void (YT_CALL *yt_output)(int32_t Instance, const void *Buffer, int32_t Size);
typedef void (YT_CALL *yt_add)(int32_t Instance, yt_strinfo1 *Info, const char *Codec, void *Reserved);

/* What ytool gives the plugin (Funcs). The ones a plugin usually needs are
 * the first: Allocator, GetCodec, GetParam. The others are ytool's own
 * helpers (its codecs, patches, files, programs, logs). */
typedef struct {
  /* a buffer for this thread, at least Size bytes, valid until the next
     call with the same Instance; Scan1 decodes into it */
  void *(YT_CALL *Allocator)(int32_t Instance, int32_t Size);
  /* the Index-th codec of Cmd ("xorblk:k90+zlib" -> 0: "xorblk"); with
     Param true, its options too */
  yt_str (YT_CALL *GetCodec)(const char *Cmd, int32_t Index, bool Param);
  /* the Index-th option of Cmd's first codec that starts with Param
     ("xorblk:k90", "k" -> "90"); "" when absent */
  yt_str (YT_CALL *GetParam)(const char *Cmd, int32_t Index, const char *Param);
  void (YT_CALL *AddDepthStream)(int32_t Instance, int64_t Position, int32_t OldSize,
                                 int32_t NewSize, const char *Codec, int32_t Option, int32_t Resource);
  int32_t (YT_CALL *Compress)(const char *Codec, void *InBuff, int32_t InSize, void *OutBuff,
                              int32_t OutSize, void *DictBuff, int32_t DictSize);   /* 5 */
  int32_t (YT_CALL *Decompress)(const char *Codec, void *InBuff, int32_t InSize, void *OutBuff,
                                int32_t OutSize, void *DictBuff, int32_t DictSize);
  bool (YT_CALL *Encrypt)(const char *Codec, void *InBuff, int32_t InSize, void *KeyBuff, int32_t KeySize);
  bool (YT_CALL *Decrypt)(const char *Codec, void *InBuff, int32_t InSize, void *KeyBuff, int32_t KeySize);
  bool (YT_CALL *Hash)(const char *Codec, void *InBuff, int32_t InSize, void *HashBuff, int32_t HashSize);
  /* the size of the patch, or 0: it did not fit in PatchSize, or failed */
  int32_t (YT_CALL *EncodePatch)(void *OldBuff, int32_t OldSize, void *NewBuff, int32_t NewSize,
                                 void *PatchBuff, int32_t PatchSize);                /* 10 */
  int32_t (YT_CALL *DecodePatch)(void *PatchBuff, int32_t PatchSize, void *OldBuff, int32_t OldSize,
                                 void *NewBuff, int32_t NewSize);
  int32_t (YT_CALL *AddResource)(const char *FileName);
  bool (YT_CALL *GetResource)(int32_t ID, void *Data, int32_t *Size);
  bool (YT_CALL *SearchBinary)(void *SrcMem, intptr_t SrcPos, intptr_t SrcSize, void *SearchMem,
                               intptr_t SearchSize, intptr_t *ResultPos);
  void (YT_CALL *SwapBinary)(void *Source, void *Dest, intptr_t Size);              /* 15 */
  int8_t  (YT_CALL *Swap16)(int8_t Value);   /* as declared in ytool (ShortInt) */
  int32_t (YT_CALL *Swap32)(int32_t Value);
  int64_t (YT_CALL *Swap64)(int64_t Value);
  yt_handle (YT_CALL *FileOpen)(const char *FileName, bool Create);
  void (YT_CALL *FileClose)(yt_handle Handle);                                       /* 20 */
  int64_t (YT_CALL *FileSeek)(yt_handle Handle, int64_t Offset, int32_t Origin);
  int64_t (YT_CALL *FileSize)(yt_handle Handle);
  int32_t (YT_CALL *FileRead)(yt_handle Handle, void *Buffer, int32_t Count);
  int32_t (YT_CALL *FileWrite)(yt_handle Handle, void *Buffer, int32_t Count);
  yt_str (YT_CALL *IniRead)(const char *Section, const char *Key, const char *Default,
                            const char *FileName);                                  /* 25 */
  void (YT_CALL *IniWrite)(const char *Section, const char *Key, const char *Value, const char *FileName);
  bool (YT_CALL *Exec)(const char *Executable, const char *CommandLine, const char *WorkDir);
  bool (YT_CALL *ExecStdin)(const char *Executable, const char *CommandLine, const char *WorkDir,
                            void *InBuff, int32_t InSize);
  bool (YT_CALL *ExecStdout)(int32_t Instance, const char *Executable, const char *CommandLine,
                             const char *WorkDir, yt_output Output);
  bool (YT_CALL *ExecStdio)(int32_t Instance, const char *Executable, const char *CommandLine,
                            const char *WorkDir, void *InBuff, int32_t InSize, yt_output Output); /* 30 */
  bool (YT_CALL *ExecStdioSync)(int32_t Instance, const char *Executable, const char *CommandLine,
                                const char *WorkDir, void *InBuff, int32_t InSize, yt_output Output);
  yt_str (YT_CALL *GetDepthCodec)(const char *Cmd);
  int32_t (YT_CALL *ReadFuture)(int32_t Index, intptr_t Position, void *Buffer, int32_t Count);
  /* what -v prints */
  void (YT_CALL *LogScan1)(const char *Codec, int64_t Position, int32_t InSize, int32_t OutSize);
  void (YT_CALL *LogScan2)(const char *Codec, int32_t InSize, int32_t OutSize);       /* 35 */
  void (YT_CALL *LogProcess)(const char *Codec, const char *Method, int32_t Size1, int32_t Size2,
                             int32_t Size3, bool Status);
  void (YT_CALL *LogRestore)(const char *Codec, const char *Method, int32_t Size1, int32_t Size2,
                             int32_t Size3, bool Status);
  void (YT_CALL *LogPatch1)(int32_t OldSize, int32_t NewSize, int32_t PatchSize, bool Status);
  void (YT_CALL *LogPatch2)(int32_t OldSize, int32_t NewSize, int32_t PatchSize, bool Status);
  bool (YT_CALL *AcceptPatch)(int32_t OldSize, int32_t NewSize, int32_t PatchSize); /* 40 */
  void (YT_CALL *Transfer)(int32_t Instance, const char *Codec);
  void *(YT_CALL *Storage)(int32_t Instance, int32_t *Size);
  int32_t (YT_CALL *AddResourceEx)(void *Data, int32_t Size);
  void *Reserved[128 - 43];
} yt_funcs;

/* What the plugin exports. PrecompInit and PrecompCodec are required; the
 * rest may be left out (Scan2 and Free usually are). */
#ifdef __cplusplus
extern "C" {
#endif
/* Command: the -m list ("xorblk+zlib"); Count: the number of threads.
   false: the plugin is not used (ytool says so). */
YT_EXPORT bool YT_CALL PrecompInit(const char *Command, int32_t Count, yt_funcs *Funcs);
YT_EXPORT void YT_CALL PrecompFree(yt_funcs *Funcs);
/* its codec names, one per Index, then NULL */
YT_EXPORT const char *YT_CALL PrecompCodec(int32_t Index);
YT_EXPORT void YT_CALL PrecompScan1(int32_t Instance, void *Input, intptr_t Size, intptr_t SizeEx,
                                    yt_output Output, yt_add Add, yt_funcs *Funcs);
YT_EXPORT bool YT_CALL PrecompScan2(int32_t Instance, void *Input, intptr_t Size, yt_strinfo2 *StreamInfo,
                                    yt_output Output, yt_funcs *Funcs);
YT_EXPORT bool YT_CALL PrecompProcess(int32_t Instance, void *OldInput, void *NewInput,
                                      yt_strinfo2 *StreamInfo, yt_output Output, yt_funcs *Funcs);
YT_EXPORT bool YT_CALL PrecompRestore(int32_t Instance, void *Input, void *InputExt,
                                      yt_strinfo3 StreamInfo, yt_output Output, yt_funcs *Funcs);
#ifdef __cplusplus
}
#endif

#endif
