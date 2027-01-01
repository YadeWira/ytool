#!/usr/bin/env python3
"""Generates a synthetic, reproducible corpus for ytool's regression tests.

Covers edge cases and data with real streams (zlib/deflate) at various levels,
sizes that cross the 16MB chunk boundary, incompressible data, and mixes. Deterministic
(fixed seed) so ratios are comparable across runs.

Usage:  python3 tests/gen_corpus.py <output_dir>
"""
import os
import random
import shutil
import subprocess
import sys
import tempfile
import zlib
import lzma
import struct

SEED = 0xC0FFEE


def rng_bytes(n, seed):
    """Simple, portable PRNG (xorshift64) -> deterministic pseudo-random bytes."""
    out = bytearray(n)
    x = seed & 0xFFFFFFFFFFFFFFFF
    i = 0
    while i < n:
        x ^= (x << 13) & 0xFFFFFFFFFFFFFFFF
        x ^= x >> 7
        x ^= (x << 17) & 0xFFFFFFFFFFFFFFFF
        out[i:i + 8] = struct.pack('<Q', x)[:min(8, n - i)]
        i += 8
    return bytes(out)


def write(d, name, data):
    p = os.path.join(d, name)
    with open(p, 'wb') as f:
        f.write(data)
    return p


def png_chunk(tag, data):
    return (struct.pack('>I', len(data)) + tag + data
            + struct.pack('>I', zlib.crc32(tag + data) & 0xFFFFFFFF))


def make_png(w, h, seed):
    """Minimal valid PNG (IHDR+IDAT+IEND, RGB 8bpc, no filter) for -mpng."""
    raw = bytearray()
    x = seed & 0xFFFFFFFF
    for y in range(h):
        raw.append(0)  # filter type 0 (None) per scanline
        for _ in range(w * 3):
            x = (x * 1103515245 + 12345) & 0xFFFFFFFF
            raw.append((x >> 24) & 0xFF)
    ihdr = struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw), 9)
    return (b'\x89PNG\r\n\x1a\n' + png_chunk(b'IHDR', ihdr)
            + png_chunk(b'IDAT', idat) + png_chunk(b'IEND', b''))


def make_png_photo(w, h, seed):
    """PNG with real spatial structure (gradient + pattern), not noise. Was
    written for -mpackpng (removed in 0.9.9a) and kept for -mpng, and for
    PPA when it joins: an image codec only wins over correlated data.
    61_png_min.bin (make_png) is left untouched, it's used for -mpng."""
    raw = bytearray()
    for y in range(h):
        raw.append(0)  # filter type 0 (None) per scanline
        for xi in range(w):
            r = (xi * 255) // max(w - 1, 1)
            g = (y * 255) // max(h - 1, 1)
            b = ((xi + y + seed) % 32) * 8
            raw += bytes((r, g, b))
    ihdr = struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw), 9)
    return (b'\x89PNG\r\n\x1a\n' + png_chunk(b'IHDR', ihdr)
            + png_chunk(b'IDAT', idat) + png_chunk(b'IEND', b''))


def make_lz4f(seed):
    """Real LZ4 frame (magic 0x184D2204) via the python 'lz4' module, if available."""
    try:
        import lz4.frame
    except ImportError:
        return None
    text = (b'lz4 frame payload %d ' % seed) * 4000
    return lz4.frame.compress(text)


def _discriminating_payload(seed):
    """Payload that different compression strategies actually compress differently.

    A repeated literal (the obvious choice) does not work here: 112 KB of one
    repeated phrase collapses to ~500 bytes under every strategy and every
    level, so a file built from it round-trips no matter which level the search
    finds -- it cannot tell a working level search from a broken one. Measured:
    with the seed reverted to the old 2..12, a repeated-literal frame still
    reported 1/1 while these two report 0/1.

    A small vocabulary in random order keeps the data compressible (~55%) while
    leaving the match finder real decisions to make, which is what makes the
    strategies diverge."""
    rnd = random.Random(seed)
    words = [b'w%03d' % i for i in range(200)]
    return b' '.join(rnd.choice(words) for _ in range(30000))


def make_lz4f_crc(seed):
    """LZ4 frame WITH a content checksum -- what the lz4 CLI writes by default.

    Kept separate from make_lz4f because the python module's default is the
    opposite of the CLI's: without this file the corpus only ever exercised
    checksum-less frames, and -mlz4f silently fell back to storing every real
    .lz4 file literally (it re-encoded without the checksum, the bytes did not
    match, and a literal store is still perfectly reversible -- so the suite
    stayed green). See PrecompLZ4.pas Option bits 28..30."""
    try:
        import lz4.frame
    except ImportError:
        return None
    text = (b'lz4 crc frame payload %d ' % seed) * 4000
    # block_size=7 (4MB) here; 74_lz4f_64k.bin covers the 64KB case separately.
    return lz4.frame.compress(text, content_checksum=True, block_size=7)


def make_lz4f_64k(seed):
    """LZ4 frame with a content checksum AND 64KB blocks.

    Split out because that combination was declined outright for a reason
    unrelated to the checksum bits: PrecompLZ4 sized the destination buffer
    with LZ4F_compressFrameBound(n, nil) but compressed with prefs that enable
    the checksum, which adds exactly 4 bytes to the required bound, so
    LZ4F_compressFrame refused before compressing and all 11 candidate levels
    reported failure. The stream was stored literally and the suite stayed
    green, because a literal store is still reversible.

    An earlier version of this corpus dodged the case by pinning block_size=7
    and calling it a pre-existing limitation of the level search. It was not a
    limitation, it was this bug, and nothing covered it."""
    try:
        import lz4.frame
    except ImportError:
        return None
    # Nivel 9 a proposito: es alcanzable por la busqueda vieja (que sembraba
    # 2..12), asi que este archivo aisla el bug del bound. Con el nivel por
    # defecto seria byte-identico a 75_lz4f_fast.bin y los dos casos probarian
    # lo mismo.
    return lz4.frame.compress(_discriminating_payload(seed),
                              content_checksum=True, block_size=4,
                              compression_level=9)


