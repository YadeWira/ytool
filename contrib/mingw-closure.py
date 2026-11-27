#!/usr/bin/env python3
"""mingw-closure.py <nm> <outdir> <tag> <provided-regex> <archive...> -- <obj...>

Links, for FPC, what mingw's own linker would add to <obj...> (the C objects
built into ytool for Windows) when it builds a DLL from them:

- the members of mingw's static archives (libmingw32.a, libmsvcrt.a,
  libmingwex.a, libgcc.a) that define their undefined symbols, and theirs, to
  closure. Extracted into <outdir> as crt_<member>.<tag>.o. This is how
  ytool gets the very exp/log/pow/lround of the FLAC and WavPack DLLs it
  replaces (mingw's libmsvcrt.a carries them as code, not as imports), so the
  encoders round the same (0.9.9g).
- the DLL functions (msvcrt.dll, kernel32.dll) they call: those come as
  import stubs, which FPC's linker does not take. For each one this writes,
  in <outdir>/crt.<tag>.inc, an FPC external, a pointer named as the
  __imp_ symbol the C code reads, and a thunk under the plain name that jumps
  through it. contrib/WinLibcShim/WinCrtImports.pas includes it.

A symbol matching <provided-regex> is ytool's own (its Pascal malloc/memcpy,
the prefixed codec symbols...) and is not looked up. Prints what nothing
defines: the Pascal side has to give those by hand (WinCrtImports.pas).
OVERRIDE (env, "name=pascalfunc,..."): __imp_ pointers set to a Pascal
function instead of the DLL's (_beginthreadex on FPC's BeginThread).
ALIAS (env, "sym=export,..."): see below."""
import os, re, subprocess, sys

nm, outdir, tag, provided = sys.argv[1:5]
rest = sys.argv[5:]
sep = rest.index('--')
archives, objs = rest[:sep], rest[sep + 1:]
prov = re.compile(provided)
os.makedirs(outdir, exist_ok=True)
i386 = tag.endswith('x86')   # COFF i386: C names carry a leading underscore


def cname(sym):
    # the C name of a COFF symbol: without __imp_, without i386's leading
    # underscore and stdcall's @N. OVERRIDE and ALIAS are keyed by it.
    if sym.startswith('__imp_'):
        sym = sym[len('__imp_'):]
    if i386 and sym.startswith('_'):
        sym = sym[1:]
    return sym.split('@')[0]

override = dict(kv.split('=') for kv in os.environ.get('OVERRIDE', '').split(',') if kv)
# ALIAS (env, "sym=msvcrtexport,..."): a mingw function taken as msvcrt.dll's
# instead of mingw's code. For __strtod (gdtoa) and __mingw_vsnprintf
# (pformat): their objects carry .rdata$.refptr sections, which FPC's linker
# drops while code still points at them (internal error 200603061).
alias = dict(kv.split('=') for kv in os.environ.get('ALIAS', '').split(',') if kv)

defs, undefs, kinds = {}, {}, {}
for a in archives:
    out = subprocess.run([nm, '-A', a], capture_output=True, text=True).stdout
    for line in out.splitlines():
        m = re.match(r'^(.*?):(.*?):\s*(?:[0-9a-fA-F]+)?\s+([A-Za-z])\s+(\S+)$', line)
        if not m:
            continue
        arc, mem, t, s = m.groups()
        if t == 'U':
            undefs.setdefault((arc, mem), set()).add(s)
        elif t in 'TDBRSI' and s not in defs:
            defs[s] = (arc, mem)

def idata(arc, mem, sect):
    data = subprocess.run(['ar', 'p', arc, mem], capture_output=True).stdout
    tmp = os.path.join(outdir, '.stub.o')
    open(tmp, 'wb').write(data)
    out = subprocess.run(['objdump', '-s', '-j', sect, tmp], capture_output=True,
                         text=True, env=dict(os.environ, LANG='C')).stdout
    os.remove(tmp)
    hexs = ''
    for line in out.splitlines():
        m = re.match(r'^ [0-9a-f]{4} ((?:[0-9a-f]{2,8} ?){1,4})', line)
        if m:
            hexs += m.group(1).replace(' ', '')
    return bytes.fromhex(hexs)

