import Foundation
import SwiftData

@Model
final class Portfolio {
    @Attribute(.unique) var id: UUID
    var name: String
    var currencyCode: String
    var cashBalance: Double
    var createdAt: Date

    @Relationship(deleteRule: .cascade, inverse: \Holding.portfolio)
    var holdings: [Holding]

    @Relationship(deleteRule: .cascade, inverse: \TradeTransaction.portfolio)
    var transactions: [TradeTransaction]

    init(
        name: String,
        currencyCode: String = "EUR",
        cashBalance: Double = 0,
        createdAt: Date = .now
    ) {
        self.id = UUID()
        self.name = name
        self.currencyCode = currencyCode
        self.cashBalance = cashBalance
        self.createdAt = createdAt
        self.holdings = []
        self.transactions = []
    }

    var holdingsValue: Double {
        holdings.reduce(0) { $0 + $1.marketValueInPortfolioCurrency }
    }

    var totalValue: Double {
        holdingsValue + cashBalance
    }

    var costBasis: Double {
        holdings.reduce(0) { $0 + $1.costBasisInPortfolioCurrency }
    }

    var unrealizedGain: Double {
        holdingsValue - costBasis
    }

    var unrealizedGainPercent: Double {
        guard costBasis > 0 else { return 0 }
        return unrealizedGain / costBasis * 100
    }
}

@Model
final class Holding {
    @Attribute(.unique) var id: UUID
    var symbol: String
    var displayName: String
    var manualDisplayName: String? = nil
    var quantity: Double
    var averageCost: Double
    var manualAverageCost: Double? = nil
    var currentPrice: Double
    var previousClose: Double
    var currencyCode: String
    var fxRateToPortfolioCurrency: Double
    var annualDividendPerShare: Double = 0
    var dividendYieldPercent: Double = 0
    var lastDividendPerShare: Double = 0
    var lastDividendDate: Date?
    var nextDividendDate: Date?
    var nextDividendDateIsEstimated: Bool = true
    var dividendPaymentsLastTwelveMonths: Int = 0
    var lastUpdated: Date?
    var externalSource: String? = nil
    var brokerSymbol: String? = nil
    var portfolio: Portfolio?

    init(
        symbol: String,
        displayName: String,
        quantity: Double,
        averageCost: Double,
        currentPrice: Double,
        previousClose: Double? = nil,
        currencyCode: String = "EUR",
        annualDividendPerShare: Double = 0,
        dividendYieldPercent: Double = 0,
        lastDividendPerShare: Double = 0,
        lastDividendDate: Date? = nil,
        nextDividendDate: Date? = nil,
        nextDividendDateIsEstimated: Bool = true,
        dividendPaymentsLastTwelveMonths: Int = 0,
        portfolio: Portfolio? = nil
    ) {
        self.id = UUID()
        self.symbol = symbol.uppercased()
        self.displayName = displayName
        self.manualDisplayName = nil
        self.quantity = quantity
        self.averageCost = averageCost
        self.manualAverageCost = nil
        self.currentPrice = currentPrice
        self.previousClose = previousClose ?? currentPrice
        self.currencyCode = currencyCode
        self.fxRateToPortfolioCurrency = 1
        self.annualDividendPerShare = annualDividendPerShare
        self.dividendYieldPercent = dividendYieldPercent
        self.lastDividendPerShare = lastDividendPerShare
        self.lastDividendDate = lastDividendDate
        self.nextDividendDate = nextDividendDate
        self.nextDividendDateIsEstimated = nextDividendDateIsEstimated
        self.dividendPaymentsLastTwelveMonths = dividendPaymentsLastTwelveMonths
        self.lastUpdated = nil
        self.portfolio = portfolio
    }

    var marketValue: Double { quantity * currentPrice }
    var purchasePrice: Double { manualAverageCost ?? averageCost }
    var costBasis: Double { quantity * purchasePrice }
    var marketValueInPortfolioCurrency: Double { marketValue * fxRateToPortfolioCurrency }
    var costBasisInPortfolioCurrency: Double { costBasis * fxRateToPortfolioCurrency }
    var unrealizedGain: Double { marketValueInPortfolioCurrency - costBasisInPortfolioCurrency }
    var estimatedAnnualDividendIncome: Double {
        annualDividendPerShare * quantity * fxRateToPortfolioCurrency
    }

