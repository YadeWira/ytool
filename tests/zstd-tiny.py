#!/usr/bin/env python3
"""Small patched zstd frame, a big one whose patch is rejected, and one that
unpacks to under 512 bytes: the patch of the last was written with a window
decode refused (0.9.9af). The unused bit of the frame header is set, which the
format allows, so each small frame differs from ytool's own by one byte.
usage: zstd-tiny.py <output>"""
import random
import subprocess
import sys

R = random.Random(5)
src = open('common/Utils.pas', 'rb').read()


def z(d, *a):
    r = subprocess.run(['zstd', '-q', '-c', *a], input=d, stdout=-1, check=True)
    return r.stdout


def sized(d, *a):
    # the content size is in the frame, as when zstd reads a file
    return z(d, '--stream-size=%d' % len(d), *a)


def bit(d):
    q = sized(d, '-3', '--no-check')
    return q[:4] + bytes([q[4] | 0x10]) + q[5:]


big = sized(src[:200000], '-19', '--no-check')
out = b''
for _ in range(4):
    out += bit(R.randbytes(900) + bytes(100)) + big + bit(R.randbytes(480) + bytes(100))
open(sys.argv[1], 'wb').write(out)
