# Build and validation record

## Checks completed in the project workspace

- All Swift source and test files passed Swift frontend syntax parsing. This is a syntax check, not an iOS SDK typecheck or app build.
- `project.yml`, `github/workflows/build.yml`, and asset-catalog JSON files passed structural parsing.
- The format catalog includes the requested extraction formats and does not mark the implemented 7z, RAR, XISO or ZAR readers as planned.
- A standalone Foundation-based harness passed checks for signature-over-extension detection, CUE companion-file reporting, and catalog count.
- A standalone file-tools smoke harness passed CRC32/hash known vectors, IPS/BPS/UPS patch application and split/join round trips.
- A standalone XDVDFS harness passed a synthetic sector-32 XISO descriptor, nested directory traversal and file extraction.
- Standalone ZAR tests passed create/verify/extract round trips for empty files, nested directories, hidden files, multi-block data (including the multi-block index boundary), and both compressed and raw-fallback blocks.
- A synthetic XISO-to-ZAR conversion and subsequent ZAR verification/extraction round trip passed.
- The ZIP-contained Xbox-image extraction path was source-reviewed to ensure its staging destination exists before extraction.
- `scripts/offline_audit.sh source` passed. The app icon is 1024x1024 with no alpha.
- The project ZIP passed its archive integrity check after packaging.

The standalone ZAR smoke harness used the system Zstandard library and OpenSSL-backed compatibility shims for CryptoKit/CommonCrypto because this environment is Linux. These tests exercise the source algorithms, but do not substitute for testing Apple's CryptoKit/CommonCrypto or the iOS Zstandard XCFramework on an Apple toolchain. Synthetic XISO fixtures validate parser behavior but do not establish compatibility with every retail or unusual Xbox disc dump.

## Checks still required

This workspace is running Linux and does not have Xcode, the iOS SDK, XcodeGen, or an iOS Simulator. Therefore an iOS app compile, Swift Package Manager resolution against Apple-platform binary artifacts, simulator test run, and physical-iPhone runtime test could not be executed here. The LibArchive package's published configuration documents 7-Zip and read-only RAR4/RAR5 readers, but no real `.7z` or `.rar` sample archives were available for runtime extraction tests in this workspace. The ZAR output was not opened in Xenia Canary, and no real retail XISO dump was available for compatibility testing.

The included GitHub Actions workflow uses the `xcode-27` hosted runner, resolves the three Swift package dependencies, runs the XCTest target, builds the iOS app, and packages an unsigned IPA. A successful workflow run is required before the project can be called build-verified. Physical-device testing is required before calling the extraction engines release-tested.

## Offline-first and icon checks

- The source audit found no network/telemetry references in Swift sources.
- `scripts/offline_audit.sh app` (Info.plist, privacy manifest, compiled icon and bundled-library checks) and the new unit tests run in the GitHub Actions workflow; those Apple-toolchain checks have not yet executed in this environment.
- An Airplane Mode acceptance test on a physical iPhone is still required.
