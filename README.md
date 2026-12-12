# ArchiveX

ArchiveX is a native SwiftUI iPhone app. Imported files are copied into the app's private on-device storage. Extraction and ZIP creation run locally; GitHub Actions is used only to compile and package the iOS app.

## Included in this project

- Five navigation areas: Home, Extract, Compress, Formats, Settings.
- Native SwiftUI interface with Liquid Glass on supported iOS versions and a material fallback on earlier versions.
- System, Light and Dark appearance choices; compact layout; accent presets; custom RGB sliders; haptics and analysis-detail preferences.
- File import through the iOS Files document picker, including folders where the provider supports folder selection.
- Signature-aware identification for common archive, package, disk-image and Xbox XDVDFS/XISO headers. A filename extension alone is never described as proof that a file is valid.
- Local extraction through ZIPFoundation, LibArchive, the dedicated Xbox XDVDFS reader and the native ZAR reader.
- 7-Zip extraction and read-only RAR4/RAR5 extraction through the bundled LibArchive artifact. Encrypted, damaged, multi-volume and unsupported variants may fail.
- Xbox/Xbox 360 ISO/XISO extraction with recursive directory preservation, batch selections, ZIP-wrapped disc images, progress reporting and optional `$SystemUpdate` skipping.
- Xbox disc inspection for partition/layout, file and directory listing, and `default.xex` Title ID, Media ID and version fields.
- Native ZArchive (`.zar`) creation, verification and extraction. Xbox XISO images can be streamed directly into a ZAR archive.
- Local file tools: file identification, CRC32/MD5/SHA-1/SHA-256 hashes, first-4-KiB hex view, IPS/BPS/UPS patch application, file split/join, ZIP utility and saved-files library.
- Local ZIP and ZAR creation with archive verification before exposing the output.
- Recent output locations with share/export controls.
- Background processing for extraction and ZIP creation so large operations do not run synchronously on the UI thread.
- Conservative capability labels: Available, Conditional, Inspect only, Planned and Unavailable.

## Actual processing support in this build

**Extraction engines integrated:** ZIP, 7-Zip, TAR, CAB, CPIO, ISO9660, Xbox/Xbox 360 XDVDFS/XISO, LHA/LZH, read-only RAR4/RAR5, RPM container reading, Debian `.deb` outer AR container, JAR (ZIP-based), TAR+gzip (`.tgz`) and ZAR. The archive engine may reject encrypted, damaged, unusual or unsupported variants. `.deb`, `.rpm`, `.iso` and `.rar` are conditional because their real-world variants or nested payloads have additional constraints.

**Creation engines integrated:** ZIP and ZAR. ZAR uses independently compressed 64 KiB Zstandard blocks and a SHA-256-protected footer. Other requested creation formats remain visible but are not offered as working buttons. RAR creation is unavailable in this build.

**Not integrated:** standalone gzip/bzip2/xz/zstd/lz4/Brotli streams, WIM, SquashFS, DMG, VHDX, QCOW2, VMDK, ARJ, UUEncode, UNIX compress, CRX-aware parsing, CHD, PlayStation PKG/SELF/SPRX processing, Xbox GOD/XVD/XVC processing, and Nintendo NSP/XCI processing. Standalone XEX files are inspect-only; only the `default.xex` execution-ID fields inside a supported Xbox disc are read. STFS parsing is intentionally excluded. ArchiveX does not provide keys or decrypt protected content.

See [`Documentation/FORMAT_SUPPORT.md`](Documentation/FORMAT_SUPPORT.md) for the full requested format list and operation-by-operation status. See [`Documentation/BUILD_VALIDATION.md`](Documentation/BUILD_VALIDATION.md) for what has and has not been tested.

## Strict offline-first operation

ArchiveX runs entirely on the iPhone. It has no networking code, account, login, remote server, cloud processing, subscription check, analytics or telemetry. ZIPFoundation, LibArchive and Zstandard are compiled into the app, and no engine or plugin is downloaded at runtime. No feature requires an internet connection, so there are no optional online features. GitHub Actions downloads dependencies only at build time.

Enforcement: `scripts/offline_audit.sh` runs in CI (source scan, icon check, no App Transport Security exceptions, privacy manifest and bundled-library check), and unit tests check the privacy manifest. Acceptance test: install the IPA, enable Airplane Mode, then run each advertised operation (analyze, extract supported formats, create ZIP, recent activity, settings).

Password-protected archives are currently detected and rejected rather than decrypted, because the integrated engines do not expose password input.

## Important implementation boundaries

- LibArchive's Swift wrapper exposes archive listing and extraction, not archive writing, password entry, or extraction progress callbacks. ZIPFoundation remains the ZIP writer.
- The bundled LibArchive artifact enables a defined set of archive formats and filters. Do not infer support for disabled filters from the upstream libarchive project as a whole.
- RAR reading is limited to supported RAR variants and is not RAR creation.
- ISO support is ISO9660, not a promise to read every UDF/hybrid disc image.
- `.deb` extraction unpacks the outer AR container; its nested control/data archives may need another supported engine.
- ZIP creation currently stages selected items in app temporary storage before writing the archive. Large selections therefore need additional free space.
- No cloud upload, server-side processing, or remote file conversion service is included.

## Build with GitHub Actions

1. Create or open the GitHub repository for ArchiveX.
2. Upload the project contents.
3. In GitHub, place the workflow at the exact repository path `.github/workflows/build.yml`.
   - The source ZIP stores it as `github/workflows/build.yml` so the folder is visible in iPhone Files. Rename/move that folder to `.github/workflows/` inside the repository.
4. Open **Actions** and run **ArchiveX iOS Build**, or push to `main`/`master`.
5. Download the `ArchiveX-unsigned-IPA` artifact.

The workflow runs tests, builds the iOS app and packages an unsigned IPA. It does not configure app signing. This source package has not yet completed that hosted workflow; an iOS build and device test are still required.

## Project requirements

- GitHub Actions `xcode-27` hosted runner (Xcode 27 and iOS SDK).
- XcodeGen.
- Swift Package Manager access to ZIPFoundation, LibArchive Swift and Facebook Zstandard package dependencies.
- iOS deployment target: 17.0.

## Source layout

- `ArchiveX/` — SwiftUI app and processing code.
- `Assets.xcassets/` — app asset catalogs.
- `Documentation/` — architecture, format support and third-party notices.
- `Tests/` — capability, archive, Xbox-disc and local-file tool tests.
- `github/workflows/build.yml` — iPhone-visible workflow copy; install at `.github/workflows/build.yml` in GitHub.
- `scripts/offline_audit.sh` — offline-first and app-icon audit used by CI.
- `project.yml` — XcodeGen project definition (ZIPFoundation, LibArchive and Zstandard dependencies).
