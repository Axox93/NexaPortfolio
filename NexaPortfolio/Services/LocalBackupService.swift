import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum LocalBackupError: LocalizedError {
    case emptyFile
    case fileTooLarge
    case unsupportedVersion(Int)
    case invalidContent

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "Le fichier de sauvegarde est vide."
        case .fileTooLarge:
            return "Le fichier dépasse la taille maximale autorisée de 50 Mo."
        case let .unsupportedVersion(version):
            return "Cette sauvegarde utilise un format non pris en charge (version \(version))."
        case .invalidContent:
            return "Le fichier n’est pas une sauvegarde Nexa Portfolio valide."
        }
    }
}

struct NexaBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw LocalBackupError.emptyFile
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct LocalBackupPackage: Codable {
    let formatVersion: Int
    let createdAt: Date
    let appVersion: String
    let portfolios: [PortfolioRecord]
    let watchlists: [WatchlistRecord]

    var summary: String {
        let positions = portfolios.reduce(0) { $0 + $1.holdings.count }
        let transactions = portfolios.reduce(0) { $0 + $1.transactions.count }
        return "\(portfolios.count) portefeuille(s), \(positions) position(s), \(transactions) transaction(s) et \(watchlists.count) liste(s) de suivi"
    }

    struct PortfolioRecord: Codable {
        let id: UUID
        let name: String
        let currencyCode: String
        let cashBalance: Double
        let createdAt: Date
        let holdings: [HoldingRecord]
        let transactions: [TransactionRecord]
    }

    struct HoldingRecord: Codable {
        let id: UUID
        let symbol: String
        let displayName: String
        let manualDisplayName: String?
        let quantity: Double
        let averageCost: Double
        let manualAverageCost: Double?
        let currentPrice: Double
        let previousClose: Double
        let currencyCode: String
        let fxRateToPortfolioCurrency: Double
        let annualDividendPerShare: Double
        let dividendYieldPercent: Double
        let lastDividendPerShare: Double
        let lastDividendDate: Date?
        let nextDividendDate: Date?
        let nextDividendDateIsEstimated: Bool
        let dividendPaymentsLastTwelveMonths: Int
        let lastUpdated: Date?
        let externalSource: String?
        let brokerSymbol: String?
    }

    struct TransactionRecord: Codable {
        let id: UUID
        let kindRawValue: String
        let symbol: String
        let displayName: String
        let quantity: Double
        let price: Double
        let fees: Double
        let currencyCode: String
        let date: Date
        let notes: String
        let externalSource: String?
        let externalIdentifier: String?
        let brokerTicker: String?
    }

    struct WatchlistRecord: Codable {
        let id: UUID
        let name: String
        let createdAt: Date
        let items: [WatchlistItemRecord]
    }

    struct WatchlistItemRecord: Codable {
        let id: UUID
        let symbol: String
        let displayName: String
        let currentPrice: Double
        let previousClose: Double
        let currencyCode: String
        let annualDividendPerShare: Double
        let dividendYieldPercent: Double
        let lastDividendPerShare: Double
        let lastDividendDate: Date?
        let nextDividendDate: Date?
        let nextDividendDateIsEstimated: Bool
        let dividendPaymentsLastTwelveMonths: Int
        let addedAt: Date
        let lastUpdated: Date?
    }
}

enum LocalBackupService {
    static let formatVersion = 1
    private static let maximumFileSize = 50 * 1_024 * 1_024

