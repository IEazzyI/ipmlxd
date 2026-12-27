"""Prepare source-only Swift library targets for the ipmlxd package importer."""
import json
import re
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED


def swift(path, *args):
    out = subprocess.check_output(['swift', 'package', '--package-path', str(path), *args],
                                  text=True, timeout=240)
    return json.loads(out)


def collect(root, graph, describe):
    root = root.resolve()
    visited, modules, files = set(), set(), {}
    total = asset_bytes = asset_count = 0

    def visit(node):
        nonlocal total, asset_bytes, asset_count
        path = Path(node['path']).resolve()
        if not path.is_relative_to(root):
            raise ValueError('Dependency outside the package checkout')
        if path in visited:
            return
        visited.add(path)
        for child in node.get('dependencies', []):
            visit(child)
        info = describe(path)
        for target in info['targets']:
            if target['type'] in ('test', 'executable', 'snippet'):
                continue
            name = target['name']
            if (target['type'] != 'library' or target['module_type'] != 'SwiftTarget'
                    or target.get('plugin_usages')):
                raise ValueError(f'{name}: requires unsupported target features')
            if (not re.fullmatch('[a-zA-Z_][a-zA-Z_0-9]{0,59}', name)
                    or name.lower() in modules or len(modules) >= 8):
                raise ValueError(f'Invalid, duplicate or excess module: {name}')
            modules.add(name.lower())
            if not 1 <= len(target['sources']) <= 32:
                raise ValueError(f'{name}: expected 1–32 files')
            seen = set()
            for source in target['sources']:
                src = (path / target['path'] / source).resolve()
                if (not src.is_relative_to(path) or not src.is_file() or
                        not re.fullmatch(r'[a-zA-Z_][a-zA-Z_0-9-]{0,93}\.swift', src.name)
                        or src.name.lower() in seen or src.name == 'main.swift'):
                    raise ValueError(f'{name}: unsupported or duplicate source {source}')
                seen.add(src.name.lower())
                size = src.stat().st_size
                total += size
                if size > 512*1024 or total > 2*1024*1024 or len(files) >= 118:
                    raise ValueError('Package exceeds phone import limits')
                data = src.read_bytes()
                data.decode('utf8')
                files[f'Sources/{name}/{src.name}'] = data
            for resource in target.get('resources', []):
                if not isinstance(resource,dict) or not resource.get('path'):
                    raise ValueError('Missing resource path')
                src = (path / target['path'] / resource['path']).resolve()
                folder = (path / target['path']).resolve()
                if (not folder.is_relative_to(path) or not src.is_relative_to(folder)
                        or not src.is_file() or not re.fullmatch(
                            r'[a-z0-9_][a-z0-9_ .-]{0,95}\.(png|jpg|jpeg|gif|json|txt|html|css|mp3|wav|ttf|otf|pdf|plist|strings|stringsdict|csv|xml|dat|svg)',
                            src.name, re.I|re.ASCII) or src.name.lower()=='info.plist'):
                    raise ValueError(f'{name}: use native Xcode build for this resource')
                key=src.name
                if src.parent.name.endswith('.lproj'):
                    if not re.fullmatch(r'[A-Za-z0-9_-]{1,32}\.lproj',src.parent.name):
                        raise ValueError('Unsupported localization')
                    key=src.parent.name+'/'+key
                size=src.stat().st_size
                asset_count+=1
                asset_bytes+=size
                if (size>1024**2 or asset_count>48 or asset_bytes>2*1024**2
                        or key.lower() in seen or len(files)>=118):
                    raise ValueError('Resource limit or collision')
                seen.add(key.lower())
                files[f'Sources/{name}/{key}']=src.read_bytes()
    visit(graph)
    if not modules:
        raise ValueError('No library targets')
    files['Package.swift'] = (root/'Package.swift').read_bytes()
    return files


if __name__ == '__main__':
    root = Path(sys.argv[1]).resolve()
    graph = swift(root, 'show-dependencies', '--format', 'json')
    files = collect(root, graph, lambda path: swift(path, 'describe', '--type', 'json'))
    with ZipFile('ipmlxd-package.zip', 'w', compression=ZIP_DEFLATED) as archive:
        for name, data in sorted(files.items()):
            archive.writestr(name, data)
    print(f'Packaged {len(files)-1} Swift sources')
