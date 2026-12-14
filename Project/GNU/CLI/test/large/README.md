# Regression tests around 4 GiB (RIFF, RF64, BW64)

These tests create files of about 4 GiB and are not run in CI (`make check`). Run them by hand after a change
in the RIFF/RF64/BW64 handling (sizes, ds64 chunk, JUNK placeholder, in-place writing...).

- `bw64_large.py`: generator and checker of test files (Python 3, no dependency).
- `bw64_large.sh`: the scenarios: for each one, it generates a file, edits it with `bwfmetaedit`, and checks the result.

## Run

```sh
BWFMETAEDIT=/path/to/bwfmetaedit ./bw64_large.sh /path/to/workdir          # groups A, B, C, E
BWFMETAEDIT=/path/to/bwfmetaedit ./bw64_large.sh /path/to/workdir D        # group D (memory heavy)
BWFMETAEDIT=/path/to/bwfmetaedit ./bw64_large.sh /path/to/workdir A5_riffadm_edge_at C3_data_2p32_md5
```

On Windows, run it from Git Bash, with `BWFMETAEDIT` pointing to `bwfmetaedit.exe`.

The last line is the summary (`N OK, M NOK: failed scenarios`), the exit code is 1 if a scenario failed.
For each scenario `X`, the work directory keeps `X.orig.wav` (generated file), `X.wav` (edited file) and `X.log`
(`bwfmetaedit -v` output); `KEEP=0` deletes the WAV files after each check, and the generated XML files at the end.

## Resources

- Disk: the big payloads are holes (sparse files) on Linux, macOS and Windows (NTFS), but the files rewritten by
  `bwfmetaedit` are not sparse: zero blocks are deallocated again after each check on Windows (`fsutil`) and Linux
  (`fallocate --dig-holes`). Group D files are not sparse (XML padded with spaces): about 25 GB. Use `KEEP=0` if disk
  space is short.
- Memory: group D loads axml chunks of 4 GiB: 8 GB of free RAM or more.
- Time: a few seconds per scenario for groups A, B, C, E (about 15 minutes in all), about 1 minute per scenario for group D.

## Checks

For each edited file:
- header (RIFF, RF64 or BW64) as expected, chunks cover the whole file;
- RIFF: size is the file size - 8 and below 4 GiB, JUNK placeholder for ds64 kept as first chunk;
- RF64 and BW64: size 0xFFFFFFFF, ds64 sizes (file, data), ds64 table lists exactly the chunks (other than data) of
  0xFFFFFFFF bytes or more, 32-bit size of data is 0xFFFFFFFF if it was so or if needed (else the real size),
  ds64 dummy value is 0 in BW64 and the sample count in RF64, a JUNK placeholder became the ds64 chunk;
- the chunks not modified by the edit are byte identical (MD5).

## Scenarios

- A: whole file crossing 4 GiB upwards. RIFF files with bext, axml, chna, bxml or sxml become BW64, other RIFF files
  become RF64. Exact boundary (2^32-2 bytes stays RIFF, 2^32 bytes becomes 64-bit). JUNK placeholder: becomes ds64
  in-place, kept in small RIFF files. BW64 and RF64 files without ds64 (not compliant): ds64 is added.
- B: whole file crossing 4 GiB downwards: the file keeps its size and stays 64-bit, `--revert-to-riff` rewrites it as
  RIFF if it fits (else it is refused).
- C: data chunk of 0xFFFFFFFE, 0xFFFFFFFF, 2^32, 2^32+1 bytes, MD5, in-place writing, RF64.
- D: axml chunk of 2^32+2 and 0xFFFFFFFF bytes (ds64 table), import of an axml of 4 GiB or more (refused), import of
  an axml of 0xFFFFFFFE bytes.
- E: other (unknown) chunk of 0xFFFFFFFF, 0xFFFFFFFE, 2^32+1 bytes, before or after data, BW64 and RF64.

References: ITU-R BS.2088 (BW64), EBU Tech 3306 (RF64).
