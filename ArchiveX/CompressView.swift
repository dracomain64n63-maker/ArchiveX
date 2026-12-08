import SwiftUI

struct CompressView: View {
    @EnvironmentObject private var library: FileLibrary
    @EnvironmentObject private var preferences: AppPreferences
    @State private var showImporter = false
    @State private var archiveName = "ArchiveX-Archive"
    @State private var selectedFormat = "ZIP"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Create an archive on your iPhone. Selected files stay on your device.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button { showImporter = true } label: {
                        Label("Select files or folders", systemImage: "plus")
                    }
                    Text(library.selectedFiles.isEmpty ? "No files selected" : "\(library.selectedFiles.count) item(s) selected")
                        .foregroundStyle(.secondary)
                } header: { Text("Contents") }

                Section("Archive settings") {
                    TextField("Archive name", text: $archiveName)
                        .textInputAutocapitalization(.never)
                    Picker("Format", selection: $selectedFormat) {
                        Text("ZIP").tag("ZIP")
                    }
                    Text("ZIP is the only archive creation format enabled in this build. Other formats remain visible in the Format library with their actual status.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        library.compress(library.selectedFiles, name: archiveName, hapticsEnabled: preferences.hapticsEnabled)
                    } label: {
                        Label("Create ZIP archive", systemImage: "doc.zipper")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(library.selectedFiles.isEmpty || archiveName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Compress")
        }
        .archiveFileImporter(isPresented: $showImporter, allowsMultiple: true) { library.addImportedFiles($0) }
        .alert("ArchiveX", isPresented: Binding(
            get: { library.statusMessage != nil },
            set: { if !$0 { library.statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) { library.statusMessage = nil }
        } message: { Text(library.statusMessage ?? "") }
    }
}