def make_lz4f_fast(seed):
    """LZ4 frame at the CLI's default compression level (the fast path).

    The level search seeded candidates 2..12. Under lz4 1.9.4 that was enough,
    because levels 0, 1 and 2 all fell below LZ4HC_CLEVEL_MIN=3 and emitted the
    same bytes, so probing 2 covered 1. lz4 1.10.0 lowered CLEVEL_MIN to 2 and
    made level 2 a distinct algorithm (LZ4MID), which broke the alias and left
    level 1 unreachable -- so a .lz4 written with no level flag at all, the most
    common kind, stopped being recognised."""
    payload = _discriminating_payload(seed)
    # Fast-mode output changes between lz4 versions (1.11 differs from 1.10 at
    # every acceleration), so the frame has to come from the library ytool will
    # load, or the case measures a version skew instead of the codec. LZ4_LIB is
    # set by tests/regression.sh when a liblz4.so sits next to the binary; with
    # none there, ytool loads the system lz4, and the python module is the
    # closest stand-in for it.
    lib = os.environ.get('LZ4_LIB', '')
    if lib and os.path.isfile(lib):
        return _lz4f_compress_with(lib, payload, level=1, block_size_id=4,
                                   content_checksum=1)
    try:
        import lz4.frame
    except ImportError:
        return None
    return lz4.frame.compress(payload, content_checksum=True,
                              compression_level=1, block_size=4)


def _lz4f_compress_with(path, data, level, block_size_id, content_checksum, jobs=0):
    """LZ4F_compressFrame from a given shared library (ctypes). jobs: nbWorkers
    (lz4 1.11+: the frame is cut into jobs, as the lz4 program does)."""
    import ctypes

    class FrameInfo(ctypes.Structure):
        _fields_ = [('blockSizeID', ctypes.c_int), ('blockMode', ctypes.c_int),
                    ('contentChecksumFlag', ctypes.c_int),
                    ('frameType', ctypes.c_int),
                    ('contentSize', ctypes.c_ulonglong),
                    ('dictID', ctypes.c_uint),
                    ('blockChecksumFlag', ctypes.c_int)]

    class Prefs(ctypes.Structure):
        _fields_ = [('frameInfo', FrameInfo), ('compressionLevel', ctypes.c_int),
                    ('autoFlush', ctypes.c_uint), ('favorDecSpeed', ctypes.c_uint),
                    ('reserved', ctypes.c_uint * 3)]

    lz = ctypes.CDLL(path)
    lz.LZ4F_compressFrameBound.restype = ctypes.c_size_t
    lz.LZ4F_compressFrameBound.argtypes = [ctypes.c_size_t, ctypes.c_void_p]
    lz.LZ4F_compressFrame.restype = ctypes.c_size_t
    lz.LZ4F_compressFrame.argtypes = [ctypes.c_void_p, ctypes.c_size_t,
                                      ctypes.c_void_p, ctypes.c_size_t,
                                      ctypes.c_void_p]
    lz.LZ4F_isError.restype = ctypes.c_uint
    lz.LZ4F_isError.argtypes = [ctypes.c_size_t]
    p = Prefs()
    p.frameInfo.blockSizeID = block_size_id
    p.frameInfo.contentChecksumFlag = content_checksum
    p.compressionLevel = level
    p.reserved[0] = jobs
    cap = lz.LZ4F_compressFrameBound(len(data), ctypes.byref(p)) + 65536
    out = ctypes.create_string_buffer(cap)
    n = lz.LZ4F_compressFrame(out, cap, data, len(data), ctypes.byref(p))
    if lz.LZ4F_isError(n):
        return None
    return out.raw[:n]


