import Foundation

/// Single statement of ArchiveX's offline-first contract. The app contains no
/// networking code, no account system, no analytics and no downloadable engines.
/// `scripts/offline_audit.sh` and the unit tests enforce this on every build.
enum OfflinePolicy {
    /// No ArchiveX feature requires an internet connection.
    static let optionalOnlineFeatures: [String] = []

    static let offlineFeatures: [String] = [
        "File analysis and format detection",
        "Archive extraction",
        "ZIP creation",
        "File validation",
        "File management and recent activity",
        "Settings and preferences"
    ]
}
