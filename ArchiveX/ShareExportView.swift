import SwiftUI

// Kept as a small reusable export surface for future workflow screens.
struct ShareExportView: View {
    let fileURL: URL
    var body: some View {
        ShareLink(item: fileURL) {
            Label("Save or share in Files", systemImage: "square.and.arrow.up")
        }
    }
}