    var unrealizedGainPercent: Double {
        guard costBasisInPortfolioCurrency > 0 else { return 0 }
        return unrealizedGain / costBasisInPortfolioCurrency * 100
    }

    var dailyChangePercent: Double {
        guard previousClose > 0 else { return 0 }
        return (currentPrice - previousClose) / previousClose * 100
    }
}

enum TransactionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case buy
    case sell
    case dividend

    var id: String { rawValue }

    var title: String {
        switch self {
        case .buy: return "Achat"
        case .sell: return "Vente"
        case .dividend: return "Dividende"
        }
    }

    var systemImage: String {
        switch self {
        case .buy: return "arrow.down.left"
        case .sell: return "arrow.up.right"
        case .dividend: return "banknote"
        }
    }
}

enum PortfolioPerformanceEngine {
    struct ComparisonPoint: Identifiable {
        let date: Date
        let portfolio: Double
        let reference: Double
        var id: Date { date }
    }

    static func replay(_ points: [ComparisonPoint], initial: Double, monthly: Double, fee: Double)
        -> (portfolio: Double, reference: Double, contributions: Double)? {
        guard let first = points.first, let last = points.last, initial.isFinite, initial >= 0,
              monthly.isFinite, monthly >= 0, (0...1).contains(fee) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var month = calendar.dateComponents([.year, .month], from: first.date)
        var left = initial * (1 - fee) / first.portfolio
        var right = initial * (1 - fee) / first.reference
        var contributions = initial
        for point in points.dropFirst() {
            let nextMonth = calendar.dateComponents([.year, .month], from: point.date)
            guard nextMonth != month else { continue }
            left += monthly * (1 - fee) / point.portfolio
            right += monthly * (1 - fee) / point.reference
            contributions += monthly
            month = nextMonth
        }
        let a = left * last.portfolio
        let b = right * last.reference
        guard a.isFinite, b.isFinite, contributions.isFinite else { return nil }
        return (a, b, contributions)
    }

    static func compareSeries(_ primary: String, _ benchmark: String) -> [ComparisonPoint]? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        func parse(_ text: String) -> [Date: Double]? {
            var result: [Date: Double] = [:]
            for line in text.split(whereSeparator: \.isNewline) {
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                let columns = line.split(separator: ";", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                guard columns.count == 2, let date = format.date(from: columns[0]),
                      format.string(from: date) == columns[0], result[date] == nil,
                      let value = Double(columns[1].replacingOccurrences(of: ",", with: ".")),
                      value.isFinite, value > 0 else { return nil }
                result[date] = value
            }
            return result
        }
        guard let lhs = parse(primary), let rhs = parse(benchmark) else { return nil }
        let dates = Set(lhs.keys).intersection(rhs.keys).sorted()
        guard dates.count >= 2, let first = dates.first, let left = lhs[first], let right = rhs[first] else { return nil }
        let points = dates.compactMap { date -> ComparisonPoint? in
            guard let a = lhs[date], let b = rhs[date] else { return nil }
            return ComparisonPoint(date: date, portfolio: a / left * 100, reference: b / right * 100)
        }
        return points.allSatisfy { $0.portfolio.isFinite && $0.reference.isFinite } ? points : nil
    }
    static func statementReturns(_ text: String) -> (twr: Double?, xirr: Double?)? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        var rows: [(date: Date, value: Double, flow: Double)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let cells = line.split(separator: ";", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 3, let date = formatter.date(from: cells[0]),
                  formatter.string(from: date) == cells[0],
                  let value = Double(cells[1].replacingOccurrences(of: ",", with: ".")),
                  let flow = Double(cells[2].replacingOccurrences(of: ",", with: ".")),
                  value.isFinite, flow.isFinite, value >= 0,
                  (value + flow).isFinite, value + flow >= 0,
                  rows.last.map({ $0.date < date }) ?? true
            else { return nil }
            rows.append((date, value, flow))
        }
        guard rows.count >= 2, let first = rows.first, let last = rows.last,
              first.flow == 0, last.flow == 0, first.value > 0 else { return nil }
        let periods = zip(rows, rows.dropFirst()).map {
            Subperiod(openingAfterFlow: $0.0.value + $0.0.flow, closingBeforeFlow: $0.1.value)
        }
        var flows = [CashFlow(date: first.date, amount: -first.value)]
        flows += rows.dropFirst().dropLast().map { CashFlow(date: $0.date, amount: -$0.flow) }
        flows.append(CashFlow(date: last.date, amount: last.value))
        return (timeWeightedReturn(periods), xirr(flows))
    }
    static func overlap(_ lhs: [String: Double], _ rhs: [String: Double]) -> [String: Double] {
        lhs.reduce(into: [:]) { shared, entry in
            if let other = rhs[entry.key], entry.value > 0, other > 0 {
                shared[entry.key] = min(entry.value, other)
            }
        }
    }

