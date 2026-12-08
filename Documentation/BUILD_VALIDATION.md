# Build and validation record

## Checks completed in the project workspace

- All Swift source and test files passed Swift frontend syntax parsing.
- `project.yml`, `github/workflows/build.yml`, and both asset-catalog JSON files passed structural parsing.
- The format catalog contains all 42 requested extraction extensions exactly once.
- A standalone Foundation-based harness passed checks for signature-over-extension detection, CUE companion-file reporting, and catalog count.
- The source ZIP passed its archive integrity check after packaging.

## Checks still required

This workspace is running Linux and does not have Xcode, the iOS SDK, XcodeGen, or an iOS Simulator. Therefore an iOS app compile, Swift Package Manager resolution against the Apple binary XCFramework, simulator test run, and physical-iPhone runtime test could not be executed here.

The included GitHub Actions workflow uses the current `xcode-27` hosted runner, resolves the two Swift packages, runs the XCTest target, builds the iOS app, and packages an unsigned IPA. A successful workflow run is still required before the project can be called build-verified. Physical-device testing is still required before calling the extraction engines release-tested.

## Offline-first and icon checks
- `scripts/offline_audit.sh source` passed in the workspace (no network/telemetry references in Swift sources; icon is 1024x1024 with no alpha).
- `scripts/offline_audit.sh app` (Info.plist, privacy manifest, compiled icon, bundled libraries) and the new unit tests run only in the GitHub Actions build and have not yet been executed.
- The Airplane Mode acceptance test on a physical iPhone is still required.
