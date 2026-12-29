# LAME (MP3 encoder library)

The converter uses this package to write MP3 files. It contains only the MP3
encoding library of LAME, built as a C target.

- Version: LAME 4.1
- Source: https://downloads.sourceforge.net/project/lame/lame/4.1/lame-4.1.tar.gz
- SHA-256 of that archive: `9e429838b6f7d222c1c8b13aba22adf51a3dbb5e85ef835a1a9dc3d17967bb11`
  (matches the checksum in Homebrew's `lame` formula)
- SHA-1 of that archive: `03c72a8e05e88ac77b0e827e92214def1ee86d8f`
  (matches the checksum SourceForge lists for the file)
- Licence: GNU Library General Public License, version 2 or later (`COPYING`);
  LAME's own notes on using the library are in `LICENSE-LAME.txt`.

## What was taken from the archive

Copied unchanged:

- `libmp3lame/*.c` and `libmp3lame/*.h` → `Sources/CLAME/`
- `libmp3lame/vector/lame_intrin.h` → `Sources/CLAME/vector/` (header only; the
  SIMD sources are not built)
- `mpglib/mpglib.h` → `Sources/CLAME/mpglib/` (needed by `mpglib_interface.c`;
  no decoder is built)
- `include/lame.h` → `Sources/CLAME/include/`
- `COPYING`, `LICENSE`

Generated: `Sources/CLAME/config.h`, from
`./configure --disable-shared --disable-frontend --disable-decoder --disable-analyzer-hooks`
on macOS, with two lines removed so the same file builds for both Apple
silicon and Intel: `HAVE_NEON_INTRINSICS` (the portable code paths are used)
and `HAVE_VCSREVISION_H` (that header is not part of the release).

## Updating

Download the new release, check its checksum against two independent sources,
replace the copied files, regenerate `config.h` the same way, and update the
version and checksums above.
