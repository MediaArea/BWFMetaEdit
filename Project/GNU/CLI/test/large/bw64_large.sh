#!/usr/bin/env bash
# Regression tests of RIFF/RF64/BW64 files around 4 GiB, not run in CI (big files, long run).
# See README.md.
#
# Usage: bw64_large.sh WORKDIR [SCENARIO|GROUP...]
#   WORKDIR   directory for the test files (several GB, keep it out of the source tree)
#   SCENARIO  scenario name (e.g. A5_riffadm_edge_at), or group letter (A, B, C, D, E); default: A B C E
# Environment:
#   BWFMETAEDIT  command line tool (default: bwfmetaedit in PATH)
#   PYTHON       Python 3 interpreter (default: python3, or python)
#   KEEP         0 to delete the files of each scenario after its check, and the generated XML files at the end (default: 1, files are kept)

if [ -z "${1}" ] ; then
    sed -n '2,13p' "${0}" | sed 's/^# \{0,1\}//'
    exit 2
fi
D="${1%/}"; shift
mkdir -p "${D}" || exit 2

S="$(cd "$(dirname "${0}")" && pwd)"
B="${BWFMETAEDIT:-bwfmetaedit}"
P="${PYTHON:-$(command -v python3 || command -v python)}"
[ -n "${P}" ] || { echo "Python 3 not found" ; exit 2 ; }
command -v "${B}" >/dev/null 2>&1 || [ -x "${B}" ] || { echo "${B} not found, set BWFMETAEDIT" ; exit 2 ; }
E="${P} ${S}/bw64_large.py"

ONLY="${*:-A B C E}"
G=$((1<<30)); M=$((1<<20))
D0=$((4*G-2*M))
ok=0; nok=0; failed=""

selected() { # name
    local a
    for a in ${ONLY} ; do
        [ "${1}" = "${a}" ] && return 0
        [ "${#a}" = 1 ] && [ "${1:0:1}" = "${a}" ] && return 0
    done
    return 1
}

axml_file() { # name size: creates the XML file once
    [ -f "${D}/ax_${1}.xml" ] || ${E} axmlfile "${D}/ax_${1}.xml" "${2}"
    echo "${D}/ax_${1}.xml"
}

