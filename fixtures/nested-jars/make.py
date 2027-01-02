# Makes two Spring Boot jars with the same contents:
# python3 make.py <build directory> <JDK home> <spring-boot-loader jar>
# Both libraries have the class `dup.Which` and the file `dup/which.txt`, and
# the classpath index lists them the other way round than the jar has them.
# The third library has classes and files for several releases of Java. The
# first has classes that only its reachability metadata names.
import sys,zipfile,io,pathlib,subprocess,os,shutil
S=pathlib.Path(__file__).resolve().parent
P=pathlib.Path(sys.argv[1]); J=pathlib.Path(sys.argv[2])/'bin'; loader=sys.argv[3]
def javac(out,srcs,cp=None,rel='17'):
    out.mkdir(parents=True,exist_ok=True)
    subprocess.run([str(J/'javac'),'--release',rel,'-d',str(out),*(['-cp',str(cp)] if cp else []),*map(str,srcs)],check=True)
B=P/'bin'
shutil.rmtree(B,ignore_errors=True)
javac(B/'main',[S/'app/Main.java',S/'app/own/Both.java',S/'a/dup/Which.java',S/'v/base/mr/Version.java',S/'v/base/mr/Holder.java'])
def add(z,name,data,store=True):
    i=zipfile.ZipInfo(name,(2026,1,1,0,0,0)); z.writestr(i,data,compress_type=zipfile.ZIP_STORED if store else zipfile.ZIP_DEFLATED)
def jar(entries):
    b=io.BytesIO()
    with zipfile.ZipFile(b,'w') as z:
        for n,d in entries: add(z,n,d,False)
    return b.getvalue()
def tree(root,skip=()):
    return [(str(f.relative_to(root)),f.read_bytes()) for f in sorted(root.rglob('*')) if f.is_file() and f.suffix!='.java' and not str(f.relative_to(root)).startswith(skip)]
libs={}
for l in 'ab':
    out=B/l; javac(out,list((S/l).rglob('*.java')),B/'main')
    libs[l]=jar([('META-INF/MANIFEST.MF',b'Manifest-Version: 1.0\r\n\r\n')]+tree(out)+tree(S/l))
mr=[('META-INF/MANIFEST.MF',b'Manifest-Version: 1.0\r\nMulti-Release: true\r\n\r\n')]
for r,rel in [('base','17'),('17','17'),('21','21'),('22','21'),('25','21')]:
    out=B/f'mr-{r}'; javac(out,list((S/'v'/r).rglob('*.java')),rel=rel)
    prefix='' if r=='base' else f'META-INF/versions/{r}/'
    mr+=[(prefix+n,d) for n,d in tree(out)+tree(S/'v'/r)]
libs['mr']=jar(mr)
main=B/'main'
app=[('BOOT-INF/classes/'+n,d) for n,d in tree(main,skip=('dup','mr'))]+[('BOOT-INF/classes/own/which.txt',(S/'app/own/which.txt').read_bytes())]
def boot(path,order,idx):
    with zipfile.ZipFile(path,'w') as z:
        add(z,'META-INF/MANIFEST.MF',b'Manifest-Version: 1.0\r\nMain-Class: org.springframework.boot.loader.launch.JarLauncher\r\nStart-Class: probe.Main\r\nSpring-Boot-Classes: BOOT-INF/classes/\r\nSpring-Boot-Lib: BOOT-INF/lib/\r\nSpring-Boot-Classpath-Index: BOOT-INF/classpath.idx\r\n\r\n')
        with zipfile.ZipFile(loader) as src:
            for i in src.infolist():
                if i.filename.startswith('org/springframework/boot/loader/') : add(z,i.filename,src.read(i),False)
        add(z,'BOOT-INF/',b'')
        add(z,'BOOT-INF/classes/',b'')
        for n,d in app: add(z,n,d,False)
        add(z,'BOOT-INF/lib/',b'')
        for l in order: add(z,f'BOOT-INF/lib/{l}.jar',libs[l])
        add(z,'BOOT-INF/classpath.idx',''.join(f'- "BOOT-INF/lib/{l}.jar"\n' for l in idx).encode(),False)
boot(P/'ab-idx-ba.jar',['a','b','mr'],['b','a','mr'])
boot(P/'ba-idx-ab.jar',['b','a','mr'],['a','b','mr'])
