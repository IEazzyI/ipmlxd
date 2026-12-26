"""Run a trusted ipmlxd source export on an isolated macOS CI runner."""
import base64, json, os, platform, plistlib, re, subprocess, sys, tempfile, time, zipfile
from pathlib import Path

def run(*args, timeout=120):
    return subprocess.run(args, check=True, timeout=timeout, text=True,
                          stdout=subprocess.PIPE).stdout.strip()

def stage(archive, root):
    with zipfile.ZipFile(archive) as z:
        if len(z.infolist()) > 120 or sum(i.file_size for i in z.infolist()) > 32*1024**2:
            raise ValueError('Project exceeds limits')
        for entry in z.infolist():
            name = entry.filename
            if not re.fullmatch(r'[\w][\w .-]{0,127}\.(?:m|mm|c|cpp|h|swift)|project\.json', name):
                raise ValueError('Expected a flat ipmlxd source ZIP')
            with (root/name).open('xb') as f:
                f.write(z.read(entry))
    cfg = json.loads((root/'project.json').read_text())
    if not re.fullmatch(r'[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+', cfg['identifier']):
        raise ValueError('Invalid bundle identifier')
    package_order(cfg.get('swiftPackages',{}))
    resources=cfg.get('resources',{})
    if not isinstance(resources,dict) or len(resources)>20:
        raise ValueError('Invalid resources')
    for name in resources:
        if not re.fullmatch(r'[\w][\w .-]*\.\w+',name) or name.lower()=='info.plist':
            raise ValueError('Invalid resource name')
    return cfg

def package_order(packages):
    if not isinstance(packages,dict) or len(packages)>8:
        raise ValueError('Invalid package count')
    deps={}
    for name,files in packages.items():
        if not re.fullmatch('[A-Za-z_][A-Za-z0-9_]{0,59}',name) or not isinstance(files,dict) or not 1<=len(files)<=32:
            raise ValueError('Invalid module')
        deps[name]=set()
        for path,source in files.items():
            if not re.fullmatch(r'[\w][\w .-]*\.swift',path) or not isinstance(source,str):
                raise ValueError('Invalid Swift source')
            imports=re.findall(r'(?m)^\s*(?:@\w+\s+)*(?:public\s+)?import\s+(\w+)',source)
            deps[name].update(set(imports).intersection(packages)-{name})
    order=[]
    while deps:
        ready=sorted(k for k,v in deps.items() if v.issubset(order))
        if not ready:
            raise ValueError('Dependency cycle: '+', '.join(sorted(deps)))
        for name in ready:
            order.append(name)
            del deps[name]
    return order

def build(root, cfg):
    app = root/'Demo.app'
    app.mkdir()
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=cfg['identifier'],CFBundleExecutable='Demo',
        CFBundleName='Demo',CFBundlePackageType='APPL',CFBundleVersion='1',
        CFBundleShortVersionString='1.0',MinimumOSVersion='17.0',
        UIDeviceFamily=[1],UILaunchScreen={})))
    for name,data in cfg.get('resources',{}).items():
        with (app/name).open('xb') as resource:
            resource.write(base64.b64decode(data,validate=True))
    swift = sorted(root.glob('*.swift'))
    native = sorted(p for p in root.iterdir() if p.suffix in {'.m','.mm','.c','.cpp'})
    if bool(swift)==bool(native):
        raise ValueError('Select either Swift or Objective-C sources')
    sdk = run('xcrun','--sdk','iphonesimulator','--show-sdk-path')
    target = platform.machine()+'-apple-ios17.0-simulator'
    common = ['-target',target,'-g']
    args = []
    if swift:
        linker='swiftc'
        args=['-sdk',sdk,'-parse-as-library','-Onone','-swift-version',
              '6' if cfg.get('language')=='6' else '5',*swift]
        packages=cfg.get('swiftPackages',{})
        modules=root/'Modules'
        modules.mkdir()
        args+=['-I',modules]
        for name in package_order(packages):
            folder=modules/name
            folder.mkdir()
            for filename,body in packages[name].items():
                with (folder/filename).open('x') as f:
                    f.write(body)
            obj=modules/(name+'.o')
            run('xcrun','swiftc',*common,'-sdk',sdk,'-I',modules,'-parse-as-library',
                '-swift-version','6' if cfg.get('language')=='6' else '5',
                '-module-name',name,'-emit-module','-emit-module-path',modules/(name+'.swiftmodule'),
                '-whole-module-optimization','-emit-object',*sorted(folder.glob('*.swift')),'-o',obj)
            args.append(obj)
        if (root/'Bridging.h').exists():
            args+=['-import-objc-header',root/'Bridging.h']
    else:
        linker='clang++'
        args=['-isysroot',sdk]
        for source in native:
            obj=root/(source.name+'.o')
            opts=['-fobjc-arc'] if source.suffix in ('.m','.mm') else []
            if source.suffix in ('.cpp','.mm'):
                opts+=['-std=c++17']
            run('xcrun','clang',*common,'-isysroot',sdk,*opts,'-O0','-c',source,'-o',obj)
            args.append(obj)
    for name in ['UIKit','Foundation',*cfg.get('frameworks',[])]:
        if not re.fullmatch('[A-Za-z][A-Za-z0-9_]+',name):
            raise ValueError('Invalid framework')
        args+=['-framework',name]
    run('xcrun',linker,*common,*args,'-o',app/'Demo')
    run('codesign','--force','--sign','-',app)
    return app

def diagnose(app, identifier, out):
    devices=json.loads(run('xcrun','simctl','list','devices','available','-j'))['devices']
    candidates=[(tuple(map(int,r.split('iOS-')[1].split('-'))),d['udid'])
                for r,items in devices.items() if '.iOS-' in r
                for d in items if d['name'].startswith('iPhone')]
    _,device=max(candidates)
    def sim(command,*args):
        return run('xcrun','simctl',command,device,*args,timeout=180)
    sim('bootstatus','-b')
    try:
        sim('install',app)
        pid=str(int(sim('launch','--wait-for-debugger',identifier).split(':')[-1]))
        with (out/'lldb.txt').open('w') as log:
            subprocess.run(['xcrun','lldb','--batch','-p',pid,'-o','breakpoint set -n main',
                '-o','continue','-o','thread backtrace all','-o','frame variable',
                '-o','process detach'],stdout=log,stderr=subprocess.STDOUT,check=True,timeout=60)
        time.sleep(4)
        os.kill(int(pid),0)
        sim('io','screenshot',out/'screen.png')
        run('xcrun','xctrace','record','--template','Time Profiler','--device',device,
            '--attach',pid,'--time-limit','10s','--output',out/'CPU.trace')
        os.kill(int(pid),0)
    finally:
        sim('shutdown')

if __name__=='__main__':
    out=Path('diagnostic-results').resolve()
    out.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        root=Path(temp)
        if sys.argv[1]=='sample':
            (root/'App.swift').write_text('import SwiftUI\n@main struct Sample: App { var body: some Scene { WindowGroup { Text("ipmlxd") } } }')
            cfg={'identifier':'dev.ipmlxd.sample'}
        else:
            path=Path(sys.argv[1]).resolve()
            if path.parent!=Path('Diagnostics').resolve() or path.suffix!='.zip':
                raise ValueError('Use Diagnostics/name.zip')
            cfg=stage(path,root)
        diagnose(build(root,cfg),cfg['identifier'],out)