    @MainActor
    static func makeBackup(
        portfolios: [Portfolio],
        watchlists: [Watchlist]
    ) throws -> Data {
        let package = LocalBackupPackage(
            formatVersion: formatVersion,
            createdAt: .now,
            appVersion: "2.9.0",
            portfolios: portfolios.map { portfolio in
                LocalBackupPackage.PortfolioRecord(
                    id: portfolio.id,
                    name: portfolio.name,
                    currencyCode: portfolio.currencyCode,
                    cashBalance: portfolio.cashBalance,
                    createdAt: portfolio.createdAt,
                    holdings: portfolio.holdings.map { holding in
                        LocalBackupPackage.HoldingRecord(
                            id: holding.id,
                            symbol: holding.symbol,
                            displayName: holding.displayName,
                            manualDisplayName: holding.manualDisplayName,
                            quantity: holding.quantity,
                            averageCost: holding.averageCost,
                            manualAverageCost: holding.manualAverageCost,
                            currentPrice: holding.currentPrice,
                            previousClose: holding.previousClose,
                            currencyCode: holding.currencyCode,
                            fxRateToPortfolioCurrency: holding.fxRateToPortfolioCurrency,
                            annualDividendPerShare: holding.annualDividendPerShare,
                            dividendYieldPercent: holding.dividendYieldPercent,
                            lastDividendPerShare: holding.lastDividendPerShare,
                            lastDividendDate: holding.lastDividendDate,
                            nextDividendDate: holding.nextDividendDate,
                            nextDividendDateIsEstimated: holding.nextDividendDateIsEstimated,
                            dividendPaymentsLastTwelveMonths: holding.dividendPaymentsLastTwelveMonths,
                            lastUpdated: holding.lastUpdated,
                            externalSource: holding.externalSource,
                            brokerSymbol: holding.brokerSymbol
                        )
                    },
                    transactions: portfolio.transactions.map { transaction in
                        LocalBackupPackage.TransactionRecord(
                            id: transaction.id,
                            kindRawValue: transaction.kindRawValue,
                            symbol: transaction.symbol,
                            displayName: transaction.displayName,
                            quantity: transaction.quantity,
                            price: transaction.price,
                            fees: transaction.fees,
                            currencyCode: transaction.currencyCode,
                            date: transaction.date,
                            notes: transaction.notes,
                            externalSource: transaction.externalSource,
                            externalIdentifier: transaction.externalIdentifier,
                            brokerTicker: transaction.brokerTicker
                        )
                    }
                )
            },
            watchlists: watchlists.map { watchlist in
                LocalBackupPackage.WatchlistRecord(
                    id: watchlist.id,
                    name: watchlist.name,
                    createdAt: watchlist.createdAt,
                    items: watchlist.items.map { item in
                        LocalBackupPackage.WatchlistItemRecord(
                            id: item.id,
                            symbol: item.symbol,
                            displayName: item.displayName,
                            currentPrice: item.currentPrice,
                            previousClose: item.previousClose,
                            currencyCode: item.currencyCode,
                            annualDividendPerShare: item.annualDividendPerShare,
                            dividendYieldPercent: item.dividendYieldPercent,
                            lastDividendPerShare: item.lastDividendPerShare,
                            lastDividendDate: item.lastDividendDate,
                            nextDividendDate: item.nextDividendDate,
                            nextDividendDateIsEstimated: item.nextDividendDateIsEstimated,
                            dividendPaymentsLastTwelveMonths: item.dividendPaymentsLastTwelveMonths,
                            addedAt: item.addedAt,
                            lastUpdated: item.lastUpdated
                        )
                    }
                )
            }
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(package)
    }

    static func decode(_ data: Data) throws -> LocalBackupPackage {
        guard !data.isEmpty else { throw LocalBackupError.emptyFile }
        guard data.count <= maximumFileSize else { throw LocalBackupError.fileTooLarge }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let package = try? decoder.decode(LocalBackupPackage.self, from: data) else {
            throw LocalBackupError.invalidContent
        }
        guard package.formatVersion == formatVersion else {
            throw LocalBackupError.unsupportedVersion(package.formatVersion)
        }
        guard hasUniqueIdentifiers(package), package.portfolios.allSatisfy({ !$0.name.isEmpty }) else {
            throw LocalBackupError.invalidContent
        }
        return package
    }

    @MainActor
    static func restore(_ package: LocalBackupPackage, context: ModelContext) throws {
        for portfolio in try context.fetch(FetchDescriptor<Portfolio>()) {
            context.delete(portfolio)
        }
        for watchlist in try context.fetch(FetchDescriptor<Watchlist>()) {
            context.delete(watchlist)
        }

        for record in package.portfolios {
            let portfolio = Portfolio(
                name: record.name,
                currencyCode: record.currencyCode,
                cashBalance: record.cashBalance,
                createdAt: record.createdAt
            )
            portfolio.id = record.id
            context.insert(portfolio)

            for holdingRecord in record.holdings {
                let holding = Holding(
                    symbol: holdingRecord.symbol,
                    displayName: holdingRecord.displayName,
                    quantity: holdingRecord.quantity,
                    averageCost: holdingRecord.averageCost,
                    currentPrice: holdingRecord.currentPrice,
                    previousClose: holdingRecord.previousClose,
                    currencyCode: holdingRecord.currencyCode,
                    annualDividendPerShare: holdingRecord.annualDividendPerShare,
                    dividendYieldPercent: holdingRecord.dividendYieldPercent,
                    lastDividendPerShare: holdingRecord.lastDividendPerShare,
                    lastDividendDate: holdingRecord.lastDividendDate,
                    nextDividendDate: holdingRecord.nextDividendDate,
                    nextDividendDateIsEstimated: holdingRecord.nextDividendDateIsEstimated,
                    dividendPaymentsLastTwelveMonths: holdingRecord.dividendPaymentsLastTwelveMonths,
                    portfolio: portfolio
                )
                holding.id = holdingRecord.id
                holding.manualDisplayName = holdingRecord.manualDisplayName
                holding.manualAverageCost = holdingRecord.manualAverageCost
                holding.fxRateToPortfolioCurrency = holdingRecord.fxRateToPortfolioCurrency
                holding.lastUpdated = holdingRecord.lastUpdated
                holding.externalSource = holdingRecord.externalSource
                holding.brokerSymbol = holdingRecord.brokerSymbol
                context.insert(holding)
            }

            for transactionRecord in record.transactions {
                let transaction = TradeTransaction(
                    kind: TransactionKind(rawValue: transactionRecord.kindRawValue) ?? .buy,
                    symbol: transactionRecord.symbol,
                    displayName: transactionRecord.displayName,
                    quantity: transactionRecord.quantity,
                    price: transactionRecord.price,
                    fees: transactionRecord.fees,
                    currencyCode: transactionRecord.currencyCode,
                    date: transactionRecord.date,
                    notes: transactionRecord.notes,
                    externalSource: transactionRecord.externalSource,
                    externalIdentifier: transactionRecord.externalIdentifier,
                    brokerTicker: transactionRecord.brokerTicker,
                    portfolio: portfolio
                )
                transaction.id = transactionRecord.id
                transaction.kindRawValue = transactionRecord.kindRawValue
                context.insert(transaction)
            }
        }

        for record in package.watchlists {
            let watchlist = Watchlist(name: record.name, createdAt: record.createdAt)
            watchlist.id = record.id
            context.insert(watchlist)

            for itemRecord in record.items {
                let item = WatchlistItem(
                    symbol: itemRecord.symbol,
                    displayName: itemRecord.displayName,
                    currentPrice: itemRecord.currentPrice,
                    previousClose: itemRecord.previousClose,
                    currencyCode: itemRecord.currencyCode,
                    annualDividendPerShare: itemRecord.annualDividendPerShare,
                    dividendYieldPercent: itemRecord.dividendYieldPercent,
                    lastDividendPerShare: itemRecord.lastDividendPerShare,
                    lastDividendDate: itemRecord.lastDividendDate,
                    nextDividendDate: itemRecord.nextDividendDate,
                    nextDividendDateIsEstimated: itemRecord.nextDividendDateIsEstimated,
                    dividendPaymentsLastTwelveMonths: itemRecord.dividendPaymentsLastTwelveMonths,
                    watchlist: watchlist
                )
                item.id = itemRecord.id
                item.addedAt = itemRecord.addedAt
                item.lastUpdated = itemRecord.lastUpdated
                context.insert(item)
            }
        }

        if package.portfolios.isEmpty {
            context.insert(Portfolio(name: "Principal", currencyCode: "EUR"))
        }
        if package.watchlists.isEmpty {
            context.insert(Watchlist(name: "À surveiller"))
        }
        try context.save()
    }

    private static func hasUniqueIdentifiers(_ package: LocalBackupPackage) -> Bool {
        let portfolioIDs = package.portfolios.map(\.id)
        let holdingIDs = package.portfolios.flatMap { $0.holdings.map(\.id) }
        let transactionIDs = package.portfolios.flatMap { $0.transactions.map(\.id) }
        let watchlistIDs = package.watchlists.map(\.id)
        let itemIDs = package.watchlists.flatMap { $0.items.map(\.id) }
        return Set(portfolioIDs).count == portfolioIDs.count
            && Set(holdingIDs).count == holdingIDs.count
            && Set(transactionIDs).count == transactionIDs.count
            && Set(watchlistIDs).count == watchlistIDs.count
            && Set(itemIDs).count == itemIDs.count
    }
}
