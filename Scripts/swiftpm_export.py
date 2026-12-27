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
    total = 0

    def visit(node):
        nonlocal total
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
                    or target.get('resources') or target.get('plugin_usages')):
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
                if size > 512*1024 or total > 2*1024*1024 or len(files) >= 119:
                    raise ValueError('Package exceeds phone import limits')
                data = src.read_bytes()
                data.decode('utf8')
                files[f'Sources/{name}/{src.name}'] = data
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
