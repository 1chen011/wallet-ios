
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// A versioned, portable snapshot.
// No SwiftData model classes appear in the JSON.
struct WalletBackup: Codable {
    static let currentVersion = 1

    let version: Int
    let exportedAt: Date
    let transactions: [TransactionRecord]
    let categories: [CategoryRecord]
    let drafts: [DraftRecord]
    let refunds: [RefundRecord]

    struct TransactionRecord: Codable {
        let id: UUID
        let type: String
        let amountInMinorUnits: Int64
        let currencyCode: String
        let categoryId: String
        let date: Date
        let merchant: String?
        let expenseDescription: String?
        let paymentStatus: String
    }

    struct CategoryRecord: Codable {
        let id: String
        let name: String
        let iconName: String
        let colorHex: Int
        let isArchived: Bool
        let sortOrder: Int
    }

    struct DraftRecord: Codable {
        let id: UUID
        let amountInMinorUnits: Int64?
        let currencyCode: String
        let merchant: String?
        let expenseDescription: String?
        let date: Date
        let createdAt: Date
    }

    struct RefundRecord: Codable {
        let id: UUID
        let transactionId: UUID
        let amountInMinorUnits: Int64
        let currencyCode: String
        let date: Date
        let note: String?
    }
}

struct WalletBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.json]
    }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(
        configuration: WriteConfiguration
    ) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
