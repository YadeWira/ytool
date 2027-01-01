#!/usr/bin/env python3
"""vorbis-setups.py: writes imports/VorbisSetups.inc, the Vorbis setup headers
that FMOD's FSB5 banks name by their CRC32 alone, for -mfsb (0.9.9au).

They come from python-fsb5 (github.com/HearthSim/python-fsb5, MIT), pinned.
[u32 CRC32, u32 size] for each, then the headers, all of it compressed with
zstd. Only needed to change the list: the .inc is in the repository.
"""
import ast
import os
import struct
import subprocess
import urllib.request
import zlib

REF = '5acfaed9b44167eeebbd5f0414745cc23a2104a7'
URL = 'https://raw.githubusercontent.com/HearthSim/python-fsb5/%s/fsb5/vorbis_headers.py'
text = urllib.request.urlopen(URL % REF).read().decode()
# only the dictionary's literal is read: nothing of the file is run
table = ast.literal_eval(text[text.index('{'):text.rindex('}') + 1])
for crc, setup in table.items():
    assert zlib.crc32(setup) == crc and setup[:7] == b'\x05vorbis'
keys = sorted(table)
raw = b''.join(struct.pack('<II', k, len(table[k])) for k in keys)
raw += b''.join(table[k] for k in keys)
z = subprocess.run(['zstd', '-q', '--ultra', '-22', '--long=27', '--no-check'],
                   input=raw, stdout=subprocess.PIPE, check=True).stdout
out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   'imports', 'VorbisSetups.inc')
with open(out, 'w', encoding='ascii', newline='\n') as f:
    f.write('  // made by contrib/vorbis-setups.py: do not edit\n'
            '  SETUP_COUNT = %d;\n  SETUP_RAW = %d;\n'
            '  SETUP_ZSTD: array [0 .. %d] of Byte = (\n' %
            (len(keys), len(raw), len(z) - 1))
    for i in range(0, len(z), 20):
        f.write('    ' + ', '.join('$%02X' % b for b in z[i:i + 20]) +
                (',' if i + 20 < len(z) else ');') + '\n')
print('%d headers, %d bytes, %d compressed' % (len(keys), len(raw), len(z)))