def is_stub(arc, mem):
    # _head_<lib> (__head_<lib> on i386, its leading underscore)
    return any(s.lstrip('_').startswith('head_') for s in undefs.get((arc, mem), ()))

def stub_info(arc, mem):
    name = idata(arc, mem, '.idata$6')[2:].split(b'\0')[0].decode()
    head = [s for s in undefs[(arc, mem)] if s.lstrip('_').startswith('head_')][0]
    for dll in ('msvcrt', 'kernel32'):
        if dll in head.lower():
            return dll + '.dll', name
    sys.exit('unknown import library: ' + head)

need, have = set(), set()
out = subprocess.run([nm] + objs, capture_output=True, text=True).stdout
for line in out.splitlines():
    p = line.split()
    if len(p) == 2 and p[0] == 'U':
        need.add(p[1])
    elif len(p) == 3 and p[1] not in 'Uu':
        have.add(p[2])
need -= have
taken, missing, imports, seen, todo = [], set(), {}, set(), list(need)
while todo:
    s = todo.pop()
    if s in seen or s in have:
        continue
    seen.add(s)
    if prov.search(s):
        continue
    if cname(s) in alias:
        imports[s[len('__imp_'):] if s.startswith('__imp_') else s] = ('msvcrt.dll', alias[cname(s)])
        continue
    if s not in defs:
        missing.add(s)
        continue
    am = defs[s]
    if is_stub(*am):
        # the symbol without __imp_ is the C name (with its _ on i386)
        plain = s[len('__imp_'):] if s.startswith('__imp_') else s
        imports[plain] = stub_info(*am)
        continue
    if am in taken:
        continue
    taken.append(am)
    have.update(x for x, v in defs.items() if v == am)
    todo.extend(undefs.get(am, ()))

for f in os.listdir(outdir):
    if f.startswith('crt_') and f.endswith('.' + tag + '.o'):
        os.remove(os.path.join(outdir, f))
inc = ['// generated by contrib/mingw-closure.py: do not edit (contrib/build-native-windows*.sh)']
for arc, mem in taken:
    data = subprocess.run(['ar', 'p', arc, mem], capture_output=True).stdout
    fn = 'crt_' + os.path.splitext(mem)[0] + '.' + tag + '.o'
    open(os.path.join(outdir, fn), 'wb').write(data)
    # their debug sections only weigh: FPC's linker does not keep them
    subprocess.run([nm[:-2] + 'objcopy', '--strip-debug', os.path.join(outdir, fn)], check=True)
    inc.append('{$L %s}' % fn)
    print('member', os.path.basename(arc) + ':' + mem)

def ident(c):
    # _fileno and fileno are both imported: leading underscores become u's
    m = re.match(r'^_*', c)
    return 'u' * len(m.group()) + re.sub(r'\W', '_', c[len(m.group()):])

names = sorted(imports)
for c in names:
    dll, exp = imports[c]
    if cname(c) in override:
        continue
    inc.append("procedure x_%s; external '%s' name '%s';" % (ident(c), dll, exp))
inc.append('var')
for c in names:
    inc.append("  imp_%s: Pointer; public name '__imp_%s';" % (ident(c), c))
if i386:
    # FPC's AT&T reader takes `jmp *sym` for i386-linux, not for i386-win32
    inc.append('{$asmmode intel}')
for c in names:
    # stdcall kernel32 functions are only reached through __imp_ (dllimport)
    if '@' in c:
        continue
    inc.append("procedure t_%s; assembler; nostackframe; public name '%s';" % (ident(c), c))
    inc.append('asm')
    if i386:
        inc.append('  jmp dword ptr [imp_%s]' % ident(c))
    else:
        inc.append('  jmp *imp_%s(%%rip)' % ident(c))
    inc.append('end;')
inc.append('procedure InitCrtImports;')
inc.append('begin')
for c in names:
    if cname(c) in override:
        inc.append('  imp_%s := @%s;' % (ident(c), override[cname(c)]))
    else:
        inc.append('  imp_%s := @x_%s;' % (ident(c), ident(c)))
inc.append('end;')
open(os.path.join(outdir, 'crt.%s.inc' % tag), 'w').write('\n'.join(inc) + '\n')
for c in names:
    print('import', c, *imports[c])
for s in sorted(missing):
    print('missing', s)