    static func composition(_ input: String) -> [String: Double]? {
        var weights: [String: Double] = [:]
        for line in input.split(whereSeparator: \.isNewline) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let columns = line.split(whereSeparator: \.isWhitespace)
            guard columns.count == 2,
                  let percent = Double(columns[1].replacingOccurrences(of: ",", with: ".")),
                  percent > 0, percent <= 100 else { return nil }
            let identifier = columns[0].uppercased()
            guard weights[identifier] == nil else { return nil }
            weights[identifier] = percent / 100
        }
        guard !weights.isEmpty, weights.values.reduce(0, +) <= 1.00000001 else { return nil }
        return weights
    }
    static func shockImpact(exposure: Double, decline: Double) -> Double? {
        guard exposure.isFinite, exposure >= 0, (0...1).contains(decline) else { return nil }
        return -(exposure * decline)
    }

    static func concentration(_ exposures: [Double], top count: Int) -> Double? {
        guard count > 0, exposures.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let total = exposures.reduce(0, +)
        guard total.isFinite, total > 0 else { return nil }
        return exposures.sorted(by: >).prefix(count).reduce(0, +) / total
    }
    struct Subperiod {
        let openingAfterFlow: Double
        let closingBeforeFlow: Double
    }

    struct CashFlow {
        let date: Date
        let amount: Double
    }

    static func timeWeightedReturn(_ periods: [Subperiod]) -> Double? {
        guard !periods.isEmpty else { return nil }
        var factor = 1.0
        for period in periods {
            guard period.openingAfterFlow.isFinite, period.openingAfterFlow > 0,
                  period.closingBeforeFlow.isFinite, period.closingBeforeFlow >= 0 else { return nil }
            factor *= period.closingBeforeFlow / period.openingAfterFlow
        }
        return factor.isFinite ? factor - 1 : nil
    }

    /// Accepts only dated flows with one sign change. The caller supplies the final valuation as a positive flow.
    static func xirr(_ flows: [CashFlow]) -> Double? {
        guard flows.allSatisfy({ $0.amount.isFinite && $0.date.timeIntervalSinceReferenceDate.isFinite }) else { return nil }
        let grouped = Dictionary(grouping: flows, by: \.date)
        let ordered = grouped.keys.sorted().compactMap { date -> CashFlow? in
            let amount = (grouped[date] ?? []).reduce(0.0) { $0 + $1.amount }
            return amount == 0 ? nil : CashFlow(date: date, amount: amount)
        }
        guard let first = ordered.first, let last = ordered.last, first.date < last.date,
              first.amount < 0, last.amount > 0, ordered.allSatisfy({ $0.amount.isFinite }),
              zip(ordered, ordered.dropFirst()).filter({ ($0.0.amount < 0) != ($0.1.amount < 0) }).count == 1
        else { return nil }
        let duration = last.date.timeIntervalSince(first.date) / (365 * 86_400)
        let scale = ordered.map { abs($0.amount) }.max() ?? 1
        func balance(_ logRate: Double) -> Double {
            let anchor = logRate < 0 ? duration : 0
            return ordered.reduce(0) { total, flow in
                let years = flow.date.timeIntervalSince(first.date) / (365 * 86_400)
                return total + flow.amount / scale * exp(-logRate * (years - anchor))
            }
        }
        var lower = -20.0
        var upper = 20.0
        guard balance(lower) >= 0, balance(upper) <= 0 else { return nil }
        for _ in 0..<90 {
            let midpoint = (lower + upper) / 2
            if balance(midpoint) > 0 { lower = midpoint } else { upper = midpoint }
        }
        return exp((lower + upper) / 2) - 1
    }

    static func maximumDrawdown(_ values: [Double]) -> Double? {
        guard values.count >= 2, values.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        var peak = values[0]
        var largestDecline = 0.0
        for value in values {
            peak = max(peak, value)
            largestDecline = max(largestDecline, 1 - value / peak)
        }
        return largestDecline
    }
}

