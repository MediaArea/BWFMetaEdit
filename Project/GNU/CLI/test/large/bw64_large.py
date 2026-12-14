#!/usr/bin/env python3
"""Generate and check RIFF/RF64/BW64 test files around 4 GiB, for bw64_large.sh.

gen OUT HDR DS64 [dsreal] CHUNK...
    HDR: RIFF, RF64 or BW64; DS64: 1 to write a ds64 chunk, 0 otherwise; dsreal: data 32-bit size is the real size (if < 4 GiB)
    CHUNK: id[:size], id in fmt, chna, axml, data, JUNK, FLLR, bext, bxml, xtra...; size is a Python expression (G=2**30, M=2**20)
    Big payloads are mostly holes (zeros) with 1 MiB markers at both ends, axml payloads are valid XML padded with spaces.
check ORIG NEW HDR [changed=id,id...] [nods64]
    Checks the structure of NEW (header, ds64 sizes and table, 32-bit sizes, JUNK placeholder) and that the chunks of ORIG
    not listed in changed are byte identical in NEW. Exit code 1 on error.
axmlfile OUT SIZE
    Writes a valid XML file of SIZE bytes, for --in-axml.
sparse FILE...
    Deallocates the zero blocks of files (Windows: fsutil; Linux: fallocate --dig-holes; other: nothing).
dump FILE
    Shows the chunks of FILE.
"""
import struct, sys, os, hashlib, subprocess, shutil

AXML = b'<?xml version="1.0" encoding="UTF-8"?>\n<ebuCoreMain xmlns="urn:ebu:metadata-schema:ebuCore_2016"><coreMetadata><format><audioFormatExtended><audioProgramme audioProgrammeID="APR_1001" audioProgrammeName="Test"><audioContentIDRef>ACO_1001</audioContentIDRef></audioProgramme></audioFormatExtended></format></coreMetadata></ebuCoreMain>\n'
IDS = [(1, 'ATU_00000001', 'AT_00031001_01', 'AP_00031001'), (2, 'ATU_00000002', 'AT_00031002_01', 'AP_00031002')]

def chna_payload(ids):
    p = struct.pack('<HH', len(set(i[0] for i in ids)), len(ids))
    for t, uid, tr, pr in ids:
        p += struct.pack('<H', t) + uid.encode().ljust(12, b'\0') + tr.encode().ljust(14, b'\0') + pr.encode().ljust(11, b'\0') + b'\0'
    return p

G = 2**30
M = 2**20
MARK_A = bytes(range(256)) * 4096
MARK_B = bytes(reversed(range(256))) * 4096
FMT = struct.pack('<HHIIHH', 1, 2, 48000, 48000*6, 6, 24)

def axml_text(size):
    head = AXML.split(b'</ebuCoreMain>')[0] + b'<!--'
    tail = b'-->' + b'</ebuCoreMain>\n'
    assert size >= len(head) + len(tail)
    return head, size - len(head) - len(tail), tail

