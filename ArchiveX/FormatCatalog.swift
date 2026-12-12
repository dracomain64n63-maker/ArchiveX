import Foundation

enum FormatCatalog {
    // Available means the app has an integrated engine for the operation.
    // Conditional means a known container can be opened, but only a subset or
    // particular variants are handled. Planned is not exposed as an action.
    static let all: [FormatCapability] = [
        .init(ext: ".zip", extraction: .available, compression: .available, notes: "Extracts standard ZIP archives and creates ZIP files locally. Password-protected entries are detected and reported, not decrypted."),
        .init(ext: ".7z", extraction: .available, compression: .planned, notes: "7-Zip extraction is available through the bundled libarchive reader. Encrypted archives and unsupported compression methods can fail. 7z creation is not integrated."),
        .init(ext: ".tar", extraction: .available, compression: .planned, notes: "TAR extraction is available. Archive creation in TAR format is not integrated."),
        .init(ext: ".gz", extraction: .planned, compression: .planned, notes: "Standalone gzip streams are not yet exposed by the current reader wrapper. Use .tgz for TAR+gzip archives."),
        .init(ext: ".bz2", extraction: .planned, compression: .planned, notes: "The bundled libarchive build does not enable the bzip2 filter."),
        .init(ext: ".xz", extraction: .planned, compression: .planned, notes: "The bundled libarchive build does not enable the XZ/LZMA filter."),
        .init(ext: ".zst", extraction: .planned, compression: .planned, notes: "The bundled libarchive build does not enable the Zstandard filter."),
        .init(ext: ".lz4", extraction: .planned, compression: .planned, notes: "The bundled libarchive build does not enable the LZ4 filter."),
        .init(ext: ".br", extraction: .planned, compression: .planned, notes: "Brotli stream support is not integrated."),
        .init(ext: ".cab", extraction: .available, compression: .planned, notes: "CAB extraction is available for supported cabinet variants. CAB creation is not integrated."),
        .init(ext: ".wim", extraction: .planned, compression: .planned, notes: "WIM requires a separate wimlib-based engine; it is not included in this build."),
        .init(ext: ".squashfs", extraction: .planned, compression: .planned, notes: "SquashFS requires a dedicated filesystem image reader/writer; it is not included."),
        .init(ext: ".deb", extraction: .conditional, compression: .unavailable, notes: "The outer Debian .deb ar container can be unpacked. Its nested control/data archives require separate extraction and may use filters not enabled here."),
        .init(ext: ".rpm", extraction: .conditional, compression: .unavailable, notes: "The bundled reader recognizes RPM containers, but payload variants need real-file validation. RPM package creation is not offered."),
        .init(ext: ".dmg", extraction: .planned, compression: .unavailable, notes: "DMG is a disk image, not a regular archive. A dedicated UDIF/HFS/APFS image reader is not integrated."),
        .init(ext: ".iso", extraction: .conditional, compression: .unavailable, notes: "Standard ISO9660 extraction is supported. Xbox/Xbox 360 XDVDFS/XISO images use the dedicated disc reader, including recognized raw/rebuilt and common XGD/GLOBAL layouts. UDF-only discs and unusual image variants may not open. ISO image creation is not integrated."),
        .init(ext: ".vhdx", extraction: .planned, compression: .unavailable, notes: "Virtual disk partition/filesystem handling requires a dedicated disk-image engine."),
        .init(ext: ".qcow2", extraction: .planned, compression: .unavailable, notes: "QCOW2 is a virtual disk format; a QEMU block-layer port is not integrated."),
        .init(ext: ".vmdk", extraction: .planned, compression: .unavailable, notes: "VMDK is a virtual disk format; a dedicated disk-image engine is not integrated."),
        .init(ext: ".cpio", extraction: .available, compression: .planned, notes: "CPIO extraction is available. CPIO creation is not integrated."),
        .init(ext: ".arj", extraction: .planned, compression: .planned, notes: "ARJ is not enabled in the bundled libarchive build. A separate compatible reader/writer is required."),
        .init(ext: ".lzh", extraction: .available, compression: .planned, notes: "LZH/LHA-family extraction is available for supported variants. Creation is not integrated."),
        .init(ext: ".lha", extraction: .available, compression: .planned, notes: "LHA extraction is available for supported variants. Creation is not integrated."),
        .init(ext: ".uue", extraction: .planned, compression: .planned, notes: "Standalone UUEncode/UUDecode streams are not exposed by the current reader wrapper."),
        .init(ext: ".jar", extraction: .available, compression: .planned, notes: "JAR files are ZIP containers and can be extracted. A JAR-specific creation workflow is not integrated."),
        .init(ext: ".z", extraction: .planned, compression: .planned, notes: "Standalone UNIX compress streams are not exposed by the current reader wrapper."),
        .init(ext: ".crx", extraction: .planned, compression: .unavailable, notes: "CRX has a browser-extension header and signature structure around ZIP data. A CRX-aware parser and signature verification are not integrated."),
        .init(ext: ".tgz", extraction: .available, compression: .planned, notes: "TAR+gzip extraction is supported by the bundled reader. Creating TGZ files is not integrated."),
        .init(ext: ".tbz2", extraction: .planned, compression: .planned, notes: "TAR+bzip2 requires a bzip2 filter, which is not enabled in the bundled build."),
        .init(ext: ".rar", extraction: .conditional, compression: .unavailable, notes: "RAR4/RAR5 reading is available through the bundled LibArchive reader. Encrypted, damaged, multi-volume, or unusual variants may fail. RAR creation is not offered."),
        .init(ext: ".zar", extraction: .available, compression: .available, notes: "ArchiveX can create, integrity-check, and extract ZArchive (.zar) files using 64 KiB Zstandard blocks and a SHA-256 archive footer. Xbox XISO images can be converted to this format."),
        .init(ext: ".bin", extraction: .inspectOnly, compression: .unavailable, notes: "BIN is ambiguous. ArchiveX can only inspect recognized signatures; it does not treat a generic BIN as an archive."),
        .init(ext: ".cue", extraction: .inspectOnly, compression: .unavailable, notes: "CUE is a text track sheet that references companion BIN/WAV tracks. It can be inspected, but it is not a standalone archive."),
        .init(ext: ".chd", extraction: .planned, compression: .planned, notes: "CHD requires a dedicated MAME CHD engine; it is not integrated in this build."),
        .init(ext: ".pkg", extraction: .planned, compression: .unavailable, notes: "PlayStation PKG variants differ by generation and protection. No general PKG engine is integrated."),
        .init(ext: ".self", extraction: .inspectOnly, compression: .unavailable, notes: "PlayStation executable format. ArchiveX does not decrypt, resign, or modify protected executables."),
        .init(ext: ".sprx", extraction: .inspectOnly, compression: .unavailable, notes: "PlayStation module format. ArchiveX does not decrypt, resign, or modify protected modules."),
        .init(ext: ".xex", extraction: .inspectOnly, compression: .unavailable, notes: "Xbox executable/container format. Standalone XEX files are inspect-only; ArchiveX can read the default.xex execution ID fields when found inside a supported Xbox disc image."),
        .init(ext: ".god", extraction: .planned, compression: .unavailable, notes: "Xbox Games on Demand content uses a specialized container layout. No general GOD engine is integrated."),
        .init(ext: ".nsp", extraction: .planned, compression: .unavailable, notes: "Nintendo Switch package. No Switch package engine is integrated. Protected content requires legitimate user-provided keys; ArchiveX does not provide keys."),
        .init(ext: ".xci", extraction: .planned, compression: .unavailable, notes: "Nintendo Switch cartridge image. No XCI engine is integrated. Protected content requires legitimate user-provided keys; ArchiveX does not provide keys."),
        .init(ext: ".xvd", extraction: .planned, compression: .unavailable, notes: "Xbox virtual disk/container variants may be protected. No XVD engine is integrated."),
        .init(ext: ".xvc", extraction: .planned, compression: .unavailable, notes: "Xbox content container variants may be protected. No XVC engine is integrated.")
    ]

    static let extraction = all

    static func capability(for ext: String) -> FormatCapability? {
        all.first { $0.ext.caseInsensitiveCompare(ext) == .orderedSame }
    }
}
