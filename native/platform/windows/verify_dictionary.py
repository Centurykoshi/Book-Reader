"""Verify bundled dictionary inputs from the release tree (never reads a user book)."""
from pathlib import Path
import hashlib, json
EXPECTED_LIST_SHA='48163f37787c755eb9c5b1f892e9fd34cd0ffc96191eefaf4408b905aa0eeb46'
SOURCE_HASHES={
 'manifest.json':'ff36a8cd43f301d7258be2dffbb361dc802fefa8e2d6a9c3b0f6a4a968740ebf',
 'FreeDict-en-hi-source.tei.gz':'8464b71f03b02511c52c2021fd3b52a260b807731f2ef0afae975b650bebcb2e',
 'FreeDict-en-hi-GPL-2.0-or-later.txt':'91df39d1816bfb17a4dda2d3d2c83b1f6f2d38d53e53e41e8f97ad5ac46a0cad',
 'FreeDict-en-hi-AUTHORS.txt':'2ced3b69562232792ea37080f0083eadfba01aa7576ef2747001168ecc7dee4d',
 'NOTICE.txt':'4e15951496b37a56cd53d48d6bd6f5fb97c967f4a9e05a11578cbd67b5820750',
 'WordNet-3.0-LICENSE.txt':'7731175a77952e259390b496fab905e57118b8d19ad3a8383c67eee724ff443f',
 'WEB-THIRD-PARTY-NOTICES.txt':'9c64233d51779c0383c943357511d30c70d83b3da3f3260acb85b8b5506a314c',
 'build-dictionaries.py':'987a0481d61ba3da74e71c25f863118fbdcfbf8579a629931e4a1f8f6ad94acb',
}
def digest(data): return hashlib.sha256(data).hexdigest()

def verify_dictionary(flutter_assets:Path, checksums:Path):
    manifest=checksums.read_bytes().replace(b'\r\n',b'\n')
    if digest(manifest)!=EXPECTED_LIST_SHA: raise ValueError('unexpected dictionary checksum list')
    total=0; count=0
    for row in manifest.decode('ascii').splitlines():
        expected,filename=row.split('  ',1)
        data=(flutter_assets/filename).read_bytes()
        if digest(data)!=expected: raise ValueError('corrupt packaged dictionary shard: '+filename)
        total+=len(data); count+=1
    if (count,total)!=(53,7267188): raise ValueError('incomplete dictionary pack')
    for name,expected in SOURCE_HASHES.items():
        data=(flutter_assets/'assets/dictionary'/name).read_bytes()
        if not name.endswith('.gz'): data=data.replace(b'\r\n',b'\n')
        if digest(data)!=expected: raise ValueError('dictionary notice, manifest, or source differs: '+name)
    return {'verifiedShards':count,'compressedShardBytes':total,'verifiedSourceManifestAndNotices':len(SOURCE_HASHES)}

if __name__=='__main__':
    import sys
    print(json.dumps(verify_dictionary(Path(sys.argv[1]),Path(sys.argv[2])),indent=2))