sc() { # name expected_header changed_chunks "gen args" "edit args" [check options]
    local name="${1}" hdr="${2}" changed="${3}" gen="${4}" edit="${5}" opts="${6}"
    selected "${name}" || return
    # @ax:NAME:SIZE in edit args is replaced by an XML file of SIZE bytes
    local args="" a
    for a in ${edit} ; do
        if [[ "${a}" == *@ax:* ]] ; then
            local spec="${a#*@ax:}"
            a="${a%%@ax:*}$(axml_file "${spec%%:*}" "${spec#*:}")"
        fi
        args="${args} ${a}"
    done
    echo "=== ${name}: gen [${gen}] edit [${edit}] expect ${hdr}"
    local f="${D}/${name}.wav"
    ${E} gen "${D}/${name}.orig.wav" ${gen} || { echo "  NOK gen" ; nok=$((nok+1)) ; failed="${failed} ${name}" ; return ; }
    ${E} gen "${f}" ${gen} >/dev/null
    local t0=$(date +%s)
    "${B}" -v ${args} "${f}" > "${D}/${name}.log" 2>&1
    echo "  bwfmetaedit exit=${?} ($(( $(date +%s)-t0 ))s): $(grep -v -- '-->' "${D}/${name}.log" | grep -v 'not aligned' | tail -2 | tr '\n' ' ' | cut -c1-200)"
    echo "  tech: $("${B}" --out-tech "${f}" 2>&1 | tail -1 | cut -d, -f5,12-18,23-)"
    if ${E} check "${D}/${name}.orig.wav" "${f}" "${hdr}" "changed=${changed}" ${opts} ; then
        ok=$((ok+1))
    else
        nok=$((nok+1)) ; failed="${failed} ${name}"
    fi
    if [ "${KEEP:-1}" = 0 ] ; then
        rm -f "${D}/${name}.orig.wav" "${f}"
    else
        ${E} sparse "${D}/${name}.orig.wav" "${f}"
    fi
}

# A: whole file crossing 4 GiB upwards
# RIFF files with bext, axml, chna, bxml or sxml become BW64, other RIFF files become RF64
sc A1_riff_up_bext        BW64 bext,FLLR "RIFF 0 fmt data:4*G-1000"                "--Description=up"
sc A2_riffadm_up_bext     BW64 bext,FLLR "RIFF 0 JUNK fmt chna data:4*G-1200 axml" "--Description=up"
sc A3_bw64_up_bext        BW64 bext,FLLR "BW64 0 fmt chna data:4*G-1200 axml"      "--Description=up"
sc A9_riff_bxml_up        BW64 axml      "RIFF 0 fmt bxml data:${D0} axml"         "--in-axml=@ax:a5:2*M-144"
sc A10_riff_info_up       RF64 LIST,FLLR "RIFF 0 fmt data:4*G-1000"                "--IART=up"
# JUNK placeholder (EBU Tech 3306, ITU-R BS.2088): becomes the ds64 chunk (in-place), kept in small RIFF files
sc A13_riffjunk_inplace   BW64 axml      "RIFF 0 JUNK fmt chna data:${D0} axml"    "--in-axml=@ax:a5:2*M-144"
sc A14_riffjunk40_inplace BW64 axml      "RIFF 0 JUNK:40 fmt chna data:${D0} axml" "--in-axml=@ax:a5:2*M-144"
sc A15_riffjunk_small     RIFF bext,FLLR "RIFF 0 JUNK fmt data:1*M"                "--Description=x" nods64
# Exact boundary: edited file size 2^32-2 (the biggest possible below, sizes are even) and 2^32
sc A4_riffadm_edge_below  RIFF axml      "RIFF 0 fmt chna data:${D0} axml"         "--in-axml=@ax:a4:2*M-146" nods64
sc A5_riffadm_edge_at     BW64 axml      "RIFF 0 fmt chna data:${D0} axml"         "--in-axml=@ax:a5:2*M-144"
sc A6_riff_edge_at        BW64 axml      "RIFF 0 fmt data:${D0} axml"              "--in-axml=@ax:a6:2*M-52"
# BW64 and RF64 files without ds64 (not compliant): ds64 is added
sc A7_bw64_edge_below     BW64 axml      "BW64 0 fmt chna data:${D0} axml"         "--in-axml=@ax:a4:2*M-146"
sc A8_bw64_edge_at        BW64 axml      "BW64 0 fmt chna data:${D0} axml"         "--in-axml=@ax:a5:2*M-144"
sc A11_rf64_nods64_small  RF64 bext,FLLR "RF64 0 fmt data:1*M"                     "--Description=x"
sc A12_bw64_nods64_small  BW64 bext,FLLR "BW64 0 fmt chna data:1*M axml"           "--Description=x"

# B: whole file crossing 4 GiB downwards
# Without --revert-to-riff the file keeps its size (padding) and stays 64-bit, with it the file is rewritten as RIFF if possible
sc B1_bw64_down_axml      BW64 axml "BW64 1 fmt chna data:${D0} axml:3*M"      "--in-axml=@ax:small:400"
sc B2_bw64_down_remove    BW64 axml "BW64 1 fmt chna data:${D0} axml:3*M"      "--remove-chunks=axml"
sc B3_bw64_down_revert    RIFF axml "BW64 1 fmt chna data:${D0} axml:3*M"      "--remove-chunks=axml --revert-to-riff" nods64
sc B4_rf64_down_axml      RF64 axml "RF64 1 fmt data:${D0} axml:3*M"           "--in-axml=@ax:small:400"
sc B5_bw64_padded_revert  RIFF FLLR "BW64 1 fmt chna data:${D0} axml FLLR:3*M" "--revert-to-riff" nods64
sc B6_bw64_big_revert     BW64 ""   "BW64 1 fmt chna data:4*G axml"            "--revert-to-riff"
sc B7_rf64_padded_revert  RIFF FLLR "RF64 1 fmt data:${D0} FLLR:3*M"           "--revert-to-riff" nods64

# C: data chunk around 4 GiB; 32-bit size of data is 0xFFFFFFFF if it was so or if needed, else the real size (RF64 and BW64)
sc C1_data_fffffffe       BW64 bext,FLLR     "BW64 1 dsreal fmt chna data:0xFFFFFFFE axml" "--Description=x"
sc C2_data_ffffffff       BW64 bext,FLLR     "BW64 1 fmt chna data:0xFFFFFFFF axml"        "--Description=x"
sc C3_data_2p32_md5       BW64 bext,FLLR,MD5 "BW64 1 fmt chna data:2**32 axml"             "--Description=x --md5-embed"
sc C4_data_2p32p1         BW64 bext,FLLR     "BW64 1 fmt chna data:2**32+1 axml"           "--Description=x"
sc C5_data_2p32_inplace   BW64 axml          "BW64 1 fmt chna data:2**32 axml"             "--in-axml=@ax:small:400"
sc C6_rf64_data_ffffffff  RF64 bext,FLLR     "RF64 1 fmt data:0xFFFFFFFF"                  "--Description=x"
sc C7_bw64_dsreal_up      BW64 bext,FLLR     "BW64 1 dsreal fmt chna data:4*G-1000 axml"   "--Description=x"
sc C8_rf64_dsreal         RF64 bext,FLLR     "RF64 1 dsreal fmt data:4*G-1000"             "--Description=x"

# D: axml chunk around 4 GiB (8 GB of RAM or more, about 1 minute per scenario)
sc D1_axml_2p32p2         BW64 bext,FLLR "BW64 1 fmt chna data:1*M axml:2**32+2"    "--Description=x"
sc D2_axml_ffffffff       BW64 bext,FLLR "BW64 1 fmt chna data:1*M axml:0xFFFFFFFF" "--Description=x"
sc D3_axml_import_big     BW64 axml      "BW64 0 fmt chna data:1*M axml"            "--in-axml=@ax:big:2**32+2"
sc D4_axml_import_under4g BW64 axml,FLLR "BW64 0 fmt chna data:1*M axml"            "--in-axml=@ax:under:0xFFFFFFFE"

# E: other (unknown) chunk around 4 GiB, size in the ds64 table when 0xFFFFFFFF or more
sc E1_xtra_ffffffff       BW64 bext,FLLR "BW64 1 fmt chna data:1*M xtra:0xFFFFFFFF axml" "--Description=x"
sc E2_xtra_fffffffe       BW64 bext,FLLR "BW64 1 fmt chna data:1*M xtra:0xFFFFFFFE axml" "--Description=x"
sc E3_rf64_xtra_big       RF64 bext,FLLR "RF64 1 fmt data:1*M xtra:2**32+1 axml"         "--Description=x"
sc E4_xtra_before_data    BW64 LIST,FLLR "BW64 1 fmt chna xtra:0xFFFFFFFF data:1*M"      "--IART=x"

[ "${KEEP:-1}" = 0 ] && rm -f "${D}"/ax_*.xml
echo "=== ${ok} OK, ${nok} NOK${failed:+:${failed}}"
[ "${nok}" = 0 ]
