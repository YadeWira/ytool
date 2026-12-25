#!/usr/bin/env python3
"""Folders and links of the Linux side, with the Windows programs under Wine.

  python3 tests/wine-folders.py <ytool.exe> [<srep.exe>]     (WINEPREFIX, DISPLAY)

Under Wine the root of Z:, and every folder that is a symbolic link, is a link
that Free Pascal 3.2.4 cannot follow: 0.9.9ac to 0.9.9ae could not make a
folder there (compat/DirUtils.pas). Exit code 1 if a case fails."""
import subprocess,os,sys,shutil,filecmp,tempfile
R=os.path.dirname(os.path.abspath(__file__)); T=os.path.realpath(tempfile.mkdtemp(prefix='ytool-wine-')); B=T+'/bin'; T+='/w'; os.makedirs(B)
shutil.copy(sys.argv[1],B+'/ytool.exe'); SREP=len(sys.argv)>2; SREP and shutil.copy(sys.argv[2],B+'/srep.exe')
os.makedirs(T+'/fol/sub/deep'); os.makedirs(T+'/fol/empty'); bad=0
subprocess.run(['wine','cmd','/c','exit'],stdin=-3,stdout=-3,stderr=-3)   # starts wineserver, that would keep our pipes
src=open(R+'/../common/Utils.pas','rb').read()
for i,n in enumerate(['a.bin','sub/b.bin','sub/deep/ñandú.txt']): open(T+'/fol/'+n,'wb').write(src[i*1000:]*(i+1))
f=T+'/fol/a.bin'; os.makedirs(T+'/real'); os.symlink(T+'/real',T+'/link'); os.symlink(T+'/missing',T+'/dangling'); os.symlink(T+'/fol',T+'/lfol'); os.symlink(f,T+'/lfile')
Z=lambda p:'Z:'+(T+'/'+p).replace('/','\\')
def y(*a):
    try: r=subprocess.run(['wine',B+'/ytool.exe',*a],cwd=T,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=100)
    except subprocess.TimeoutExpired: return 'COLGADO',''
    return r.returncode,r.stdout.decode('utf8','replace')
def same(a,b):
    a,b=T+'/'+a,T+'/'+b
    if os.path.isdir(a): return subprocess.run(['diff','-r',a,b],stdout=-3,stderr=-3).returncode==0
    return os.path.exists(b) and filecmp.cmp(a,b,False)
def t(n,ok,r=None):
    global bad; bad+=not ok; print('ok  ' if ok else 'FAIL',n,'' if ok or r is None else '| rc %s %s'%(r[0],[l for l in r[1].splitlines() if 'xcept' in l or 'rror' in l or 'annot' in l or 'failed' in l][:1]),flush=True)
for o in ('-osrep','-osrep:m1','-srep')[:3 if SREP else 2]:
    k=o[1:].replace(':','')+'.ytp'
    r=y('precomp',o,'fol/a.bin',k); t(o+' relative',r[0]==0,r)
    r=y('precomp',o,'fol',Z('f'+k)); t(o+' folder, full Z: path',r[0]==0,r)
    r=y('decode',k,'o.bin'); t('decode '+o,r[0]==0 and same('fol/a.bin','o.bin'),r)
    r=y('decode','f'+k,Z('n1'+k+'/x/y')); t('decode to a new folder, full Z: path: '+o,r[0]==0 and same('fol','n1'+k+'/x/y'),r)
r=y('precomp','-mzlib','fol','f.ytp'); t('folder -mzlib',r[0]==0,r)
r=y('decode','f.ytp','relnueva'); t('decode to a relative folder',r[0]==0 and same('fol','relnueva'),r)
r=y('decode','f.ytp','link'); t('decode to a linked folder',r[0]==0 and same('fol','real'),r)
r=y('decode','f.ytp',Z('link/dentro/x')); t('decode inside a linked folder',r[0]==0 and same('fol','real/dentro/x'),r)
r=y('decode','f.ytp','dangling'); t('decode to a dangling link: error',r[0]==1 and not os.path.exists(T+'/missing'),r)
r=y('precomp','-mzlib','lfol','lf.ytp'); t('linked folder as input',r[0]==0,r)
if os.path.exists(T+'/lf.ytp'): r=y('decode','lf.ytp','lfo'); t('   and its decode',r[0]==0 and same('fol','lfo'),r)
r=y('precomp','-mzlib','lfile','l1.ytp'); t('linked file',r[0]==0,r)
r=y('precomp','-osrep','fol/a.bin','link/s.ytp'); t('-osrep output in a linked folder',r[0]==0 and os.path.exists(T+'/real/s.ytp'),r)
r=y('precomp','-osrep','lfol','C:\\ytool-wine-test.ytp'); t('-osrep output on C:',r[0]==0,r)
r=y('precomp','-mzlib','-X'+Z('ext/a/b'),'fol/a.bin','e.ytp'); t('-X full Z: path',r[0]==0 and os.path.isdir(T+'/ext/a/b'),r)
r=y('analyze','lfol'); t('analyze a linked folder',r[0]==0,r)
os.makedirs(T+'/cyc/s'); shutil.copy(f,T+'/cyc/a.bin'); os.symlink('.',T+'/cyc/l1'); os.symlink('..',T+'/cyc/s/l2'); os.symlink(T+'/real',T+'/cyc/good')
r=y('precomp','-mzlib','cyc','cyc.ytp'); t('links to a folder above: skipped, said aloud',r[0]==0 and r[1].count('a link to a folder above it')==2,r)
r=y('decode','cyc.ytp','cyco'); t('   and its decode',r[0]==0 and same('cyc/a.bin','cyco/a.bin') and same('real','cyco/good') and not os.path.exists(T+'/cyco/l1'),r)
os.makedirs(T+'/un/p'); shutil.copy(f,T+'/un/a.bin'); os.chmod(T+'/un/p',0)
r=y('precomp','-mzlib','un','un.ytp'); t('folder that cannot be read: error',r[0]==1 or os.geteuid()==0,r)
os.makedirs(T+'/ul'); shutil.copy(f,T+'/ul/a.bin'); os.symlink(T+'/un/p',T+'/ul/l')
r=y('precomp','-mzlib','ul','ul.ytp'); t('   a link to it: warning',r[0]==0 and ('cannot be opened' in r[1] or os.geteuid()==0),r); os.chmod(T+'/un/p',0o755)
r=y('precomp','-mzlib','fol/a.bin','link'); t('precomp to a folder: error',r[0]==1,r)
jp='\u65e5'*36; os.makedirs(T+'/u/'+jp+'/'+jp); shutil.copy(f,T+'/u/'+jp+'/'+jp+'/\u00f1.bin')
r=y('precomp','-mzlib','u','u.ytp'); r=y('decode','u.ytp','uo'); t('path lengths in characters, not bytes',r[0]==0 and same('u','uo'),r)
r=y('precomp','-mzlib','-X\\\\nohost\\s','fol/a.bin','un.ytp'); t('-X unreachable share: error',r[0]==1,r)
left=[p for p in os.listdir(T) if p.startswith('ytool_')]; t('no temporary files left '+str(left),not left)
shutil.rmtree(os.path.dirname(T)); subprocess.run(['wine','cmd','/c','del C:\\ytool-wine-test.ytp'],stdin=-3,stdout=-3,stderr=-3)
print('-- wine-folders: %s --'%('%d FAIL'%bad if bad else 'ok')); sys.exit(bad>0)
