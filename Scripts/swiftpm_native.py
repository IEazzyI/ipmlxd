"""Run a trusted Swift package or Xcode scheme with its original manifest."""
import base64
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import zipfile


def inside(root, rel):
    path = (root / rel).resolve(strict=True)
    if not path.is_relative_to(root.resolve()):
        raise ValueError('Expected a path inside the selected repository')
    return path


def stage_app(path, output):
    output.mkdir()
    seen = set()
    total = 0

    def add(name, size, read):
        nonlocal total
        if (not re.fullmatch(r'[a-zA-Z_][a-zA-Z0-9_-]{0,99}\.(swift|h|hpp|m|mm)|project\.json', name)
                or name.lower() in seen or len(seen) >= 33):
            raise ValueError(f'Invalid or duplicate app file: {name}')
        total += size
        if size > 8*1024**2 or total > 16*1024**2:
            raise ValueError('Oversized app export')
        seen.add(name.lower())
        with (output / name).open('xb') as stream:
            stream.write(read())

    if path.is_file():
        with zipfile.ZipFile(path) as z:
            for entry in z.infolist():
                add(entry.filename, entry.file_size, lambda: z.read(entry))
    else:
        for src in path.iterdir():
            if src.name.startswith('.'):
                continue
            if src.is_symlink() or not src.is_file():
                raise ValueError('Expected flat app sources')
            add(src.name, src.stat().st_size, src.read_bytes)
    if not any(output.glob('*.swift')):
        raise ValueError('Missing application Swift files')
    meta = output/'project.json'
    settings = json.loads(meta.read_text()) if meta.exists() else {}
    if meta.exists():
        meta.unlink()
    if settings.get('swiftPackages'):
        raise ValueError('Use the original Package.swift for libraries. Remove duplicate embedded modules from the app export.')
    for name, value in settings.get('resources', {}).items():
        if not re.fullmatch(r'[a-zA-Z0-9_][a-zA-Z0-9_.-]*\.(png|jpg|jpeg|json|txt|html|css|mp3|wav|ttf|otf|pdf|plist)', name) or name.lower()=='info.plist':
            raise ValueError('Invalid resource path')
        with (output/name).open('xb') as stream:
            stream.write(base64.b64decode(value, validate=True))
    return settings


def spec(package, product, settings, bridge):
    bundle = settings.get('identifier', 'dev.ipmlxd.preview')
    version = settings.get('version', '1.0')
    build = settings.get('build', '1')
    if not re.fullmatch(r'[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+', bundle):
        raise ValueError('Invalid bundle identifier')
    if not all(re.fullmatch(r'[0-9]+(?:\.[0-9]+){0,2}', v) for v in [build, version]):
        raise ValueError('Invalid app version')
    if not re.fullmatch(r'[A-Za-z_][\w.-]*', product):
        raise ValueError('Invalid library product')
    opts = dict(PRODUCT_BUNDLE_IDENTIFIER=bundle, GENERATE_INFOPLIST_FILE='YES',
                INFOPLIST_KEY_UILaunchScreen_Generation='YES', PRODUCT_MODULE_NAME='Demo',
                CURRENT_PROJECT_VERSION=build, MARKETING_VERSION=version,
                SWIFT_VERSION='6.0' if settings.get('language') == '6' else '5.0',
                CLANG_CXX_LANGUAGE_STANDARD='c++17')
    if bridge:
        opts['SWIFT_OBJC_BRIDGING_HEADER'] = 'App/Bridging.h'
    deps = [dict(package=package.name, product=product)]
    for name in settings.get('frameworks', []):
        if not re.fullmatch(r'[a-zA-Z][a-zA-Z0-9_]*',name):
            raise ValueError('Invalid framework')
        deps.append(dict(sdk=name+'.framework'))
    target = dict(type='application',platform='iOS',deploymentTarget='17.0',
                  sources=['App'],dependencies=deps,settings=dict(base=opts))
    return dict(name='Demo',packages={package.name:dict(path=os.path.relpath(package,Path('native-work').resolve()))},
                targets={'Demo':target},schemes={'Demo':{'build':{'targets':{'Demo':'all'}}}})


def main():
    root = Path('external').resolve(strict=True)
    out = Path('native-output').resolve()
    out.mkdir()
    work = Path('native-work').resolve()
    work.mkdir()
    project = inside(root,os.environ['PROJECT'])
    scheme = os.environ['SCHEME']
    if not re.fullmatch(r'[\w][\w .+-]{0,127}', scheme):
        raise ValueError('Invalid scheme')
    mode = os.environ['MODE']
    log = (out/'build.log').open('w')

    def run(args, cwd=work):
        with subprocess.Popen(args, cwd=cwd, text=True, errors='replace',
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT) as proc:
            for line in proc.stdout:
                log.write(line)
                print('  '+line.rstrip(),flush=True)
        log.flush()
        if proc.returncode:
            raise RuntimeError(f'{args[0]} returned {proc.returncode}')

    if mode=='macos-test':
        run(['swift','test','--package-path',str(project),'--configuration','release'])
        if (project/'Package.resolved').is_file():
            shutil.copy2(project/'Package.resolved',out)
        return
    if mode=='ios-app':
        if not (project/'Package.swift').is_file():
            raise ValueError('Choose the directory containing Package.swift')
        cfg=stage_app(inside(root,os.environ['APP']),work/'App')
        data=spec(project,scheme,cfg,(work/'App/Bridging.h').exists())
        (work/'project.json').write_text(json.dumps(data))
        run(['xcodegen','generate','--spec','project.json'])
        project=work/'Demo.xcodeproj'
        scheme='Demo'
    elif mode!='ios-scheme':
        raise ValueError('Unknown mode')
    flags=[]
    cwd=project
    if project.suffix in ('.xcodeproj','.xcworkspace'):
        cwd=project.parent
        flags=['-project' if project.suffix=='.xcodeproj' else '-workspace',str(project)]
    elif not (project/'Package.swift').is_file():
        raise ValueError('Missing Xcode project, workspace or Swift package')
    derived=work/'Derived'
    args=['xcodebuild',*flags,'-scheme',scheme,'-destination','generic/platform=iOS',
          '-configuration','Release','-derivedDataPath',str(derived)]
    if os.environ.get('TRUSTED_EXTENSIONS')=='true':
        args+=['-skipMacroValidation','-skipPackagePluginValidation']
    run(args+['-resolvePackageDependencies'],cwd)
    run(args+['build','CODE_SIGNING_ALLOWED=NO','CODE_SIGNING_REQUIRED=NO'],cwd)
    products=derived/'Build/Products/Release-iphoneos'
    apps=list(products.glob('*.app'))
    if len(apps)>1 or (mode=='ios-app' and not apps):
        raise ValueError('Expected one application product')
    if apps:
        payload=work/'Payload'
        payload.mkdir()
        shutil.copytree(apps[0],payload/apps[0].name,symlinks=True)
        run(['ditto','-c','-k','--keepParent','Payload',str(out/'Demo-unsigned.ipa')])
    else:
        (out/'products.txt').write_text('\n'.join(sorted(p.name for p in products.iterdir())))
    for lock in [project/'Package.resolved',project/'project.xcworkspace/xcshareddata/swiftpm/Package.resolved',
                 project/'xcshareddata/swiftpm/Package.resolved']:
        if lock.is_file():
            shutil.copy2(lock,out)
            break


if __name__=='__main__':
    main()