def make_fsb_ima():
    """An FMOD FSB5 bank of IMA ADPCM (mode 7) for -mfsb (0.9.9ao): mono,
    stereo, and one of 6 channels, which ytool leaves as it is. 2 streams."""
    steps = [7]
    while len(steps) < 89:
        steps.append(min(32767, steps[-1] + max(1, steps[-1] // 10)))
    adj = [-1, -1, -1, -1, 2, 4, 6, 8]

    def blocks(ch, n, f0):
        st = [[0, 0] for _ in range(ch)]
        t, body = 0, b''
        for _ in range(n):
            head, nib = b'', []
            for c in range(ch):
                head += struct.pack('<hBB', st[c][0], st[c][1], 0)
                out = []
                for k in range(64):
                    x = (t + k) * f0 * (c + 1) % 200
                    want = (x if x < 100 else 200 - x) * 160 - 8000
                    step = steps[st[c][1]]
                    d = want - st[c][0]
                    q = min(7, abs(d) * 4 // step)
                    diff = step // 8 + sum(step >> s for s, m in ((0, 4), (1, 2), (2, 1)) if q & m)
                    st[c][0] = max(-32768, min(32767, st[c][0] + (-diff if d < 0 else diff)))
                    st[c][1] = max(0, min(88, st[c][1] + adj[q]))
                    out.append(q | (8 if d < 0 else 0))
                nib.append(bytes(out[i] | out[i + 1] << 4 for i in range(0, 64, 2)))
            body += head + b''.join(nib[c][i:i + 4] for i in range(0, 32, 4) for c in range(ch))
            t += 64
        return body + b'\0' * (-len(body) % 32)

    shdr, data = b'', b''
    for ch, n, f0 in ((1, 600, 3), (2, 500, 5), (6, 20, 7)):
        shdr += struct.pack('<Q', (8 << 1) | ({1: 0, 2: 1, 6: 2}[ch] << 5) |
                            ((len(data) // 32) << 7) | ((n * 64) << 34))
        data += blocks(ch, n, f0)
    return (rng_bytes(300, SEED ^ 0xADC) + b'FSB5' +
            struct.pack('<6I', 1, 3, len(shdr), 0, len(data), 7) + b'\0' * 32 +
            shdr + data + rng_bytes(99, SEED ^ 0xADD))


def make_fsb_pcm():
    """FMOD FSB5 banks of PCM of 8, 16 and 24 bits (modes 1 to 3) for -mfsb
    (0.9.9ap): mono, stereo with a rate of its own, 6 channels, one of 2.4 MB
    (two streams), one with bytes after the last whole sample, and one too
    short. 8 streams."""
    out = rng_bytes(300, SEED ^ 0x9C0)
    for mode, snds in ((2, ((1, 30001, 3), (2, 600000, 5), (6, 5001, 7), (1, 40, 3))),
                       (1, ((1, 30000, 2), (2, 9999, 9))),
                       (3, ((2, 20001, 4), (1, 7777, 11)))):
        shdr, data = b'', b''
        for ch, n, f0 in snds:
            own = ch == 2 and mode == 2
            shdr += struct.pack('<Q', int(own) | (8 << 1) | ({1: 0, 2: 1, 6: 2}[ch] << 5) |
                                ((len(data) // 32) << 7) | (n << 34))
            if own:
                shdr += struct.pack('<II', (4 << 1) | (2 << 25), 47999)
            amp = 100 << (8 * (mode - 1))
            per = [[(abs((t * f0 * (c + 1)) % 200 - 100) * amp // 100 - amp // 2) & ((1 << 8 * mode) - 1)
                    for c in range(ch)] for t in range(200)]
            one = b''.join(v.to_bytes(mode, 'little') for fr in per for v in fr)
            pcm = (one * (n // 200 + 1))[:n * ch * mode]
            data += pcm + bytes(-len(pcm) % 32)
        out += (b'FSB5' + struct.pack('<6I', 1, len(snds), len(shdr), 0, len(data), mode) +
                bytes(32) + shdr + data + rng_bytes(99, SEED ^ (0x9C1 + mode)))
    return out


def make_ogg_files():
    """Whole Ogg files for -mpoa (0.9.9ao), from ffmpeg: Vorbis, Opus, two
    glued together, one cut in the middle of a page, one with a page whose CRC
    is wrong (up to it, a stream), and signatures with no page. 6 streams. None
    without ffmpeg, libvorbis and libopus."""
    def ogg(codec, seed, secs):
        cmd = ['ffmpeg', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
               '-i', 'anoisesrc=color=pink:amplitude=0.3:seed=%d:sample_rate=48000' % seed,
               '-t', str(secs), '-ac', '2', '-c:a', codec, '-fflags', '+bitexact',
               '-flags:a', '+bitexact', '-f', 'ogg', '-']
        try:
            return subprocess.run(cmd, capture_output=True, check=True).stdout
        except (OSError, subprocess.CalledProcessError):
            return None

    f = [ogg('libvorbis', 1, 3), ogg('libopus', 2, 3), ogg('libvorbis', 3, 2),
         ogg('libopus', 4, 2), ogg('libvorbis', 5, 4), ogg('libvorbis', 6, 4)]
    if None in f:
        return None
    f[4] = f[4][:len(f[4]) * 3 // 4]
    bad = bytearray(f[5])
    bad[len(bad) * 3 // 4] ^= 1
    n = lambda k: rng_bytes(800 + k, SEED ^ (0x0660 + k))
    return (n(0) + f[0] + n(1) + f[1] + n(2) + f[2] + f[3] + n(3) + f[4] +
            n(4) + bytes(bad) + n(5) + b'OggS' + n(6) + b'OggS\x00\x02' + n(7) + b'OggS')


def make_flac_files():
    """Whole .flac files for -mpoa (0.9.9y), from ffmpeg's encoder, between
    other bytes: 16-bit stereo, 24-bit mono, 8-bit-deep blocks of 5 channels,
    one cut in the middle of a frame (its whole frames are a stream too), and
    two signatures with no file after them. 4 streams. None without ffmpeg."""
    def flac(src, ch, rate, fmt, secs):
        cmd = ['ffmpeg', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
               '-i', src, '-t', str(secs), '-ac', str(ch), '-ar', str(rate),
               '-c:a', 'flac', '-sample_fmt', fmt, '-fflags', '+bitexact',
               '-flags:a', '+bitexact', '-f', 'flac', '-']
        try:
            r = subprocess.run(cmd, capture_output=True, check=True)
        except (OSError, subprocess.CalledProcessError):
            return None
        return r.stdout

    pink = 'anoisesrc=color=pink:amplitude=0.3:seed=%d:sample_rate=%d'
    files = [flac(pink % (3, 44100), 2, 44100, 's16', 2),
             flac(pink % (4, 48000), 1, 48000, 's32', 1),
             flac('sine=frequency=440:sample_rate=32000', 5, 32000, 's16', 1),
             flac(pink % (5, 22050), 1, 22050, 's16', 3)]
    if None in files:
        return None
    files[3] = files[3][:len(files[3]) * 2 // 3]
    out = b''
    for i, f in enumerate(files):
        out += rng_bytes(700 + 333 * i, SEED ^ (0xF1AC + i)) + f
    return (out + rng_bytes(900, SEED ^ 0xF1AD0) + b'fLaC' +
            rng_bytes(900, SEED ^ 0xF1AD1) + b'fLaC\x00\x00\x00\x22' +
            rng_bytes(900, SEED ^ 0xF1AD2) + b'fLaC')


def make_fsb():
    """An FMOD FSB5 bank of Vorbis sounds for -mfsb (0.9.9r): three sounds
    (stereo 44.1 kHz tone, mono 22.05 kHz pink noise, stereo 48 kHz tone)
    encoded by ffmpeg's libvorbis, laid out as FMOD does (each packet after
    its u16 size, the sound padded to 32 bytes, the setup header named by its
    CRC32 only), inside some bytes of a .bank around it. None without ffmpeg
    or libvorbis."""
    def ogg_packets(data):
        pk, cur, p = [], b'', 0
        while p < len(data):
            if data[p:p + 4] != b'OggS':
                return None
            ns = data[p + 26]
            q = p + 27 + ns
            for sz in data[p + 27:p + 27 + ns]:
                cur += data[q:q + sz]
                q += sz
                if sz < 255:
                    pk.append(cur)
                    cur = b''
            p = q
        return pk

    def vorbis(src, ch, rate, secs, qual):
        cmd = ['ffmpeg', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
               '-i', src, '-t', str(secs), '-ac', str(ch), '-ar', str(rate),
               '-c:a', 'libvorbis', '-q:a', str(qual), '-fflags', '+bitexact',
               '-flags:a', '+bitexact', '-f', 'ogg', '-']
        try:
            r = subprocess.run(cmd, capture_output=True, check=True)
        except (OSError, subprocess.CalledProcessError):
            return None
        return ogg_packets(r.stdout)

    rates = [4000, 8000, 11000, 11025, 16000, 22050, 24000, 32000, 44100,
             48000, 96000]
    sounds = []
    for src, ch, rate, secs, qual in (
            ('sine=frequency=440:sample_rate=44100', 2, 44100, 3, 4),
            ('anoisesrc=color=pink:seed=7:sample_rate=22050', 1, 22050, 2, 2),
            ('sine=frequency=1000:sample_rate=48000', 2, 48000, 1, 6)):
        pk = vorbis(src, ch, rate, secs, qual)
        if not pk or len(pk) < 4:
            return None
        sounds.append((ch, rate, pk))
    shdr, data = b'', b''
    for ch, rate, pk in sounds:
        body = b''.join(struct.pack('<H', len(x)) + x for x in pk[3:])
        body += b'\0' * (-len(body) % 32)
        v = (1 | (rates.index(rate) << 1) | ({1: 0, 2: 1}[ch] << 5) |
             ((len(data) // 32) << 7) | (1000 << 34))
        chunk = struct.pack('<I', zlib.crc32(pk[2]) & 0xFFFFFFFF) + b'\0' * 4
        shdr += struct.pack('<QI', v, (len(chunk) << 1) | (11 << 25)) + chunk
        data += body
    fsb = (b'FSB5' + struct.pack('<6I', 1, len(sounds), len(shdr), 0,
                                 len(data), 15) + b'\0' * 32 + shdr + data)
    return b'RIFF\0\0\0\0FEV FMT ' + rng_bytes(100, SEED) + fsb + rng_bytes(77, SEED + 1)


def make_fsb_short(many=False):
    """Short Vorbis sounds for -mfsb (0.9.9au), each in an FSB5 bank of its
    own as Unity's .resource files have them, of a setup header that POA does
    not know by its CRC32 (issue #7). Made up packets: a few of random bytes,
    repeated. They end in every way a sound can: no zeros after it, one byte,
    a bank moved by 16 zeros; then a PCM bank between two groups, another
    CRC32 which nobody knows, a sound too long for a group, and a bank with
    several sounds. many: one bank of 120, longer than a chunk of 64 KB."""
    import random
    r = random.Random(SEED ^ 0x7E57)

    def packets(size, pad):
        base = [bytes([r.randrange(128) * 2]) + bytes(r.randrange(256) for _ in range(r.randrange(30, 80)))
                for _ in range(6)]
        out = b''
        while len(out) < size:
            x = r.choice(base)
            out += struct.pack('<H', len(x)) + x
        x = bytes([2]) + bytes(r.randrange(256) for _ in range(39 + (-len(out) - 42 - pad) % 32))
        out += struct.pack('<H', len(x)) + x
        assert (len(out) + pad) % 32 == 0
        return out + b'\0' * pad

    def bank(sounds, crc=0x6A5436BF, mode=15):
        shdr, data = b'', b''
        for x in sounds:
            v = 1 | (6 << 1) | ((len(data) // 32) << 7) | (1000 << 34)
            if mode == 15:
                shdr += struct.pack('<QIII', v, (8 << 1) | (11 << 25), crc, 0)
            else:
                shdr += struct.pack('<Q', v & ~1)
            data += x
        return (b'FSB5' + struct.pack('<6I', 1, len(sounds), len(shdr), 0, len(data), mode) +
                b'\0' * 32 + shdr + data)

    if many:
        return bank([packets(3000, k % 30) for k in range(120)])
    wave = b''.join(struct.pack('<h', int(9000 * ((k % 50) / 25.0 - 1))) for k in range(8192))
    return (rng_bytes(50, SEED ^ 0xA0) +
            b''.join(bank([packets(4000 + 900 * k, pad)]) for k, pad in enumerate((0, 1, 2, 31, 17, 0))) +
            b'\0' * 16 + bank([packets(5000, 5)]) + bank([wave], mode=2) +
            bank([packets(3000, 3)]) + bank([packets(3000, 0)]) +
            bank([packets(4000, 9)], crc=0x12345678) + bank([packets(70000, 4)]) +
            bank([packets(2500, k) for k in (0, 1, 30, 12)]) + rng_bytes(70, SEED ^ 0xA1))


def _runs_payload(seed, n=131072):
    """Runs and short noise: what lz4hc 1.12.0 compresses otherwise than 1.11.1
    at levels 9 and 10 (on _discriminating_payload both write the same bytes)."""
    r, o = random.Random(seed), bytearray()
    while len(o) < n:
        o += bytes([r.randrange(4)]) * r.randint(1, 40)
        o += bytes(r.randrange(6) for _ in range(r.randint(0, 12)))
    return bytes(o[:n])


def make_unity(seed, at_end, level=9, lib=None, payload=_discriminating_payload):
    """A Unity asset bundle (UnityFS) for -munity: 8 blocks of 128 KB, lz4
    (type 2) and lz4hc at level (9; 12 is Unity 2022's: type 3) in turn, one stored block (type 0),
    and the block table compressed with lz4hc. at_end=False: format 7 with
    the table after the header (what Unity 2019.4+ writes); True: format 6
    with the table at the end of the bundle (flag 0x80). Written with the
    system liblz4 through ctypes, so the lz4 blocks are what most lz4 data
    is: 1.10.0 or older (ytool's 1.11.1 does not rebuild them; its 1.10.0
    copy does), or with the one in lib. None if there is no liblz4."""
    import ctypes, ctypes.util, struct
    name = lib or ctypes.util.find_library('lz4')
    if not name:
        return None
    try:
        L = ctypes.CDLL(name)
    except OSError:
        return None
    def comp(raw, hc):
        cap = len(raw) + len(raw) // 255 + 64
        out = ctypes.create_string_buffer(cap)
        n = (L.LZ4_compress_HC(raw, out, len(raw), cap, level) if hc else
             L.LZ4_compress_default(raw, out, len(raw), cap))
        return out.raw[:n]
    data = b''.join(payload(seed + i) for i in range(8))
    blocks, table = [], []
    for i in range(9):
        raw = data[i * 131072:(i + 1) * 131072]
        if i == 8:
            c, t = raw[:4096], 0
            raw = c
        else:
            t = 2 if i % 2 == 0 else 3
            c = comp(raw, t == 3)
        blocks.append(c)
        table.append(struct.pack('>IIH', len(raw), len(c), t | 0x40))
    total = sum(len(b) for b in blocks)
    info = (bytes(16) + struct.pack('>i', len(table)) + b''.join(table) +
            struct.pack('>i', 1) + struct.pack('>qqI', 0, total, 4) +
            b'CAB-test\0')
    cinfo = comp(info, True)
    ver = 6 if at_end else 7
    head = (b'UnityFS\0' + struct.pack('>I', ver) + b'5.x.x\0' +
            (b'2018.4.0f1\0' if at_end else b'2020.3.17f1\0'))
    fixed = 8 + 4 + 4 + 4
    flags = 3 | 0x40 | (0x80 if at_end else 0)
    pre = len(head) + fixed
    if not at_end:
        pre = (pre + 15) // 16 * 16
    size = pre + len(cinfo) + total
    hdr = head + struct.pack('>qIII', size, len(cinfo), len(info), flags)
    hdr += bytes(pre - len(hdr))
    body = cinfo + b''.join(blocks) if not at_end else b''.join(blocks) + cinfo
    # some bytes before and after, as when the bundle sits inside another file
    return rng_bytes(1000, seed) + hdr + body + rng_bytes(1000, seed + 1)


def make_libdeflate(seed):
    """zlib streams written by libdeflate at levels 1, 6, 9 and 12.

    zlib rebuilds none of them (measured: 0 of 10 on such a file), so they
    are what -mlibdeflate exists for. They have to come from the libdeflate
    ytool loads: each version writes other bytes at the same level.
    LIBDEFLATE_LIB is set by tests/regression.sh when a libdeflate.so sits
    next to the binary; without one there is no such case."""
    lib = os.environ.get('LIBDEFLATE_LIB', '')
    if not (lib and os.path.isfile(lib)):
        return None
    import ctypes
    ld = ctypes.CDLL(lib)
    ld.libdeflate_alloc_compressor.restype = ctypes.c_void_p
    ld.libdeflate_alloc_compressor.argtypes = [ctypes.c_int]
    ld.libdeflate_zlib_compress_bound.restype = ctypes.c_size_t
    ld.libdeflate_zlib_compress_bound.argtypes = [ctypes.c_void_p, ctypes.c_size_t]
    ld.libdeflate_zlib_compress.restype = ctypes.c_size_t
    ld.libdeflate_zlib_compress.argtypes = [ctypes.c_void_p, ctypes.c_void_p,
                                            ctypes.c_size_t, ctypes.c_void_p,
                                            ctypes.c_size_t]
    ld.libdeflate_free_compressor.argtypes = [ctypes.c_void_p]
    out = b''
    for i, lvl in enumerate((1, 6, 9, 12)):
        data = _discriminating_payload(seed + i)
        c = ld.libdeflate_alloc_compressor(lvl)
        cap = ld.libdeflate_zlib_compress_bound(c, len(data))
        buf = ctypes.create_string_buffer(cap)
        n = ld.libdeflate_zlib_compress(c, data, len(data), buf, cap)
        ld.libdeflate_free_compressor(c)
        out += b'LDF%d' % lvl + buf.raw[:n]
    return out


def make_lzip(seed):
    """lzip members at levels 0 (lzip's fast encoder), 1, 6 and 9.

    Written with the lzlib ytool loads (LZLIB_LIB, set by tests/regression.sh
    when liblz.so sits next to the binary), with lzip's own dictionary and
    match length per level; lzlib 1.16 writes what lzip 1.22-1.26 write."""
    lib = os.environ.get('LZLIB_LIB', '')
    if not (lib and os.path.isfile(lib)):
        return None
    import ctypes
    lz = ctypes.CDLL(lib)
    lz.LZ_compress_open.restype = ctypes.c_void_p
    lz.LZ_compress_open.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_ulonglong]
    for f in ('LZ_compress_write', 'LZ_compress_read'):
        getattr(lz, f).argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int]
    for f in ('LZ_compress_finish', 'LZ_compress_finished', 'LZ_compress_close'):
        getattr(lz, f).argtypes = [ctypes.c_void_p]
    out = b''
    for i, (dic, mlen) in enumerate(((65535, 16), (1 << 20, 5), (1 << 23, 36),
                                      (1 << 25, 273))):
        data = _discriminating_payload(seed + 10 + i)
        e = lz.LZ_compress_open(dic, mlen, 1 << 51)
        pos, member, finished = 0, b'', False
        buf = ctypes.create_string_buffer(65536)
        while True:
            if pos < len(data):
                chunk = data[pos:pos + 65536]
                pos += lz.LZ_compress_write(e, chunk, len(chunk))
            if pos >= len(data) and not finished:
                lz.LZ_compress_finish(e)
                finished = True
            n = lz.LZ_compress_read(e, buf, 65536)
            member += buf.raw[:n]
            if lz.LZ_compress_finished(e) == 1:
                break
        lz.LZ_compress_close(e)
        out += b'LZM%d' % i + member
    return out


def make_zstd_frames(seed):
    """Zstd frames across several levels, in one file.

    -mzstd shipped with zero coverage: the codec existed and the suite never
    named it once, so nobody would have noticed it stop working -- and it had.
    It detected frames and processed none of them, storing every one literally,
    which round-trips fine and looks like success.

    Levels 1/3/9/19 in one file so the level search has to find each of them,
    and on _discriminating_payload because a repeated literal collapses to the
    same 45 bytes at every level -- measured -- which would let a search that
    always guesses one level pass anyway."""
    try:
        import zstandard
    except ImportError:
        return None
    data = _discriminating_payload(seed)
    out = b''
    for lvl in (1, 3, 9, 19):
        # write_checksum=True on purpose: it is what the zstd CLI writes by
        # default, and the python module's default is the opposite. Measured:
        # frames without the checksum are processed 4/4 while every CLI-written
        # frame reports 0/1, so a corpus built on the module's defaults would
        # have passed while the case that reaches real users stayed broken.
        # Same trap 73_lz4f_crc.bin was added for.
        out += zstandard.ZstdCompressor(level=lvl,
                                        write_checksum=True).compress(data)
    return out


def make_zstd_nocheck(seed):
    """A zstd frame with no content checksum and no content-size field.

    Both are frame-header options the codec has to record and put back; the
    analogous lz4 defect was exactly a frame descriptor bit that was not
    restored, so the re-encode never matched and the stream fell back to a
    literal store without an error."""
    try:
        import zstandard
    except ImportError:
        return None
    c = zstandard.ZstdCompressor(level=6, write_checksum=False,
                                 write_content_size=False)
    return c.compress(_discriminating_payload(seed))


def make_lzma_alone(seed):
    """Real raw LZMA1 stream (FORMAT_ALONE, 13-byte header) via the stdlib
    'lzma' module -- unknown-size/end-marker variant, same as what the "xz
    --format=lzma" CLI produces by default, for -mlzma."""
    text = (b'lzma alone stream payload %d, ' % seed) * 400
    return lzma.compress(text, format=lzma.FORMAT_ALONE)


def make_jpeg(seed):
    """Real baseline JPEG (not progressive) via Pillow, if available."""
    try:
        from PIL import Image
    except ImportError:
        return None
    img = Image.new('RGB', (32, 32))
    px = img.load()
    x = seed
    for y in range(32):
        for xi in range(32):
            x = (x * 1103515245 + 12345) & 0xFFFFFFFF
            px[xi, y] = ((x >> 24) & 0xFF, (x >> 16) & 0xFF, (x >> 8) & 0xFF)
    with tempfile.NamedTemporaryFile(suffix='.jpg', delete=False) as tf:
        img.save(tf.name, format='JPEG', quality=75, progressive=False,
                  optimize=False)
        path = tf.name
    try:
        with open(path, 'rb') as f:
            return f.read()
    finally:
        os.unlink(path)


def make_jpeg2000(seed):
    """A JP2 file (lossless) and a raw J2K codestream (lossy), between noise.

    Exercises -mpja's JPEG 2000 detection: the JP2 box walk and the J2K
    tile-part walk (PrecompMedia.PjaJP2Size / PjaJ2KSize). Both images are
    large enough for PJA to gain on them (tiny ones come out bigger and are
    rightly left raw). Needs Pillow built with OpenJPEG."""
    try:
        from PIL import Image, features
        if not features.check('jpg_2000'):
            return None
    except ImportError:
        return None
    import io
    r = random.Random(seed + 64)
    im = Image.new('RGB', (192, 144))
    px = im.load()
    for x in range(192):
        for y in range(144):
            px[x, y] = ((x * 3 + r.randrange(8)) & 255,
                        (y * 4 + r.randrange(8)) & 255, ((x + y) * 2) & 255)
    jp2 = io.BytesIO()
    im.save(jp2, 'JPEG2000', irreversible=False)
    j2k = io.BytesIO()
    im.save(j2k, 'JPEG2000', irreversible=True, quality_mode='rates',
            quality_layers=[20], no_jp2=True)
    return (rng_bytes(300, seed + 640) + jp2.getvalue() + rng_bytes(200, seed + 641)
            + j2k.getvalue() + rng_bytes(300, seed + 642))


def make_mp3(seed):
    """Real CBR MP3 via 'lame' (external CLI), if available."""
    lame = shutil.which('lame')
    if not lame:
        return None
    ch, rate, nframes = 2, 44100, 40000
    y = seed & 0xFFFFFFFF
    pcm = bytearray()
    for _ in range(nframes * ch):
        y ^= (y << 7) & 0xFFFFFFFF
        y ^= y >> 9
        pcm += struct.pack('<h', (y % 20000) - 10000)
    with tempfile.NamedTemporaryFile(suffix='.wav', delete=False) as wf, \
         tempfile.NamedTemporaryFile(suffix='.mp3', delete=False) as mf:
        wav_path, mp3_path = wf.name, mf.name
    try:
        block_align = ch * 2
        wav = (b'RIFF' + struct.pack('<I', 36 + len(pcm)) + b'WAVE'
               + b'fmt ' + struct.pack('<IHHIIHH', 16, 1, ch, rate,
                                        rate * block_align, block_align, 16)
               + b'data' + struct.pack('<I', len(pcm)) + bytes(pcm))
        with open(wav_path, 'wb') as f:
            f.write(wav)
        r = subprocess.run([lame, '--quiet', '--cbr', '-b', '128',
                             '--noreplaygain', wav_path, mp3_path],
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL)
        if r.returncode != 0 or not os.path.exists(mp3_path):
            return None
        with open(mp3_path, 'rb') as f:
            return f.read()
    finally:
        for p in (wav_path, mp3_path):
            if os.path.exists(p):
                os.unlink(p)


def main():
    if len(sys.argv) < 2:
        print('uso: gen_corpus.py <dir_salida>', file=sys.stderr)
        sys.exit(2)
    d = sys.argv[1]
    os.makedirs(d, exist_ok=True)

    base_text = (b'The quick brown fox jumps over the lazy dog. '
                 b'Lorem ipsum dolor sit amet. ') * 3000

    # --- edge cases ---
    write(d, '01_empty.bin', b'')
    write(d, '02_one_byte.bin', b'\x42')
    write(d, '03_tiny_text.bin', b'hello world\n')

    # --- incompressible (should find no streams; pure reversibility) ---
    write(d, '10_random_2m.bin', rng_bytes(2_000_000, SEED))

    # --- highly compressible (plain text, no streams but useful for ratio) ---
    write(d, '11_text_8m.bin', base_text[:8_000_000] if len(base_text) >= 8_000_000
          else base_text * (8_000_000 // len(base_text) + 1))

    # --- real zlib/deflate streams at various levels, interleaved with noise ---
    blob = bytearray()
    for i, lvl in enumerate([1, 3, 6, 9, 6, 1]):
        blob += zlib.compress(base_text[: 50000 + i * 20000], lvl)
        blob += rng_bytes(500, SEED + i)
    write(d, '20_zlib_streams.bin', bytes(blob))

    # --- many small zlib streams (stresses the scanner/counter) ---
    many = bytearray()
    for i in range(200):
        many += zlib.compress(("payload-%d " % i).encode() * (100 + i), (i % 9) + 1)
        many += rng_bytes(64, SEED + 1000 + i)
    write(d, '21_zlib_many.bin', bytes(many))

    # --- DUPLICATE streams: exercises dedup (-dd): N distinct x R copies ---
    # each identical copy of the same zlib stream -> StoreDD deduplicates them. Covers the
    # DD path on encode (DDInfo1/DDList1/DDInfo2) and on decode (DDList2 + dup cache).
    dup = bytearray()
    for i in range(30):
        s = zlib.compress(base_text[: 4000 + i * 137], 6)
        for _ in range(3):
            dup += s
            dup += rng_bytes(48, SEED + 5000 + i)  # separator noise (same per i)
    write(d, '23_dup_streams.bin', bytes(dup))

    # --- raw deflate (no zlib header) interleaved ---
    raw = bytearray()
    co = zlib.compressobj(9, zlib.DEFLATED, -15)  # negative wbits = raw deflate
    raw += co.compress(base_text[:80000]) + co.flush()
    raw += rng_bytes(400, SEED + 7)
    write(d, '22_raw_deflate.bin', bytes(raw))

    # --- zlib streams that only SOME settings reproduce (-x/-X coverage) ---
    # Levels 1/9/5/2 and memLevel 5/9 make the level search fail before it
    # succeeds, and Z_HUFFMAN_ONLY/Z_RLE/Z_FILTERED are never reproduced. The
    # mix is what tells -X (final failures only) apart from "any failed
    # attempt": measured, the buggy -X extracted 5 files here, xtool 0.9.9 3.
    import random
    rz = random.Random(SEED + 24)
    words = [bytes(rz.choice(b'abcdefghij ') for _ in range(rz.randint(2, 9)))
             for _ in range(300)]
    mix = bytearray()
    for i, (lv, ml, st) in enumerate([
            (1, 8, zlib.Z_DEFAULT_STRATEGY), (9, 8, zlib.Z_DEFAULT_STRATEGY),
            (6, 8, zlib.Z_HUFFMAN_ONLY), (5, 5, zlib.Z_DEFAULT_STRATEGY),
            (9, 9, zlib.Z_DEFAULT_STRATEGY), (6, 8, zlib.Z_RLE),
            (2, 8, zlib.Z_DEFAULT_STRATEGY), (6, 8, zlib.Z_FILTERED)]):
        txt = b' '.join(rz.choice(words) for _ in range(6000))
        co = zlib.compressobj(lv, zlib.DEFLATED, 15, ml, st)
        mix += b'HDR%02d' % i + co.compress(txt) + co.flush() + b'\0' * 64
    write(d, '24_zlib_mixed.bin', bytes(mix))

    # --- crosses the 16MB chunk: zlib streams scattered across ~20MB ---
    big = bytearray()
    while len(big) < 20_000_000:
        big += zlib.compress(base_text[:30000], 6)
        big += rng_bytes(40000, SEED + len(big))
    write(d, '30_over_chunk_20m.bin', bytes(big))

    # --- WAV PCM (RIFF): exercises the audio codecs (flac/wavpack detect RIFF,
    #     decode to PCM and recompress lossless; restore reproduces the exact WAV) ---
    ch, bits, rate, nframes = 2, 16, 44100, 40000
    block_align = ch * bits // 8
    byte_rate = rate * block_align
    pcm = bytearray()
    y = 0x1234
    for _ in range(nframes * ch):
        y ^= (y << 7) & 0xFFFFFFFF
        y ^= y >> 9
        pcm += struct.pack('<h', (y % 20000) - 10000)
    wav = (b'RIFF' + struct.pack('<I', 36 + len(pcm)) + b'WAVE'
           + b'fmt ' + struct.pack('<IHHIIHH', 16, 1, ch, rate, byte_rate,
                                    block_align, bits)
           + b'data' + struct.pack('<I', len(pcm)) + bytes(pcm))
    write(d, '60_wav_pcm.bin', wav)

    # --- minimal PNG (IHDR/IDAT/IEND): exercises the -mpng codec (detects the
    #     PNG container, not just raw deflate already covered by 20_zlib_streams.bin) ---
    write(d, '61_png_min.bin', make_png(24, 24, SEED))

    # --- PNG with real spatial structure (gradient), see make_png_photo ---
    write(d, '62_png_photo.bin', make_png_photo(48, 48, SEED))

    # --- raw LZMA1 stream (stdlib 'lzma', always available): exercises
    #     -mlzma, embedded between noise so it must be detected, not just
    #     handed the whole file ---
    write(d, '63_lzma_alone.bin', rng_bytes(64, SEED) + make_lzma_alone(SEED)
          + rng_bytes(64, SEED + 1))

    # --- The following 3 are OPTIONAL: they require an external tool
    #     present on the machine generating the corpus (not at ytool runtime).
    #     If missing, the file simply isn't written and the corresponding method
    #     (-mlz4f/-mpja+-mbrunsli in regression.sh) still runs but
    #     without finding the real stream -> trivial reversibility, codec coverage = 0
    #     for that run (same criterion already used with 50_lzo1x.bin/gcc+liblzo2).
    lz4f = make_lz4f(SEED)
    if lz4f is not None:
        write(d, '70_lz4f.bin', lz4f)
    else:
        print('aviso: modulo python "lz4" no disponible, se omite 70_lz4f.bin '
              '(sin cobertura real de -mlz4f)', file=sys.stderr)

    lz4fc = make_lz4f_crc(SEED)
    if lz4fc is not None:
        write(d, '73_lz4f_crc.bin', lz4fc)

    lz4f64 = make_lz4f_64k(SEED)
    if lz4f64 is not None:
        write(d, '74_lz4f_64k.bin', lz4f64)

    lz4ffast = make_lz4f_fast(SEED)
    if lz4ffast is not None:
        write(d, '75_lz4f_fast.bin', lz4ffast)

    for nm, end, lv in (('78_unity_v7.bin', False, 9), ('79_unity_end.bin', True, 9),
                        ('85_unity_hc12.bin', False, 12)):
        u = make_unity(SEED, end, lv)
        if u is not None:
            write(d, nm, u)
        else:
            print('aviso: no hay liblz4 del sistema, se omite ' + nm +
                  ' (sin cobertura de -munity)', file=sys.stderr)

    # lz4 1.12.0 (0.9.9ar): lz4hc's levels 9-10 are not 1.11.1's. The library is
    # made by tests/regression.sh from the sources of contrib/.csrc/lz4-112.
    lib = os.environ.get('LZ4_112_LIB', '')
    if lib and os.path.isfile(lib):
        write(d, '86_unity_112.bin', make_unity(SEED, False, 9, lib, _runs_payload))
        write(d, '87_lz4f_112.bin', b''.join(
            _lz4f_compress_with(lib, _runs_payload(SEED + lv, 400000), lv, 5, 1) + rng_bytes(99, lv)
            for lv in (9, 10)))
    else:
        print('aviso: no hay lz4 1.12.0 (LZ4_112_LIB), se omiten 86 y 87',
              file=sys.stderr)

    # frames of other lz4 (0.9.9as): 1.10.0's levels 1, 2, 10 and 12, and the
    # ones cut into jobs of 1.11.1 and 1.12.0 (linked blocks, level 1)
    v110, v111 = os.environ.get('LZ4_110_LIB', ''), os.environ.get('LZ4_LIB', '')
    if all(x and os.path.isfile(x) for x in (lib, v110, v111)):
        write(d, '88_lz4f_other.bin', b''.join(
            _lz4f_compress_with(x, _runs_payload(SEED + 20 + k, 700000), lv, 5, 1, j) + rng_bytes(99, k)
            for k, (x, lv, j) in enumerate(((v110, 1, 0), (v110, 2, 0), (v110, 10, 0),
                                            (v110, 12, 0), (v111, 1, 1), (lib, 1, 1)))))
    else:
        print('aviso: faltan lz4 1.10.0/1.11.1/1.12.0, se omite 88', file=sys.stderr)

    fsb = make_fsb()
    if fsb is not None:
        write(d, '80_fsb.bin', fsb)
    else:
        print('aviso: no hay ffmpeg con libvorbis, se omite 80_fsb.bin'
              ' (sin cobertura de -mfsb)', file=sys.stderr)

    fl = make_flac_files()
    if fl is not None:
        write(d, '81_flac_files.bin', fl)
    else:
        print('aviso: no hay ffmpeg, se omite 81_flac_files.bin'
              ' (sin cobertura de -mpoa)', file=sys.stderr)

    write(d, '83_fsb_ima.bin', make_fsb_ima())
    write(d, '84_fsb_pcm.bin', make_fsb_pcm())
    write(d, '89_fsb_short.bin', make_fsb_short())
    write(d, '90_fsb_many.bin', make_fsb_short(True))

    og = make_ogg_files()
    if og is not None:
        write(d, '82_ogg_files.bin', og)
    else:
        print('aviso: no hay ffmpeg con libvorbis y libopus, se omite 82_ogg_files.bin'
              ' (sin cobertura de -mpoa con Ogg)', file=sys.stderr)

    zf = make_zstd_frames(SEED)
    if zf is not None:
        write(d, '76_zstd_levels.bin', zf)
    else:
        print('AVISO: falta el modulo python "zstandard" -- sin cobertura de -mzstd',
              file=sys.stderr)

    ldf = make_libdeflate(SEED)
    if ldf is not None:
        write(d, '25_libdeflate.bin', ldf)

    lzp = make_lzip(SEED)
    if lzp is not None:
        write(d, '26_lzip.bin', lzp)

    zn = make_zstd_nocheck(SEED)
    if zn is not None:
        write(d, '77_zstd_nocheck.bin', zn)

    jpeg = make_jpeg(SEED)
    if jpeg is not None:
        write(d, '71_jpeg_min.bin', jpeg)
    else:
        print('aviso: Pillow (PIL) no disponible, se omite 71_jpeg_min.bin '
              '(sin cobertura real de -mpja/-mbrunsli)', file=sys.stderr)

    mp3 = make_mp3(SEED)
    if mp3 is not None:
        write(d, '72_mp3_min.bin', mp3)
    else:
        print('aviso: "lame" no disponible, se omite 72_mp3_min.bin',
              file=sys.stderr)

    j2 = make_jpeg2000(SEED)
    if j2 is not None:
        write(d, '64_jpeg2000.bin', j2)
    else:
        print('aviso: Pillow sin OpenJPEG, se omite 64_jpeg2000.bin '
              '(sin cobertura de JPEG 2000 en -mpja)', file=sys.stderr)

    files = sorted(os.listdir(d))
    print('corpus generado en %s: %d archivos' % (d, len(files)))
    for f in files:
        print('  %-26s %10d' % (f, os.path.getsize(os.path.join(d, f))))


if __name__ == '__main__':
    main()
