
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct WalletSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var showingCategories = false
    @State private var showingExporter = false
    @State private var showingImporter = false

    @State private var exportedDocument: WalletBackupDocument?
    @State private var pendingImport: WalletBackup?
    @State private var showingRestoreConfirmation = false
    @State private var message: String?

    var body: some View {
        List {
            Section("Organize") {
                Button {
                    showingCategories = true
                } label: {
                    Label(
                        "Manage Categories",
                        systemImage: "square.grid.2x2"
                    )
                }
            }

            Section("Your Data") {
                Button(action: exportBackup) {
                    Label(
                        "Export Wallet Backup",
                        systemImage: "square.and.arrow.up"
                    )
                }

                Button {
                    showingImporter = true
                } label: {
                    Label(
                        "Import Wallet Backup",
                        systemImage: "square.and.arrow.down"
                    )
                }

                Text(
                    "Your expenses are stored on this iPhone. Export a backup regularly and keep it somewhere safe. Removing the app may delete local data."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    dismiss()
                }
            }
        }
        .sheet(isPresented: $showingCategories) {
            NavigationStack {
                CategoryManagementView()
            }
        }
        .fileExporter(
            isPresented: $showingExporter,
            document: exportedDocument,
            contentType: .json,
            defaultFilename: "wallet-backup"
        ) { result in
            switch result {
            case .success:
                message = "Backup exported. Keep the file in a safe location."

            case .failure(let error):
                message = "Export failed: \(error.localizedDescription)"
            }

            exportedDocument = nil
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json]
        ) { result in
            do {
                let url = try result.get()

                let access =
                    url.startAccessingSecurityScopedResource()

                defer {
                    if access {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                let data = try Data(contentsOf: url)

                pendingImport = try WalletBackupService.decode(data)
                showingRestoreConfirmation = true
            } catch {
                message = "Cannot read backup: \(error.localizedDescription)"
            }
        }
        .confirmationDialog(
            "Replace all Wallet data?",
            isPresented: $showingRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                "Replace All Data",
                role: .destructive
            ) {
                importBackup()
            }

            Button("Cancel", role: .cancel) {
                pendingImport = nil
            }
        } message: {
            if let backup = pendingImport {
                Text(
                    "This will replace existing records with \(backup.transactions.count) transactions, \(backup.categories.count) categories, \(backup.drafts.count) drafts and \(backup.refunds.count) refunds. Wallet saves a recovery copy before replacing anything. Export your current backup to Files first for extra safety."
                )
            }
        }
        .alert(
            "Wallet Backup",
            isPresented: Binding(
                get: {
                    message != nil
                },
                set: {
                    if !$0 {
                        message = nil
                    }
                }
            )
        ) {
            Button("OK") {
                message = nil
            }
        } message: {
            Text(message ?? "")
        }
    }

    private func exportBackup() {
        do {
            let backup = try WalletBackupService.snapshot(
                context: modelContext
            )

            let data = try WalletBackupService.encode(backup)

            exportedDocument = WalletBackupDocument(
                data: data
            )

            showingExporter = true
        } catch {
            message = "Cannot create backup: \(error.localizedDescription)"
        }
    }

    private func importBackup() {
        guard let backup = pendingImport else {
            return
        }

        pendingImport = nil

        do {
            _ = try WalletBackupService.restore(
                backup,
                context: modelContext
            )

            message = "Restore complete. Previous records were saved to WalletRecovery in the app's Documents folder."
        } catch {
            message = "Restore failed: \(error.localizedDescription). Verify existing data before retrying."
        }
    }
}