enum DividendCalculationService {
    static func estimatedPayment(after exDate: Date, payments: [Date], now: Date, calendar: Calendar = .current) -> Date? {
        let paid = Set(payments.filter { $0 <= now }.map { calendar.startOfDay(for: $0) }).sorted()
        guard paid.count >= 3, let latest = paid.last else { return nil }
        let recent = Array(paid.suffix(5))
        let intervals = zip(recent, recent.dropFirst()).compactMap {
            calendar.dateComponents([.day], from: $0.0, to: $0.1).day
        }.sorted()
        guard !intervals.isEmpty else { return nil }
        let cadence = intervals[intervals.count / 2]
        guard (7...380).contains(cadence),
              intervals.allSatisfy({ abs($0 - cadence) <= max(4, cadence / 5) })
        else { return nil }
        let earliest = max(calendar.startOfDay(for: now), calendar.startOfDay(for: exDate))
        for offset in 1...3 {
            guard let date = calendar.date(byAdding: .day, value: cadence * offset, to: latest) else { continue }
            if date >= earliest {
                let delay = calendar.dateComponents([.day], from: calendar.startOfDay(for: exDate), to: date).day ?? 999
                return delay <= 60 ? date : nil
            }
        }
        return nil
    }
    static func requiredCapital(monthlyGoal: Double, annualYield: Double) -> Double? {
        guard monthlyGoal.isFinite, monthlyGoal > 0, annualYield.isFinite, annualYield > 0 else { return nil }
        let capital = monthlyGoal * 12 / annualYield
        return capital.isFinite ? capital : nil
    }

    struct ProjectionYear: Identifiable {
        let year: Int
        let capital: Double
        let income: Double
        let grossIncome: Double
        let realCapital: Double
        let realIncome: Double
        var id: Int { year }
    }

    static func project(
        initialCapital: Double, monthlyContribution: Double, annualYield: Double,
        reinvestment: Double, years: Int, taxRate: Double = 0, inflation: Double = 0
    ) -> [ProjectionYear] {
        guard (1...50).contains(years),
              initialCapital.isFinite, initialCapital >= 0,
              monthlyContribution.isFinite, monthlyContribution >= 0,
              (0...1).contains(annualYield), (0...1).contains(reinvestment),
              (0...1).contains(taxRate), (0...1).contains(inflation) else { return [] }
        var capital = initialCapital
        var results: [ProjectionYear] = []
        for year in 1...years {
            var income = 0.0
            var grossIncome = 0.0
            for _ in 1...12 {
                let distribution = capital * annualYield / 12
                let netDistribution = distribution * (1 - taxRate)
                grossIncome += distribution
                income += netDistribution
                capital += netDistribution * reinvestment + monthlyContribution
            }
            guard capital.isFinite, income.isFinite, grossIncome.isFinite else { return [] }
            let priceIndex = pow(1 + inflation, Double(year))
            results.append(ProjectionYear(year: year, capital: capital, income: income,
                grossIncome: grossIncome, realCapital: capital / priceIndex, realIncome: income / priceIndex))
        }
        return results
    }
    static func recordedAmount(amount: Double, fees: Double, afterRecordedFees: Bool) -> Double {
        afterRecordedFees ? amount - fees : amount
    }

    static func yield(annualIncome: Double, basis: Double) -> Double? {
        guard annualIncome.isFinite, basis.isFinite, basis > 0 else { return nil }
        return annualIncome / basis
    }

    static func annualGrowth(initial: Double, final: Double, years: Int) -> Double? {
        guard initial.isFinite, final.isFinite, initial > 0, final > 0, years > 0 else { return nil }
        return pow(final / initial, 1 / Double(years)) - 1
    }
}

@Model
final class TradeTransaction {
    @Attribute(.unique) var id: UUID
    var kindRawValue: String
    var symbol: String
    var displayName: String
    var quantity: Double
    var price: Double
    var fees: Double
    var currencyCode: String
    var date: Date
    var notes: String
    var externalSource: String?
    var externalIdentifier: String?
    var brokerTicker: String?
    var portfolio: Portfolio?

