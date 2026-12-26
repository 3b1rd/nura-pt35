"""Offline release logic tests using synthetic assets and GPG status records."""
import importlib.util
import tempfile
from pathlib import Path
import json
import hashlib

spec = importlib.util.spec_from_file_location('fetch',Path(__file__).resolve().parents[1]/'tools/browser/fetch.py')
f = importlib.util.module_from_spec(spec)
spec.loader.exec_module(f)
def reject(fn):
    try:
        fn()
    except ValueError:
        return
    raise AssertionError('Accepted invalid input')

def status(primary):
    return '[GNUPG:] VALIDSIG ' + 'A'*40 + ' 2026-01-01 1 0 4 0 22 8 00 ' + primary
f.check_status(status(f.SIGNER))
reject(lambda:f.check_status(status('B'*40)))
reject(lambda:f.check_status(status(f.SIGNER)+'\n[GNUPG:] EXPKEYSIG bad'))
reject(lambda:f.check_status(''))
names = ['elutorium-1.2.0.'+a+'.flatpak' for a in ('aarch64','x86_64')]
r=dict(tag_name='v1.2.0',prerelease=True,published_at='2026-12-27',
       assets=[dict(name=n,state='uploaded') for n in names+[f.CERT,f.SIGNATURE,f.MANIFEST]])
releases=[dict(r,draft=True,published_at='2026-12-28'),dict(r,tag_name='v1.1.7',published_at='2026-12-26'),r]
assert f.select(releases,'x86_64')[1]==names[1]
reject(lambda:f.select(releases[:2],'aarch64'))
reject(lambda:f.select([dict(r,assets=r['assets'][:-1])],'aarch64'))
body=b'test-flatpak'
manifest=(hashlib.sha256(body).hexdigest()+'  '+names[0]+'\n').encode()
downloads=[]
def fetch(url,dest,limit):
    if url.startswith(f.API):
        dest.write_text(json.dumps(releases))
    elif dest.name==f.MANIFEST:
        dest.write_bytes(manifest)
    elif dest.name==names[0]:
        downloads.append(url)
        dest.write_bytes(body)
    else:
        dest.write_bytes(b'fixture')
f.fetch=fetch
f.verify=lambda folder:f.check_status(status(f.SIGNER))
with tempfile.TemporaryDirectory() as tmp:
    get=lambda:f.acquire('aarch64',Path(tmp))
    p=get()
    assert get()==p and len(downloads)==1
    p.write_bytes(b'corrupt')
    assert get().read_bytes()==body and len(downloads)==2
    p.unlink()
    body=b'bad'
    reject(get)
    assert not p.exists()
    manifest*=2
    reject(get)
print('Release selection, signer status, digest and cache checks passed')
