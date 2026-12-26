"""Show the most recent package solver failure, including the first conflict."""
import re
import sys
from pathlib import Path

def summarize(text):
    lines=text.splitlines()
    markers=[i for i,line in enumerate(lines) if re.search(r'\^{8,}\s*$',line) and 'NOTE:' not in line]
    if markers:
        end=markers[-1]
        lower=markers[-2]+1 if len(markers)>1 else 0
        lines=lines[lower:end]
    start=next((i for i in reversed(range(len(lines))) if re.search(
        r'ERROR: unable to select packages|ERROR: unsatisfiable constraints|ERROR: unable to install|ERROR: failed to fetch',lines[i],re.I)),None)
    if start is None:
        return '\n'.join(lines[-55:])
    block=lines[start:]
    keep=[x for i,x in enumerate(block) if i<28 or re.search(
        r'conflicts:|breaks:|no such package|required by:|^  \S+.*:$|ERROR:|WARNING:',x)]
    return '\n'.join(keep[:90])

if __name__=='__main__':
    path=Path(sys.argv[1])
    if not path.is_file():
        sys.exit(f'No log at {path}')
    with path.open('rb') as f:
        f.seek(max(0,path.stat().st_size-2**21))
        text=f.read().decode(errors='replace')
    print(summarize(text))
    print(f'Full log: {path}')
