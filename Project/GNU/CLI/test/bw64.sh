#!/usr/bin/env bash

script_path="${PWD}/test"
. ${script_path}/helpers.sh

test="bw64"

command -v python3 >/dev/null 2>&1 || { echo "SKIP: ${test}, python3 not found" >&${fd}; exit 77; }

mkdir "${test}" || fatal "internal" "mkdir failed"

# BW64 (ITU-R BS.2088) test files generator and checker
cat > "${test}/bw64.py" <<'EOF'
import struct, sys, hashlib

AXML = b'<?xml version="1.0" encoding="UTF-8"?>\n<ebuCoreMain xmlns="urn:ebu:metadata-schema:ebuCore_2016"><coreMetadata><format><audioFormatExtended><audioProgramme audioProgrammeID="APR_1001" audioProgrammeName="Test"/></audioFormatExtended></format></coreMetadata></ebuCoreMain>\n'
DATA_LEN = 48000 * 6 // 4
IDS = [(1, 'ATU_00000001', 'AT_00031001_01', 'AP_00031001'), (2, 'ATU_00000002', 'AT_00031002_01', 'AP_00031002')]

def chunk(cid, payload, size=None):
    b = cid + struct.pack('<I', len(payload) if size is None else size) + payload
    return b + (b'\0' if len(payload) % 2 else b'')

def make(path, kind):
    fmt = struct.pack('<HHIIHH', 1, 2, 48000, 48000*6, 6, 24)
    data = bytes((i * 7) & 0xFF for i in range(DATA_LEN))
    chna = struct.pack('<HH', 2, len(IDS))
    for t, uid, tr, pr in IDS:
        chna += struct.pack('<H', t) + uid.encode().ljust(12, b'\0') + tr.encode().ljust(14, b'\0') + pr.encode().ljust(11, b'\0') + b'\0'
    chna += b'\0' * 40 * 2 # reserved space for more entries
    # ds64: BW64 with data size 0xFFFFFFFF; realsize: BW64 with real 32-bit data size;
    # riff: small file as written by libbw64 (RIFF with JUNK placeholder); nods64: BW64 without ds64 (not compliant, ds64 is added)
    rest = chunk(b'fmt ', fmt) + chunk(b'chna', chna) + chunk(b'data', data, 0xFFFFFFFF if kind == 'ds64' else None) + chunk(b'axml', AXML)
    if kind in ('ds64', 'realsize'):
        ds64 = struct.pack('<QQQI', 4 + 36 + len(rest), len(data), 0, 0)
        out = b'BW64' + struct.pack('<I', 0xFFFFFFFF) + b'WAVE' + chunk(b'ds64', ds64) + rest
    elif kind == 'riff':
        rest = chunk(b'JUNK', b'\0' * 28) + rest
        out = b'RIFF' + struct.pack('<I', 4 + len(rest)) + b'WAVE' + rest
    else:
        out = b'BW64' + struct.pack('<I', 4 + len(rest)) + b'WAVE' + rest
    open(path, 'wb').write(out)

def parse(path):
    b = open(path, 'rb').read()
    p = dict(hdr=b[:4], size=struct.unpack('<I', b[4:8])[0], filesize=len(b), ds64=None, chunks={}, first=b[12:16])
    pos = 12
    while pos + 8 <= len(b):
        cid = b[pos:pos+4]; raw = sz = struct.unpack('<I', b[pos+4:pos+8])[0]
        if cid == b'ds64':
            p['ds64'] = struct.unpack('<QQQI', b[pos+8:pos+36])
        if cid == b'data' and sz == 0xFFFFFFFF and p['ds64']:
            sz = p['ds64'][1]
        p['chunks'][cid] = (raw, hashlib.md5(b[pos+8:pos+8+sz]).hexdigest())
        pos += 8 + sz + (sz & 1)
    p['end'] = pos
    return p

def check(orig, new, kind):
    a, b = parse(orig), parse(new)
    errors = []
    if b['end'] != b['filesize']: errors.append('chunks do not cover the whole file')
    if b['hdr'] != (b'RIFF' if kind == 'riff' else b'BW64'): errors.append('header changed')
    if kind == 'riff':
        if b['ds64']: errors.append('ds64 added to a small RIFF file')
        if b['first'] != b'JUNK' or b['chunks'].get(b'JUNK') != a['chunks'].get(b'JUNK'): errors.append('JUNK placeholder for ds64 not kept as first chunk')
        if b['size'] != b['filesize'] - 8: errors.append('RIFF size not updated')
    else:
        if not b['ds64']: errors.append('ds64 missing')
        elif b['ds64'][0] != b['filesize'] - 8: errors.append('ds64 riffSize not updated')
        elif b['ds64'][1] != DATA_LEN: errors.append('ds64 dataSize wrong')
        elif b['ds64'][2] != 0: errors.append('ds64 dummy is not 0')
        if b['size'] != 0xFFFFFFFF: errors.append('BW64 size is not 0xFFFFFFFF')
    for cid in (b'fmt ', b'chna', b'data'):
        if a['chunks'].get(cid) != b['chunks'].get(cid): errors.append(cid.decode() + ' chunk modified (including its 32-bit size)')
    print('\n'.join(errors))
    sys.exit(1 if errors else 0)

