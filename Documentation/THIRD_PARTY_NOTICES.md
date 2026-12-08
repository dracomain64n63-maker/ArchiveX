# Third-party notices

## ZIPFoundation
- Repository: https://github.com/weichsel/ZIPFoundation
- Purpose: ZIP archive creation and file operations.
- License: MIT.
- Integrated through Swift Package Manager.

## LibArchive Swift
- Repository: https://github.com/kmworks/libarchive-swift
- Version requested: 0.1.6 or later within the 0.x compatible range.
- Purpose: native Apple-platform LibArchive XCFramework and Swift extraction/listing wrapper.
- Wrapper license: BSD 2-Clause.
- The bundled LibArchive object code retains upstream LibArchive notices. Preserve the package's `LICENSE` and `COPYING.libarchive` notices when redistributing its binary artifact.

## Apple frameworks
ArchiveX uses SwiftUI, UniformTypeIdentifiers, Foundation, and Apple document picker/share interfaces.

## RAR / UnRAR
No standalone UnRAR source or RAR writer is included. The integrated LibArchive build provides limited RAR reading only. RAR creation is not implemented.
