#!/usr/bin/env python3
"""Inputs of the reference files that tests/gen_corpus.py does not make.

  gen_inputs.py corpus <corpus dir>        used by make.sh: adds 90_nested.bin,
      91_xorblk.bin and 92_near_dups.bin to the corpus. make.sh keeps them in
      inputs/ (the deflate streams depend on the zlib of the machine).
  gen_inputs.py made <inputs dir> <out dir>    used by make.sh and by
      tests/regression.sh: builds in <out dir>/made what is not kept in git,
      a folder (git does not store the empty ones) and a file of 9 MB. Only
      from the files in inputs/ and from text, so it is the same everywhere.
"""
import os
import random
import struct
import sys
import zlib


def text(r, n):
    words = [bytes(r.choice(b'abcdefghijklmnopqrstuvwxyz') for _ in range(r.randrange(2, 9)))
             for _ in range(400)]
    out = bytearray()
    while len(out) < n:
        out += r.choice(words) + b' '
    return bytes(out[:n])


def nested():
    """zlib in zlib, several of them, for -d1: the streams of depth 1."""
    r = random.Random(90)
    out = bytearray(b'nested\n')
    for i in range(6):
        inner = b''.join(zlib.compress(text(r, 3000 + 500 * k), 6) + r.randbytes(40)
                         for k in range(3))
        out += zlib.compress(inner + text(r, 700), 9 if i % 2 else 6) + r.randbytes(60)
    return bytes(out)


def xorblk():
    """Five blocks of the made-up format of contrib/plugin-sdk/example/xorblk.c."""
    r = random.Random(91)
    out = bytearray(r.randbytes(999))
    for k in range(5):
        p = (b'plugin %d ' % k) * 300
        out += b'XBK1' + struct.pack('<I', len(p)) + bytes(c ^ 0x5A for c in p) + r.randbytes(77)
    return bytes(out)


def near_dups():
    """A block that does not compress, again the same, and twice almost the same
    (a byte changed every 150), which only OSREP's m7 finds."""
    r = random.Random(92)
    base = r.randbytes(24000)
    out = bytearray(base + text(r, 3000) + base)
    for _ in range(2):
        b = bytearray(base)
        for p in range(200, len(b), 150):
            b[p] ^= r.randrange(1, 256)
        out += text(r, 1000) + b
    return bytes(out)


def corpus(d):
    for name, data in (('90_nested.bin', nested()), ('91_xorblk.bin', xorblk()),
                       ('92_near_dups.bin', near_dups())):
        with open(os.path.join(d, name), 'wb') as f:
            f.write(data)


def made(inputs, out):
    def get(name):
        with open(os.path.join(inputs, name), 'rb') as f:
            return f.read()

    def put(name, data):
        p = os.path.join(out, 'made', *name.split('/'))
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, 'wb') as f:
            f.write(data)

    raw, png = get('22_raw_deflate.bin'), get('61_png_min.bin')
    nest, xb = get('90_nested.bin'), get('91_xorblk.bin')
    put('tree/first.bin', nest)
    put('tree/readme.txt', b'a small file\n')
    put('tree/no bytes', b'')
    put('tree/sub/image.png', png)
    put('tree/sub/deeper/raw.bin', raw)
    put('tree/sub/deeper/again.bin', nest)             # repeated: for -osrep
    put('tree/\u00f1and\u00fa/\u65e5\u672c \u00e9.bin', xb)
    os.makedirs(os.path.join(out, 'made', 'tree', 'empty'), exist_ok=True)
    os.makedirs(os.path.join(out, 'made', 'tree', 'sub', 'empty too'), exist_ok=True)

    # 9 MB: three chunks of the smallest -c (4 MB), with streams in each one
    # and one across the first boundary
    mb4 = 4 << 20
    b = bytearray()

    def fill(to):
        while len(b) < to:
            b.extend((b'record %08d ' % (len(b) >> 16)) * 64)
        del b[to:]
    b += nest + png
    fill(mb4 - len(nest) // 2)
    b += nest
    fill(mb4 * 2 + 100000)
    b += png + nest
    fill(9 << 20)
    put('blocks.bin', bytes(b))


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == 'corpus':
        corpus(sys.argv[2])
    elif len(sys.argv) == 4 and sys.argv[1] == 'made':
        made(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