if sys.argv[1] == 'make': make(sys.argv[3], sys.argv[2])
else: check(sys.argv[3], sys.argv[4], sys.argv[2])
EOF

echo "<root><item/></root>" > "${test}/test.xml"

for kind in ds64 realsize riff nods64 ; do
    testfile="${test}/${kind}.wav"
    python3 "${test}/bw64.py" make ${kind} "${testfile}" || fatal "internal" "python3 command failed"
    cp "${testfile}" "${test}/${kind}.orig.wav"

    # technical metadata
    run_bwfmetaedit --out-tech "${testfile}"
    check_success || error "${test}/${kind}/out-tech" "command failed"
    if [ "${kind}" = "riff" ] ; then format=",Wave," ; else format=",Wave (BW64)," ; fi
    contains "${format}" "${cmd_stdout}" || error "${test}/${kind}/out-tech" "format is not ${format}"
    contains ",Yes (2 tracks; 2 UIDs)," "${cmd_stdout}" || error "${test}/${kind}/out-tech" "chna is not detected"

    # chna
    run_bwfmetaedit --out-chna "${testfile}"
    check_success || error "${test}/${kind}/out-chna" "command failed"
    [ "$(echo "${cmd_stdout}" | xmllint --xpath 'count(/chna/audioID)' -)" -eq 2 ] || error "${test}/${kind}/out-chna" "output is missing/invalid"
    [ "$(echo "${cmd_stdout}" | xmllint --xpath 'string(/chna/audioID[2]/@trackRef)' -)" == "AT_00031002_01" ] || error "${test}/${kind}/out-chna" "wrong trackRef"

    # metadata edition
    run_bwfmetaedit --Description="BW64_test" --IART="artist" --in-ixml="${test}/test.xml" --in-xmp="${test}/test.xml" --md5-embed "${testfile}"
    check_success || error "${test}/${kind}/edit" "command failed"
    python3 "${test}/bw64.py" check ${kind} "${test}/${kind}.orig.wav" "${testfile}" >&${fd} || error "${test}/${kind}/edit" "invalid file after edition"

    run_bwfmetaedit --out-core "${testfile}"
    contains "BW64_test" "${cmd_stdout}" || error "${test}/${kind}/edit" "Description not written"
    run_bwfmetaedit --md5-verify -v "${testfile}"
    contains "MD5, verified" "${cmd_stdout}${cmd_stderr}" || error "${test}/${kind}/md5" "MD5 not verified"

    # axml (ADM) export and import
    run_bwfmetaedit --out-axml-xml --out-chna-xml "${testfile}"
    check_success || error "${test}/${kind}/out-axml-xml" "command failed"
    [ -f "${testfile}.chna.xml" ] || error "${test}/${kind}/out-chna-xml" "file not created"
    [ "$(xmllint --xpath 'string(//*[local-name()="audioProgramme"]/@audioProgrammeName)' "${testfile}.aXML.xml")" == "Test" ] || error "${test}/${kind}/out-axml-xml" "output is missing/invalid"
    sed -e 's/audioProgrammeName="Test"/audioProgrammeName="Edited_programme"/' "${testfile}.aXML.xml" > "${test}/axml.xml"
    mv "${test}/axml.xml" "${testfile}.aXML.xml"
    run_bwfmetaedit --in-axml-xml "${testfile}"
    check_success || error "${test}/${kind}/in-axml-xml" "command failed"
    run_bwfmetaedit --out-axml "${testfile}"
    contains 'audioProgrammeName="Edited_programme"' "${cmd_stdout}" || error "${test}/${kind}/in-axml-xml" "aXML not imported"
    python3 "${test}/bw64.py" check ${kind} "${test}/${kind}.orig.wav" "${testfile}" >&${fd} || error "${test}/${kind}/in-axml-xml" "invalid file after edition"
done

rm -fr "${test}"

exit ${status}
