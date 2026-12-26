"""Static Gecko ABI check. Never execute target programs on the build host."""
from pathlib import Path
import re
import subprocess
import sys

app, runtime = (Path(arg).resolve(strict=True) for arg in sys.argv[1:3])
arch = sys.argv[3]
machine = {"aarch64": 183, "x86_64": 62}[arch]
engine = app / 'lib/elutorium/engine'
roots = (engine, runtime)
def elf(path):
    with path.open('rb') as f:
        header = f.read(20)
    if header[:6] != b'\x7fELF\x02\x01' or int.from_bytes(header[18:20], "little") != machine:
        raise SystemExit(f'Expected a {arch} ELF file: {path.name}')

def read(path, mode):
    return subprocess.check_output(['readelf', '-W', mode, str(path)], text=True, errors='replace')

libs = {}
for root in roots:
    for path in root.rglob('*.so*'):
        dest = path.resolve()
        if dest.is_relative_to(root) and dest.is_file():
            libs.setdefault(path.name, dest)
checked = {}
problems = set()
for binary in [engine/'firefox',engine/'libxul.so',engine/'libmozsqlite3.so']:
    elf(binary)
    for name in re.findall(r'Shared library: \[([^\]]+)\]', read(binary, '-d')):
        if name not in libs:
            problems.add('Missing '+name)
    provider = None
    for line in read(binary, '-V').splitlines():
        if 'File: ' in line:
            provider = line.split('File: ')[1].split()[0]
        if provider not in libs or 'Name: ' not in line:
            continue
        version = line.split('Name: ')[1].split()[0]
        if not version.startswith(('GLIBC_', 'GLIBCXX_', 'NSS_', 'CXXABI_')):
            continue
        if provider not in checked:
            elf(libs[provider])
            definitions = read(libs[provider], '-V').split('Version needs section')[0]
            checked[provider] = set(re.findall(r'Name: (\S+)', definitions))
        if version not in checked[provider]:
            problems.add(f'{provider} lacks {version} for {binary.name}')
if problems:
    raise SystemExit('\n'.join(sorted(problems)))
print(f'{arch} direct dependencies and core ABI versions checked')
