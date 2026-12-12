# ArchiveX architecture

## Processing boundary

All file processing happens on the iPhone. GitHub Actions only builds and packages the application.

- SwiftUI: navigation, file cards, format catalog and settings.
- `ArchiveFileImporter`: iOS Files picker, security-scoped access and coordinated copy into private app storage.
- `FileAnalyzer`: signature checks for common archive/package/image headers, extension mismatch handling and capability lookup.
- `FormatCatalog`: the single source of truth for extraction and creation capability labels.
- `ArchiveService`: routes ordinary archives to LibArchive, Xbox XDVDFS/XISO images to the dedicated disc reader, and ZIP-wrapped disc-image batches through a temporary staging directory.
- `XDVDFSReader`: bounds-checked, read-only Xbox/Xbox 360 disc filesystem reader, with raw/rebuilt and known XGD/GLOBAL partition probing, file listing, safe extraction and `default.xex` execution-ID inspection.
- ZIPFoundation: ZIP creation and ZIP-compatible operations.
- LibArchive Swift (`kmworks/libarchive-swift`): metadata listing and extraction for the formats enabled in its bundled iOS artifact, including 7z and read-only RAR4/RAR5 support.
- `ZarArchiveService`: Unbox-compatible ZArchive creation, SHA-256 verification and extraction using 64 KiB Zstandard blocks through `libzstd`.
- `FileToolsService`: streaming CRC32/MD5/SHA-1/SHA-256, a bounded hex viewer, IPS/BPS/UPS patch validation/application and split/join operations.
- `ToolsView`: Toolbox UI for Xbox discs, ZAR, file utilities and saved files.
- `FileLibrary`: background processing and Recent activity state.

## Runtime safety

- LibArchive extraction uses the wrapper's safe-write option and normalized permissions.
- Archive entries are checked for encryption before extraction; encrypted entries are rejected because password APIs are not exposed by the wrapper.
- Extraction occurs in a unique folder under the app's Documents/ArchiveX/Extracted directory.
- ZIP creation reopens the completed archive metadata before it is exposed in Recent activity; the round-trip unit test separately checks payload extraction.
- Original imported files are preserved in private Application Support storage.
- ZIP creation stages selected items in temporary storage, so free space must be considered for large selections.
- Archive processing runs away from the main UI thread.

## Current engine boundaries

The LibArchive Swift wrapper provides listing and extraction. Its public Swift API does not provide archive writing, password/passphrase input, progress callbacks, or cancellation. ZIPFoundation remains the ZIP writer; the separate native ZAR writer is only for the ZArchive format.

The bundled LibArchive artifact enables only its documented readers and filters. Disabled filters are not treated as supported merely because upstream libarchive has code for them. The full operation matrix is in `FORMAT_SUPPORT.md`.

## Future engine integration requirements

Before an additional engine is marked Available:
1. It must compile for iOS device and simulator architectures.
2. Its license and redistribution obligations must be reviewed.
3. The exact operation (read, write, inspect, convert) must be integrated into `ArchiveService`.
4. The operation must be tested with real fixtures for supported variants and malformed inputs.
5. Extraction must prevent path traversal and unsafe links.
6. Large files must be streamed or processed with bounded memory.
7. The original input must remain unchanged.
8. The UI must report encryption, split-volume, missing-companion-file and unsupported-variant limitations accurately.

## RAR and protected console formats

RAR extraction and RAR creation are separate capabilities. The integrated LibArchive reader is read-only; no RAR writer is included. STFS parsing and STFS package browsing are deliberately excluded from this app build. PlayStation, Xbox and Nintendo package formats are not general-purpose archives. This build does not claim to decrypt, resign or bypass protection on console content.
