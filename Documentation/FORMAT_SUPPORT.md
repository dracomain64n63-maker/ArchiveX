# ArchiveX format support matrix

Status meanings:
- **Available** — a native engine is integrated for the stated operation. The specific file is still validated at runtime.
- **Conditional** — an engine exists, but only a subset of variants or container layers is supported.
- **Inspect only** — ArchiveX can identify or describe the file but does not extract or create it.
- **Planned** — catalogued, but no engine is integrated in this build.
- **Unavailable** — ArchiveX intentionally does not offer that operation.

## Extraction formats requested

| Format | Status | Actual behavior / limitation |
|---|---|---|
| `.zip` | Available | Standard supported ZIP extraction; encrypted entries are detected and rejected. |
| `.7z` | Available | LibArchive reader; encrypted or unsupported compression variants may fail. |
| `.tar` | Available | TAR extraction. |
| `.gz` | Planned | Standalone gzip stream extraction is not exposed by the Swift wrapper. |
| `.bz2` | Planned | Bzip2 filter is disabled in the bundled LibArchive artifact. |
| `.xz` | Planned | XZ/LZMA filter is disabled. |
| `.zst` | Planned | Zstandard filter is disabled. |
| `.lz4` | Planned | LZ4 filter is disabled. |
| `.br` | Planned | Brotli stream engine not integrated. |
| `.cab` | Available | Supported CAB variants. |
| `.wim` | Planned | Requires separate WIM engine. |
| `.squashfs` | Planned | Requires filesystem-image engine. |
| `.deb` | Conditional | Extracts the outer AR package members; nested data/control archives need separate processing. |
| `.rpm` | Conditional | RPM container reader is enabled; payload variants require validation. |
| `.dmg` | Planned | Dedicated disk-image reader not integrated. |
| `.iso` | Conditional | Standard ISO9660 extraction plus a separate Xbox/Xbox 360 XDVDFS/XISO reader for recognized raw/rebuilt and common XGD/GLOBAL partition layouts. UDF-only or unusual hybrid images may not work. |
| `.vhdx` | Planned | Virtual disk reader not integrated. |
| `.qcow2` | Planned | QEMU block-layer reader not integrated. |
| `.vmdk` | Planned | Virtual disk reader not integrated. |
| `.cpio` | Available | Supported CPIO variants. |
| `.arj` | Planned | ARJ reader not enabled. |
| `.lzh` | Available | Supported LHA/LZH variants. |
| `.lha` | Available | Supported LHA variants. |
| `.uue` | Planned | Standalone UUDecode API not exposed by current wrapper. |
| `.jar` | Available | ZIP-based JAR extraction; no JAR signing workflow. |
| `.z` | Planned | Standalone UNIX compress stream not exposed. |
| `.crx` | Planned | CRX header/signature-aware parser not integrated. |
| `.tgz` | Available | TAR+gzip extraction. |
| `.tbz2` | Planned | Bzip2 filter is disabled. |
| `.rar` | Conditional | Read-only LibArchive RAR4/RAR5 extraction. Password-protected, damaged, split/multi-volume or unsupported variants may fail; RAR creation is not included. |
| `.bin` | Inspect only | Ambiguous extension; no generic BIN extraction. |
| `.cue` | Inspect only | Track sheet; companion track files are required and it is not an archive. |
| `.chd` | Planned | Dedicated CHD engine not integrated. |
| `.pkg` | Planned | PlayStation generations/protection differ; no general reader integrated. |
| `.self` | Inspect only | PlayStation executable; no decryption or modification. |
| `.sprx` | Inspect only | PlayStation module; no decryption or modification. |
| `.xex` | Inspect only | Standalone XEX files are not extracted. The XEX execution ID inside a supported Xbox disc's `default.xex` can be read for Title ID, Media ID and version. |
| `.god` | Planned | Specialized Xbox container reader not integrated. |
| `.nsp` | Planned | Switch package engine not integrated. No keys are included or provided. |
| `.xci` | Planned | Switch cartridge image engine not integrated. No keys are included or provided. |
| `.zar` | Available | Native ZArchive reader verifies the SHA-256 footer and extracts the ZAR file tree. |
| `.xvd` | Planned | Xbox virtual disk reader not integrated. |
| `.xvc` | Planned | Xbox content container reader not integrated. |

## Compression / creation formats requested

| Format | Status | Actual behavior / limitation |
|---|---|---|
| `.zip` | Available | ZIPFoundation creates ZIP archives. |
| `.zar` | Available | Native ZArchive writer creates Unbox/Xenia-style `.zar` files using independently compressed 64 KiB Zstandard blocks and a SHA-256-protected footer. Xbox XISO-to-ZAR creation is available from the Toolbox. |
| `.7z` | Planned | 7-Zip writer not integrated. |
| `.tar` | Planned | TAR writer not integrated. |
| `.gz` | Planned | Standalone gzip writer not integrated. |
| `.bz2` | Planned | Bzip2 writer not integrated. |
| `.xz` | Planned | XZ writer not integrated. |
| `.zst` | Planned | Zstandard writer not integrated. |
| `.lz4` | Planned | LZ4 writer not integrated. |
| `.br` | Planned | Brotli writer not integrated. |
| `.cab` | Planned | CAB writer not integrated. |
| `.wim` | Planned | WIM image writer not integrated. |
| `.squashfs` | Planned | SquashFS image writer not integrated. |
| `.deb` | Unavailable | Package creation is not offered. |
| `.iso` | Unavailable | ISO image creation is not offered. |
| `.cpio` | Planned | CPIO writer not integrated. |
| `.arj` | Planned | ARJ writer not integrated. |
| `.uue` | Planned | UUEncode writer not integrated. |
| `.jar` | Planned | A JAR-specific creation workflow is not integrated. |
| `.z` | Planned | UNIX compress writer not integrated. |
| `.tgz` | Planned | TAR+gzip writer not integrated. |
| `.tbz2` | Planned | TAR+bzip2 writer not integrated. |
| `.chd` | Planned | CHD image writer not integrated. |
| `.rar` | Unavailable | No RAR compressor is included. RAR extraction support does not grant RAR creation. |
| `.dmg` | Unavailable | DMG image creation is not offered. |

## Engine sources

- ZIPFoundation: ZIP creation and ZIP-compatible archive operations.
- `kmworks/libarchive-swift` 0.1.6: Swift wrapper and static Apple-platform LibArchive build. Its published Swift API supports listing and extraction, not archive creation, passwords, or progress callbacks. Its default artifact enables 7-Zip, CAB, CPIO, ISO9660, LHA, RAR/RAR5, TAR and ZIP readers, with gzip/compress/UU/RPM filters; optional bzip2, xz, zstd and lz4 filters are disabled.

A format being present in upstream libarchive or another desktop tool does not make it available in this iOS build. The app status is limited to the exact integrated package and enabled features. The Xbox Toolbox separately supports XISO extraction (including ISO images inside ZIP files and batch input), `$SystemUpdate` filtering, disc information inspection, ZAR create/verify/extract, hashes, hex inspection, IPS/BPS/UPS patching, file split/join, ZIP extraction and a saved-files browser. STFS parsing is intentionally not included.
