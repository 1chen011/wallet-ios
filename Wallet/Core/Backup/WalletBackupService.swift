
import Foundation
import SwiftData

@MainActor
enum WalletBackupService {
    enum BackupError: LocalizedError {
        case unsupportedVersion(Int)
        case invalid(String)
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let version):
                return "Unsupported Wallet backup version: \(version)."
            case .invalid(let reason):
                return "Invalid backup: \(reason)"
            case .tooLarge:
                return "This file is too large for a Wallet backup (maximum 20 MB)."
            }
        }
    }

    static func encode(_ backup: WalletBackup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    static func decode(_ data: Data) throws -> WalletBackup {
        guard data.count <= 20_000_000 else {
            throw BackupError.tooLarge
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let backup = try decoder.decode(
            WalletBackup.self,
            from: data
        )

        try validate(backup)
        return backup
    }

    static func snapshot(context: ModelContext) throws -> WalletBackup {
        let transactions = try context.fetch(
            FetchDescriptor<StoredTransaction>()
        )
        let categories = try context.fetch(
            FetchDescriptor<StoredCategory>()
        )
        let drafts = try context.fetch(
            FetchDescriptor<StoredDraft>()
        )
        let refunds = try context.fetch(
            FetchDescriptor<StoredRefund>()
        )

        return WalletBackup(
            version: WalletBackup.currentVersion,
            exportedAt: .now,
            transactions: transactions.map {
                .init(
                    id: $0.id,
                    type: $0.typeRawValue,
                    amountInMinorUnits: $0.amountInMinorUnits,
                    currencyCode: $0.currencyCode,
                    categoryId: $0.categoryId,
                    date: $0.date,
                    merchant: $0.merchant,
                    expenseDescription: $0.expenseDescription,
                    paymentStatus: $0.paymentStatusRawValue
                )
            },
            categories: categories.map {
                .init(
                    id: $0.id,
                    name: $0.name,
                    iconName: $0.iconName,
                    colorHex: $0.colorHex,
                    isArchived: $0.isArchived,
                    sortOrder: $0.sortOrder
                )
            },
            drafts: drafts.map {
                .init(
                    id: $0.id,
                    amountInMinorUnits: $0.amountInMinorUnits,
                    currencyCode: $0.currencyCode,
                    merchant: $0.merchant,
                    expenseDescription: $0.expenseDescription,
                    date: $0.date,
                    createdAt: $0.createdAt
                )
            },
            refunds: refunds.map {
                .init(
                    id: $0.id,
                    transactionId: $0.transactionId,
                    amountInMinorUnits: $0.amountInMinorUnits,
                    currencyCode: $0.currencyCode,
                    date: $0.date,
                    note: $0.note
                )
            }
        )
    }

    static func validate(_ backup: WalletBackup) throws {
        guard backup.version == WalletBackup.currentVersion else {
            throw BackupError.unsupportedVersion(backup.version)
        }

        func unique<T: Hashable>(_ ids: [T]) -> Bool {
            Set(ids).count == ids.count
        }

        guard unique(backup.transactions.map(\.id)),
              unique(backup.categories.map(\.id)),
              unique(backup.drafts.map(\.id)),
              unique(backup.refunds.map(\.id)) else {
            throw BackupError.invalid("Duplicate record IDs.")
        }

        let categoryIds = Set(backup.categories.map(\.id))
        let transactionById = Dictionary(
            uniqueKeysWithValues: backup.transactions.map {
                ($0.id, $0)
            }
        )

        for category in backup.categories {
            guard !category.id.isEmpty,
                  !category.name.trimmingCharacters(
                    in: .whitespacesAndNewlines
                  ).isEmpty,
                  (0...0xFFFFFF).contains(category.colorHex) else {
                throw BackupError.invalid(
                    "A category is missing required information."
                )
            }
        }

        for transaction in backup.transactions {
            guard transaction.amountInMinorUnits > 0,
                  TransactionType(rawValue: transaction.type) != nil,
                  PaymentStatus(rawValue: transaction.paymentStatus) != nil,
                  validCurrency(transaction.currencyCode),
                  categoryIds.contains(transaction.categoryId) else {
                throw BackupError.invalid(
                    "A transaction is invalid or references a missing category."
                )
            }
        }

        for draft in backup.drafts {
            guard (
                draft.amountInMinorUnits == nil
                || draft.amountInMinorUnits! > 0
            ),
            validCurrency(draft.currencyCode) else {
                throw BackupError.invalid(
                    "A draft contains an invalid amount or currency."
                )
            }
        }

        for refund in backup.refunds {
            guard let parent = transactionById[refund.transactionId],
                  parent.type == TransactionType.expense.rawValue,
                  refund.amountInMinorUnits > 0,
                  refund.currencyCode == parent.currencyCode else {
                throw BackupError.invalid(
                    "A refund is invalid or has no matching expense."
                )
            }
        }
    }

    private static func validCurrency(_ code: String) -> Bool {
        code.count == 3
            && code.unicodeScalars.allSatisfy {
                (65...90).contains(Int($0.value))
            }
    }

    // Full replacement after validation and user confirmation.
    // Save a recovery copy before changing the local database.
    static func restore(
        _ backup: WalletBackup,
        context: ModelContext
    ) throws -> URL {
        try validate(backup)

        let current = try snapshot(context: context)
        let recovery = try saveRecoveryCopy(current)

        try context.transaction {
            for entry in try context.fetch(
                FetchDescriptor<StoredRefund>()
            ) {
                context.delete(entry)
            }

            for entry in try context.fetch(
                FetchDescriptor<StoredDraft>()
            ) {
                context.delete(entry)
            }

            for entry in try context.fetch(
                FetchDescriptor<StoredTransaction>()
            ) {
                context.delete(entry)
            }

            for entry in try context.fetch(
                FetchDescriptor<StoredCategory>()
            ) {
                context.delete(entry)
            }

            for item in backup.categories {
                context.insert(
                    StoredCategory(
                        id: item.id,
                        name: item.name,
                        iconName: item.iconName,
                        colorHex: item.colorHex,
                        isArchived: item.isArchived,
                        sortOrder: item.sortOrder
                    )
                )
            }

            for item in backup.transactions {
                context.insert(
                    StoredTransaction(
                        transaction: Transaction(
                            id: item.id,
                            type: TransactionType(rawValue: item.type)!,
                            amountInMinorUnits: item.amountInMinorUnits,
                            currencyCode: item.currencyCode,
                            categoryId: item.categoryId,
                            date: item.date,
                            merchant: item.merchant,
                            expenseDescription: item.expenseDescription,
                            paymentStatus: PaymentStatus(
                                rawValue: item.paymentStatus
                            )!
                        )
                    )
                )
            }

            for item in backup.drafts {
                context.insert(
                    StoredDraft(
                        id: item.id,
                        amountInMinorUnits: item.amountInMinorUnits,
                        currencyCode: item.currencyCode,
                        merchant: item.merchant,
                        expenseDescription: item.expenseDescription,
                        date: item.date,
                        createdAt: item.createdAt
                    )
                )
            }

            for item in backup.refunds {
                context.insert(
                    StoredRefund(
                        id: item.id,
                        transactionId: item.transactionId,
                        amountInMinorUnits: item.amountInMinorUnits,
                        currencyCode: item.currencyCode,
                        date: item.date,
                        note: item.note
                    )
                )
            }

            try context.save()
        }

        return recovery
    }

    private static func saveRecoveryCopy(
        _ backup: WalletBackup
    ) throws -> URL {
        let fileManager = FileManager.default

        let documents = try fileManager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )

        let folder = documents.appendingPathComponent(
            "WalletRecovery",
            isDirectory: true
        )

        try fileManager.createDirectory(
            at: folder,
            withIntermediateDirectories: true
        )

        let filename = "pre-restore-\(UUID().uuidString).json"
        let url = folder.appendingPathComponent(filename)

        try encode(backup).write(
            to: url,
            options: .atomic
        )

        return url
    }
}
