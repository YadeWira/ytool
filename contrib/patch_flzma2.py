#!/usr/bin/env python3
"""patch_flzma2.py <fast-lzma2 source folder>

fast-lzma2 1.2.1 never ended on some data (0.9.9an): a repeat of 2 bytes that
starts right where a block begins (in the last byte of the one before, for
one of its two lists) was left out of the match table when its start, not its
end, was before the new data. Those places kept a link and a length of 0, and
the encoder adds that length to go on. The 1-byte repeats' test is the right
one. Reported to ultra-fast-lzma2; does nothing where it is already fixed.
"""
import sys

path = sys.argv[1] + '/radix_engine.h'
text = open(path, encoding='utf-8', newline='').read()
good = 'if (last_2 >= (ptrdiff_t)start) {'
bad = 'if (i >= (ptrdiff_t)start) {'
if text.count(bad) == 1 and text.count(good) == 1:
    open(path, 'w', encoding='utf-8', newline='').write(text.replace(bad, good))
elif not (text.count(bad) == 0 and text.count(good) == 2):
    sys.exit('patch_flzma2.py: radix_engine.h is not the one it knows')