    var kind: TransactionKind {
        get { TransactionKind(rawValue: kindRawValue) ?? .buy }
        set { kindRawValue = newValue.rawValue }
    }

    init(
        kind: TransactionKind,
        symbol: String,
        displayName: String,
        quantity: Double,
        price: Double,
        fees: Double = 0,
        currencyCode: String = "EUR",
        date: Date = .now,
        notes: String = "",
        externalSource: String? = nil,
        externalIdentifier: String? = nil,
        brokerTicker: String? = nil,
        portfolio: Portfolio? = nil
    ) {
        self.id = UUID()
        self.kindRawValue = kind.rawValue
        self.symbol = symbol.uppercased()
        self.displayName = displayName
        self.quantity = quantity
        self.price = price
        self.fees = fees
        self.currencyCode = currencyCode
        self.date = date
        self.notes = notes
        self.externalSource = externalSource
        self.externalIdentifier = externalIdentifier
        self.brokerTicker = brokerTicker
        self.portfolio = portfolio
    }

    var grossAmount: Double {
        kind == .dividend ? price : quantity * price
    }
}

@Model
final class Watchlist {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date

    @Relationship(deleteRule: .cascade, inverse: \WatchlistItem.watchlist)
    var items: [WatchlistItem]

    init(name: String, createdAt: Date = .now) {
        self.id = UUID()
        self.name = name
        self.createdAt = createdAt
        self.items = []
    }
}

@Model
final class WatchlistItem {
    @Attribute(.unique) var id: UUID
    var symbol: String
    var displayName: String
    var currentPrice: Double
    var previousClose: Double
    var currencyCode: String
    var annualDividendPerShare: Double = 0
    var dividendYieldPercent: Double = 0
    var lastDividendPerShare: Double = 0
    var lastDividendDate: Date?
    var nextDividendDate: Date?
    var nextDividendDateIsEstimated: Bool = true
    var dividendPaymentsLastTwelveMonths: Int = 0
    var addedAt: Date
    var lastUpdated: Date?
    var watchlist: Watchlist?

    init(
        symbol: String,
        displayName: String,
        currentPrice: Double = 0,
        previousClose: Double = 0,
        currencyCode: String = "USD",
        annualDividendPerShare: Double = 0,
        dividendYieldPercent: Double = 0,
        lastDividendPerShare: Double = 0,
        lastDividendDate: Date? = nil,
        nextDividendDate: Date? = nil,
        nextDividendDateIsEstimated: Bool = true,
        dividendPaymentsLastTwelveMonths: Int = 0,
        watchlist: Watchlist? = nil
    ) {
        self.id = UUID()
        self.symbol = symbol.uppercased()
        self.displayName = displayName
        self.currentPrice = currentPrice
        self.previousClose = previousClose
        self.currencyCode = currencyCode
        self.annualDividendPerShare = annualDividendPerShare
        self.dividendYieldPercent = dividendYieldPercent
        self.lastDividendPerShare = lastDividendPerShare
        self.lastDividendDate = lastDividendDate
        self.nextDividendDate = nextDividendDate
        self.nextDividendDateIsEstimated = nextDividendDateIsEstimated
        self.dividendPaymentsLastTwelveMonths = dividendPaymentsLastTwelveMonths
        self.addedAt = .now
        self.lastUpdated = nil
        self.watchlist = watchlist
    }

    var dailyChange: Double { currentPrice - previousClose }

    var dailyChangePercent: Double {
        guard previousClose > 0 else { return 0 }
        return dailyChange / previousClose * 100
    }
}

struct MarketQuote: Sendable {
    let symbol: String
    let displayName: String
    let price: Double
    let previousClose: Double
    let currencyCode: String
    let timestamp: Date
    let annualDividendPerShare: Double
    let dividendYieldPercent: Double
    let lastDividendPerShare: Double
    let lastDividendDate: Date?
    let nextDividendDate: Date?
    let nextDividendDateIsEstimated: Bool
    let dividendPaymentsLastTwelveMonths: Int

    var changePercent: Double {
        guard previousClose > 0 else { return 0 }
        return (price - previousClose) / previousClose * 100
    }
}

struct SymbolSearchResult: Identifiable, Sendable, Hashable {
    var id: String { symbol }
    let symbol: String
    let displayName: String
    let exchange: String
    let assetType: String
}
