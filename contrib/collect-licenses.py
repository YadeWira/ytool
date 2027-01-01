#!/usr/bin/env python3
"""collect-licenses.py [--check] [<folder>]

Writes what every ytool package carries about licenses into <folder>:
LICENSE (ytool's own), THIRD_PARTY.md and LICENSES.txt, the full text of the
license of each component (contrib/licenses/COMPONENTS). The licenses of the
released libraries (zpaqstd-*.txt, poa-, ppa-, pmpa-LICENSES.txt) come with
them (contrib/pin-repo.sh) and must be in <folder> already.

Stops with exit code 1 if a component of THIRD_PARTY.md has no entry, an entry
has no text, or a text is not the one of the pinned sources in contrib/.csrc.
--check: only that, nothing is written.
"""
import os
import re
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = 'contrib/licenses/COMPONENTS'


def read(rel):
    with open(os.path.join(ROOT, rel), encoding='utf-8') as f:
        return f.read()


def parts(cell):
    return [p.strip() for p in cell.split(',')]


def components(errors):
    rows = []
    for n, line in enumerate(read(TABLE).splitlines(), 1):
        if not line.strip() or line.startswith('#'):
            continue
        cells = [c.strip() for c in line.split('|')]
        if len(cells) != 6 or not all(cells):
            errors.append('%s, line %d: 6 columns expected' % (TABLE, n))
            continue
        rows.append(cells)
    return rows


def third_party():
    """The first cell of each row of THIRD_PARTY.md, without version or notes."""
    names = []
    for line in read('THIRD_PARTY.md').splitlines():
        if line.startswith('|') and not re.match(r'\|\s*(-+|Component)\s*\|', line):
            names.append(re.split(r' \(| \d', line.split('|')[1].strip())[0])
    return names


def main():
    args = sys.argv[1:]
    check = '--check' in args
    args = [a for a in args if a != '--check']
    if len(args) != (0 if check else 1) or (args and args[0].startswith('-')):
        sys.exit(__doc__)
    out = args[0] if args else None
    errors = []
    rows = components(errors)
    names = [r[0] for r in rows]
    listed = third_party()
    for n in listed:
        if n not in names:
            errors.append('%s is in THIRD_PARTY.md but not in %s' % (n, TABLE))
    for n in names:
        if n != 'ytool' and n not in listed:
            errors.append('%s is in %s but not in THIRD_PARTY.md' % (n, TABLE))

    head = ['ytool and the components in its packages: their licenses',
            '=' * 56, '',
            'ytool is MIT. What it carries keeps its own author and terms; THIRD_PARTY.md',
            'says who made each one and where its source is. Not every package has all of',
            'them: "in" says where each goes.', '']
    body = []
    for name, where, lic, texts, origin, src in rows:
        head += [name, '    in: ' + where, '    license: ' + lic]
        srcs = parts(src) if src != '-' else []
        if texts == 'NONE':
            head += ['    text: none. ' + origin, '']
            continue
        files = parts(texts)
        if srcs and len(srcs) != len(files):
            errors.append('%s: %d texts but %d files to check' % (name, len(files), len(srcs)))
        for i, f in enumerate(files):
            if f.startswith('@'):
                f = f[1:]
                head.append('    text: %s, next to this file' % f)
                p = os.path.join(out, f) if out else None
                if p and not (os.path.isfile(p) and os.path.getsize(p)):
                    errors.append('%s: %s is missing' % (name, p))
                continue
            head.append('    text: below, %s' % os.path.basename(f))
            try:
                text = read(f)
            except OSError as e:
                errors.append('%s: cannot read %s (%s)' % (name, f, e.strerror))
                continue
            if not text.strip():
                errors.append('%s: %s is empty' % (name, f))
            if i < len(srcs):
                p = 'contrib/.csrc/' + srcs[i]
                if os.path.isfile(os.path.join(ROOT, p)) and read(p) != text:
                    errors.append('%s: %s is not the text of the pinned source, %s' % (name, f, p))
            title = '%s: %s' % (name, os.path.basename(f))
            body += ['', '=' * 78, title, '(%s)' % origin, '=' * 78, '', text.rstrip(), '']
        head.append('')
    if errors:
        for e in errors:
            print('ERROR: ' + e, file=sys.stderr)
        return 1
    if out:
        for f in ('LICENSE', 'THIRD_PARTY.md'):
            shutil.copyfile(os.path.join(ROOT, f), os.path.join(out, f))
        with open(os.path.join(out, 'LICENSES.txt'), 'w', encoding='utf-8', newline='\n') as f:
            f.write('\n'.join(head + body))
    print('licenses: %d components, all with their text or a note that there is none' % len(rows))
    return 0


if __name__ == '__main__':
    sys.exit(main())