def write_payload(f, cid, size):
    """Write the payload of a chunk; big payloads are mostly a hole (zeros) or spaces (axml)."""
    if cid == 'fmt ':
        f.write(FMT); return
    if cid == 'chna':
        f.write(chna_payload(IDS)); return
    if cid == 'axml':
        head, n, tail = axml_text(size)
        f.write(head)
        blk = b' ' * (64*M)
        while n:
            k = min(n, len(blk)); f.write(blk[:k]); n -= k
        f.write(tail); return
    if size <= 2*len(MARK_A):
        f.write((MARK_A * (size // len(MARK_A) + 1))[:size]); return
    f.write(MARK_A); f.seek(size - 2*len(MARK_A), 1); f.write(MARK_B)

def default_size(cid):
    return {'fmt ': 16, 'chna': len(chna_payload(IDS)), 'axml': len(AXML) + 16, 'JUNK': 28, 'bext': 602}.get(cid, 1000)

def gen(out, hdr, ds64, specs, dsreal=False):
    chunks = []
    for s in specs:
        cid, _, sz = s.partition(':')
        cid = (cid + '   ')[:4]
        chunks.append((cid, eval(sz, {'G': G, 'M': M}) if sz else default_size(cid)))
    data_size = next((sz for cid, sz in chunks if cid == 'data'), 0)
    table = [(cid, sz) for cid, sz in chunks if cid != 'data' and sz >= 0xFFFFFFFF]
    ds_len = 28 + 12*len(table)
    body = sum(8 + sz + (sz & 1) for cid, sz in chunks)
    riff = 4 + (8 + ds_len if ds64 else 0) + body
    if os.path.exists(out): os.remove(out)
    open(out, 'wb').close()
    if os.name == 'nt':  # holes are not created by default on Windows
        subprocess.run(['fsutil', 'sparse', 'setflag', out.replace('/', '\\')], check=True, stdout=subprocess.DEVNULL)
    with open(out, 'r+b') as f:
        if ds64:
            f.write(hdr.encode() + struct.pack('<I', 0xFFFFFFFF) + b'WAVE')
            ds = struct.pack('<QQQI', riff, data_size, data_size // 6, len(table))
            for cid, sz in table: ds += cid.encode() + struct.pack('<Q', sz)
            f.write(b'ds64' + struct.pack('<I', ds_len) + ds)
        else:
            assert riff <= 0xFFFFFFFF, 'needs ds64'
            f.write(hdr.encode() + struct.pack('<I', riff) + b'WAVE')
        for cid, sz in chunks:
            if ds64 and (sz >= 0xFFFFFFFF or (cid == 'data' and not dsreal)):
                raw = 0xFFFFFFFF
            else:
                assert sz < 0xFFFFFFFF or (cid == 'data' and dsreal and sz == 0xFFFFFFFF), cid
                raw = sz
            f.write(cid.encode() + struct.pack('<I', raw))
            write_payload(f, cid, sz)
            if sz & 1: f.write(b'\0')
        f.truncate()
    print('generated %s: %s, %d bytes (%s)' % (out, hdr + ('+ds64' if ds64 else ''), os.path.getsize(out), hex(os.path.getsize(out))))

def parse(path):
    size = os.path.getsize(path)
    out = dict(filesize=size, chunks=[], errors=[])
    with open(path, 'rb') as f:
        h = f.read(12); out['hdr'] = h[:4].decode('latin-1'); out['size'] = struct.unpack('<I', h[4:8])[0]
        pos = 12; ds64 = None
        while pos + 8 <= size:
            f.seek(pos); cid = f.read(4); raw = struct.unpack('<I', f.read(4))[0]; sz = raw
            if cid == b'ds64':
                b = f.read(raw)
                r, d, s, n = struct.unpack('<QQQI', b[:28])
                tbl = [(b[28+12*i:32+12*i].decode('latin-1'), struct.unpack('<Q', b[32+12*i:40+12*i])[0]) for i in range(n)]
                ds64 = dict(riffSize=r, dataSize=d, sampleCount=s, table=tbl, chunkSize=raw)
            if raw == 0xFFFFFFFF and ds64:
                if cid == b'data': sz = ds64['dataSize']
                else:
                    for c, s2 in ds64['table']:
                        if c.encode() == cid: sz = s2; break
            out['chunks'].append(dict(id=cid.decode('latin-1'), raw=raw, size=sz, off=pos+8))
            pos += 8 + sz + (sz & 1)
        out['end'] = pos; out['ds64'] = ds64
    return out

def md5(path, c):
    m = hashlib.md5(); left = c['size']
    with open(path, 'rb') as f:
        f.seek(c['off'])
        while left:
            b = f.read(min(left, 64*M))
            if not b: break
            m.update(b); left -= len(b)
    return m.hexdigest()

def check(orig, new, hdr, changed=(), nods64=False):
    a, b = parse(orig), parse(new); ok = True
    def chk(c, msg):
        nonlocal ok
        print(('  OK  ' if c else '  NOK ') + msg); ok &= bool(c)
    print('  %s %s size=%s filesize=%d (%s)' % (b['hdr'], 'ds64' if b['ds64'] else 'no-ds64', hex(b['size']), b['filesize'], hex(b['filesize'])))
    print('  chunks:', ' '.join('%s(%s%s)' % (c['id'].strip(), hex(c['raw']), '' if c['raw'] == c['size'] else '->' + hex(c['size'])) for c in b['chunks']))
    if b['ds64']: print('  ds64:', {k: (hex(v) if isinstance(v, int) else v) for k, v in b['ds64'].items()})
    chk(b['hdr'] == hdr, 'header %s (expected %s)' % (b['hdr'], hdr))
    chk(b['end'] == b['filesize'], 'chunks cover the whole file')
    data = next((c for c in b['chunks'] if c['id'] == 'data'), None)
    if b['ds64']:
        d = b['ds64']
        chk(not nods64, 'ds64 present')
        chk(b['size'] == 0xFFFFFFFF, 'top-level size 0xFFFFFFFF')
        chk(d['riffSize'] == b['filesize'] - 8, 'ds64 riffSize == filesize-8')
        chk(data and d['dataSize'] == data['size'], 'ds64 dataSize == data size')
        if b['hdr'] == 'BW64':
            chk(d['sampleCount'] == 0 or d == a['ds64'], 'ds64 dummy == 0 (BW64), or ds64 not rewritten')
        else:
            chk(data and d['sampleCount'] == data['size'] // 6, 'ds64 sampleCount (RF64)')
        odata = next((c for c in a['chunks'] if c['id'] == 'data'), None)
        if data and odata:
            want = 0xFFFFFFFF if (odata['raw'] == 0xFFFFFFFF and a['ds64']) or data['size'] >= 0xFFFFFFFF else data['size']
            chk(data['raw'] == want, 'data 32-bit size %s (expected %s)' % (hex(data['raw']), hex(want)))
        big = [(c['id'], c['size']) for c in b['chunks'] if c['id'] not in ('data', 'ds64') and c['size'] >= 0xFFFFFFFF]
        chk(sorted(d['table']) == sorted(big), 'ds64 table %s == chunks >= 0xFFFFFFFF %s' % (d['table'], big))
        for c in b['chunks']:
            if c['id'] != 'data' and c['raw'] == 0xFFFFFFFF:
                chk(any(t[0] == c['id'] for t in d['table']), c['id'] + ' with 0xFFFFFFFF has a table entry')
    else:
        chk(b['filesize'] - 8 <= 0xFFFFFFFF and b['size'] == b['filesize'] - 8, 'top-level size == filesize-8 and < 4 GiB')
    # JUNK placeholder for ds64 (EBU Tech 3306, ITU-R BS.2088): kept in RIFF files, becomes ds64 in 64-bit files
    first = a['chunks'][0] if a['chunks'] else None
    if first and first['id'] in ('JUNK', 'ds64') and first['size'] >= 28:
        nfirst = b['chunks'][0] if b['chunks'] else None
        if b['ds64']:
            chk(nfirst['id'] == 'ds64' and (nfirst['size'] == first['size'] or nfirst['size'] == 28 + 12*len(b['ds64']['table'])), 'JUNK placeholder became ds64 (%s -> %s %d bytes)' % (first['id'], nfirst['id'], nfirst['size']))
        else:
            chk(nfirst['id'] == 'JUNK' and nfirst['size'] == first['size'], 'JUNK placeholder kept first (%s -> %s %d bytes)' % (first['id'], nfirst['id'], nfirst['size']))
    for c in a['chunks']:
        if c['id'] in ('ds64', 'JUNK', 'FLLR') or c['id'].strip() in changed: continue
        n = next((x for x in b['chunks'] if x['id'] == c['id']), None)
        chk(n is not None and n['size'] == c['size'] and md5(orig, c) == md5(new, n), c['id'].strip() + ' intact (%d bytes)' % c['size'])
    return ok

def sparse(path):
    """Deallocate the all-zero blocks of a file, to keep test files without filling the disk."""
    if os.name != 'nt':
        if sys.platform.startswith('linux') and shutil.which('fallocate'):
            subprocess.run(['fallocate', '--dig-holes', path], check=False)
        return
    zero = bytes(M); ranges = []; pos = 0
    with open(path, 'rb') as f:
        while True:
            b = f.read(M)
            if not b: break
            if len(b) == M and b == zero:
                if ranges and ranges[-1][1] == pos: ranges[-1][1] = pos + M
                else: ranges.append([pos, pos + M])
            pos += len(b)
    p = path.replace('/', '\\')
    subprocess.run(['fsutil', 'sparse', 'setflag', p], check=True, stdout=subprocess.DEVNULL)
    for s, e in ranges:
        if e - s >= 64*M:
            subprocess.run(['fsutil', 'sparse', 'setrange', p, str(s), str(e - s)], check=True, stdout=subprocess.DEVNULL)

if __name__ == '__main__':
    cmd = sys.argv[1]
    if cmd == 'gen':
        args = sys.argv[5:]; dsreal = bool(args) and args[0] == 'dsreal'
        gen(sys.argv[2], sys.argv[3], sys.argv[4] == '1', args[1:] if dsreal else args, dsreal)
    elif cmd == 'check':
        opts = sys.argv[5:]
        changed = next((o.split('=')[1].split(',') for o in opts if o.startswith('changed=')), [])
        sys.exit(0 if check(sys.argv[2], sys.argv[3], sys.argv[4], changed, 'nods64' in opts) else 1)
    elif cmd == 'axmlfile':
        size = eval(sys.argv[3], {'G': G, 'M': M})
        with open(sys.argv[2], 'wb') as f: write_payload(f, 'axml', size)
    elif cmd == 'sparse':
        for p in sys.argv[2:]: sparse(p)
    elif cmd == 'dump':
        p = parse(sys.argv[2]); print(p['hdr'], hex(p['size']), p['filesize'], p['end'], p['ds64'])
        for c in p['chunks']: print(' ', c['id'], hex(c['raw']), c['size'])
