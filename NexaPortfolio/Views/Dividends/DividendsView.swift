import SwiftUI
import SwiftData
import Charts

private enum DividendHistoryPeriod: String, CaseIterable, Identifiable {
    case oneMonth
    case sixMonths
    case twelveMonths

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneMonth: "1 mois"
        case .sixMonths: "6 mois"
        case .twelveMonths: "12 mois"
        }
    }

    var startDate: Date {
        let months: Int
        switch self {
        case .oneMonth: months = -1
        case .sixMonths: months = -6
        case .twelveMonths: months = -12
        }
        return Calendar.current.date(byAdding: .month, value: months, to: .now) ?? .distantPast
    }
}

private struct UpcomingDividend: Identifiable {
    let holding: Holding
    let date: Date

    var id: UUID { holding.id }

    var estimatedPerShare: Double {
        if holding.lastDividendPerShare > 0 {
            return holding.lastDividendPerShare
        }
        guard holding.dividendPaymentsLastTwelveMonths > 0 else { return 0 }
        return holding.annualDividendPerShare / Double(holding.dividendPaymentsLastTwelveMonths)
    }

    var estimatedAmount: Double {
        estimatedPerShare * holding.quantity * holding.fxRateToPortfolioCurrency
    }

    var portfolioCurrencyCode: String {
        holding.portfolio?.currencyCode ?? holding.currencyCode
    }
}

private struct DividendCurrencyTotal: Identifiable {
    let currencyCode: String
    let amount: Double

    var id: String { currencyCode }
}

private struct DividendChartPoint: Identifiable {
    let month: Date
    let amount: Double
    let series: String
    let rows: [DividendDetailRow]

    var detailMonth: Date {
        series == "Période précédente"
            ? Calendar.current.date(byAdding: .year, value: -1, to: month) ?? month : month
    }

    var id: String {
        "\(Int(month.timeIntervalSince1970))-\(series)"
    }
}

private struct DividendDetailRow: Identifiable {
    let id: String
    let symbol: String
    let name: String
    let portfolio: String
    let date: Date
    let amount: Double
    let details: [String]
}

private struct DividendChartSection: Identifiable {
    let currencyCode: String
    let points: [DividendChartPoint]
    let currentTotal: Double
    let previousTotal: Double

    var id: String { currencyCode }

    var changePercent: Double? {
        guard previousTotal != 0 else { return nil }
        return (currentTotal - previousTotal) / abs(previousTotal) * 100
    }
}

private struct DividendMonthSection: Identifiable {
    let monthStart: Date
    let dividends: [UpcomingDividend]

    var id: Date { monthStart }

    var totals: [DividendCurrencyTotal] {
        Dictionary(grouping: dividends, by: \.portfolioCurrencyCode)
            .map { currencyCode, dividends in
                DividendCurrencyTotal(
                    currencyCode: currencyCode,
                    amount: dividends.reduce(0) { $0 + $1.estimatedAmount }
                )
            }
            .sorted { $0.currencyCode < $1.currencyCode }
    }
}

struct DividendsView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var marketData: MarketDataStore

    @Query(sort: \Holding.symbol) private var allHoldings: [Holding]
    @Query(sort: \Portfolio.createdAt) private var portfolios: [Portfolio]
    @Query(sort: \WatchlistItem.addedAt) private var watchlistItems: [WatchlistItem]
    @Query(sort: \TradeTransaction.date, order: .reverse) private var transactions: [TradeTransaction]

    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("nexa.home.portfolios") private var globalScope = ""
    @AppStorage("nexa.dividends.afterFees") private var afterFees = true
    @State private var section: ProSection = .overview
    @State private var historySearch = ""
    @State private var historyYear = Calendar.current.component(.year, from: .now)
    @State private var historyPortfolio = ""
    @State private var historyBroker = ""
    @State private var expandedHistory: [Int: Bool] = [:]
    @State private var monthDetail: String?
    @State private var detailPoints: [DividendChartPoint] = []
    @State private var detailCurrency = ""
    @State private var detailPortfolio = ""
    private static let monthLabels = ["Jan", "Fév", "Mar", "Avr", "Mai", "Juin", "Juil", "Août", "Sep", "Oct", "Nov", "Déc"]
    @State private var selectedIncomeYear: Int?
    @AppStorage("nexa.dividends.concentrationThreshold") private var concentrationThreshold = 0.50

    private struct IncomeYear: Identifiable {
        let year: Int
        let amount: Double
        var id: Int { year }
    }

    private struct IncomeContributor: Identifiable {
        let symbol: String
        let amount: Double
        var id: String { symbol }
    }

    private enum ProSection: String, CaseIterable {
        case overview = "Aperçu"
        case calendar = "Calendrier"
        case history = "Historique"
        case analysis = "Analyse"
    }

    private var scopeIDs: Set<UUID> {
        let selected = Set(globalScope.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        let available = Set(portfolios.map(\.id))
        let scope = selected.intersection(available)
        return scope.isEmpty ? available : scope
    }

    private var holdings: [Holding] {
        allHoldings.filter { $0.portfolio.map { scopeIDs.contains($0.id) } ?? globalScope.isEmpty }
    }

    private func receivedValue(_ transaction: TradeTransaction) -> Double {
        DividendCalculationService.recordedAmount(amount: transaction.grossAmount, fees: transaction.fees, afterRecordedFees: afterFees)
    }
    @AppStorage("nexa.dividends.calendar") private var showCalendar = false
    @AppStorage("nexa.dividends.paymentDates") private var showPaymentDates = true
    @State private var selectedCalendarDay: Date?
    @AppStorage("dividends.historyPeriod") private var historyPeriodRawValue = DividendHistoryPeriod.sixMonths.rawValue

    private var historyPeriod: DividendHistoryPeriod {
        DividendHistoryPeriod(rawValue: historyPeriodRawValue) ?? .sixMonths
    }

    private var recordedDividendTransactions: [TradeTransaction] {
        transactions.filter { transaction in
            transaction.kind == .dividend && transaction.date <= .now && transaction.grossAmount != 0 &&
                (transaction.portfolio.map { scopeIDs.contains($0.id) } ?? globalScope.isEmpty)
        }
    }

    private var transactionsInSelectedPeriod: [TradeTransaction] {
        recordedDividendTransactions.filter { $0.date >= historyPeriod.startDate }
    }

    private var receivedPaymentCount: Int {
        transactionsInSelectedPeriod.filter { $0.grossAmount > 0 }.count
    }

    private var receivedTotals: [DividendCurrencyTotal] {
        Dictionary(grouping: transactionsInSelectedPeriod, by: \.currencyCode)
            .map { currencyCode, transactions in
                DividendCurrencyTotal(
                    currencyCode: currencyCode,
                    amount: transactions.reduce(0) { $0 + receivedValue($1) }
                )
            }
            .sorted { $0.currencyCode < $1.currencyCode }
    }

    private var recentReceivedDividends: [TradeTransaction] {
        Array(recordedDividendTransactions.filter { $0.grossAmount > 0 }.prefix(10))
    }

    private var dividendChartSections: [DividendChartSection] {
        let calendar = Calendar.current
        let now = Date.now
        guard let currentMonth = calendar.date(
            from: calendar.dateComponents([.year, .month], from: now)
        ) else { return [] }

        let months = (0..<12).compactMap { offset in
            calendar.date(byAdding: .month, value: offset - 11, to: currentMonth)
        }
        let currencies = Set(recordedDividendTransactions.map { $0.currencyCode.uppercased() })

        return currencies.sorted().map { currencyCode in
            var points: [DividendChartPoint] = []
            var currentTotal = 0.0
            var previousTotal = 0.0

            for month in months {
                let currentRows = recordedRows(
                    currencyCode: currencyCode,
                    month: month,
                    upperBound: month == currentMonth ? now : nil
                )
                let previousMonth = calendar.date(byAdding: .year, value: -1, to: month) ?? month
                let previousUpperBound = month == currentMonth
                    ? calendar.date(byAdding: .year, value: -1, to: now)
                    : nil
                let previousRows = recordedRows(
                    currencyCode: currencyCode,
                    month: previousMonth,
                    upperBound: previousUpperBound
                )

                let currentAmount = currentRows.reduce(0.0) { $0 + $1.amount }
                let previousAmount = previousRows.reduce(0.0) { $0 + $1.amount }
                currentTotal += currentAmount
                previousTotal += previousAmount
                points.append(DividendChartPoint(
                    month: month,
                    amount: currentAmount,
                    series: "Période actuelle", rows: currentRows
                ))
                points.append(DividendChartPoint(
                    month: month,
                    amount: previousAmount,
                    series: "Période précédente", rows: previousRows
                ))
            }

            return DividendChartSection(
                currencyCode: currencyCode,
                points: points,
                currentTotal: currentTotal,
                previousTotal: previousTotal
            )
        }
        .filter { section in
            section.points.contains { point in point.amount != 0 }
        }
    }

    private var upcomingDividends: [UpcomingDividend] {
        let startOfToday = Calendar.current.startOfDay(for: .now)
        return holdings.compactMap { holding in
            guard holding.quantity > 0,
                  let date = holding.nextDividendDate,
                  date >= startOfToday
            else { return nil }
            return UpcomingDividend(holding: holding, date: date)
        }
        .sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            let symbolComparison = lhs.holding.symbol.localizedCaseInsensitiveCompare(rhs.holding.symbol)
            if symbolComparison != .orderedSame { return symbolComparison == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private var monthSections: [DividendMonthSection] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: upcomingDividends) { dividend in
            calendar.date(
                from: calendar.dateComponents([.year, .month], from: dividend.date)
            ) ?? calendar.startOfDay(for: dividend.date)
        }
        return grouped.keys.sorted().compactMap { monthStart in
            guard let dividends = grouped[monthStart] else { return nil }
            return DividendMonthSection(monthStart: monthStart, dividends: dividends)
        }
    }

    private var forecastSections: [DividendChartSection] {
        let calendar = Calendar.current
        guard let start = calendar.dateInterval(of: .month, for: .now)?.start,
              let end = calendar.date(byAdding: .month, value: 12, to: start)
        else { return [] }

        let months = (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: start) }
        var totals: [String: [Date: [DividendDetailRow]]] = [:]
        for dividend in upcomingDividends where dividend.estimatedAmount > 0 && dividend.date < end {
            let cadence: Int?
            switch dividend.holding.dividendPaymentsLastTwelveMonths {
            case 2: cadence = 6
            case 4: cadence = 3
            case 12: cadence = 1
            default: cadence = nil
            }
            var date = dividend.date
            var occurrence = 0
            while date < end {
                if let month = calendar.dateInterval(of: .month, for: date)?.start {
                    let holding = dividend.holding
                    let status = occurrence > 0 || holding.nextDividendDateIsEstimated ? "Détachement estimé" : "Détachement annoncé"
                    let row = DividendDetailRow(id: "\(holding.id)-\(occurrence)", symbol: holding.symbol,
                        name: holding.displayName, portfolio: holding.portfolio?.name ?? "Portefeuille", date: date,
                        amount: dividend.estimatedAmount,
                        details: [status, "Paiement : à confirmer",
                                  "\(holding.quantity.formatted(.number)) titres actuellement détenus",
                                  "\(dividend.estimatedPerShare.currency(holding.currencyCode)) estimé par titre"])
                    totals[dividend.portfolioCurrencyCode, default: [:]][month, default: []].append(row)
                }
                occurrence += 1
                guard let cadence,
                      let next = calendar.date(byAdding: .month, value: cadence * occurrence, to: dividend.date)
                else { break }
                date = next
            }
        }

        return totals.keys.sorted().map { currency in
            let amounts = totals[currency] ?? [:]
            return DividendChartSection(
                currencyCode: currency,
                points: months.map { month in
                    let rows = amounts[month] ?? []
                    return DividendChartPoint(month: month, amount: rows.reduce(0.0) { $0 + $1.amount }, series: "Prévision", rows: rows)
                },
                currentTotal: amounts.values.flatMap { $0 }.reduce(0.0) { $0 + $1.amount },
                previousTotal: 0
            )
        }
    }

    private var forecastCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Prochains dividendes par mois", systemImage: "chart.bar.fill")
                .font(.headline)
            let sections = forecastSections
            if hideBalances {
                Text("Montants masqués").foregroundStyle(AppTheme.secondaryText)
            } else if sections.isEmpty {
                Text("Aucune prévision disponible. Actualise les dividendes pour rechercher les prochaines dates.")
                    .foregroundStyle(AppTheme.secondaryText)
            } else {
                ForEach(sections) { section in
                    Text("Total estimé sur 12 mois · \(section.currentTotal.currency(section.currencyCode))")
                        .font(.subheadline.weight(.semibold))
                    Chart(section.points) { point in
                        BarMark(
                            x: .value("Mois de détachement", point.month, unit: .month),
                            y: .value("Montant estimé", point.amount)
                        )
                        .foregroundStyle(AppTheme.accent.opacity(0.65))
                        .cornerRadius(3)
                        .accessibilityLabel(point.month.formatted(.dateTime.month(.wide).year()))
                        .accessibilityValue(point.amount.currency(section.currencyCode))
                    }
                    .chartOverlay { proxy in monthTapOverlay(proxy, section: section) }
                    .chartXAxis {
                        AxisMarks(values: section.points.map(\.month)) { value in
                            AxisValueLabel {
                                if let month = value.as(Date.self) {
                                    Text(Self.monthLabels[Calendar.current.component(.month, from: month) - 1])
                                        .font(.system(size: 9))
                                        .rotationEffect(.degrees(-55))
                                        .frame(height: 32)
                                }
                            }
                        }
                    }
                    .frame(height: 190)
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(section.points) { point in
                                Button { openMonth(point, section: section) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(point.month.formatted(.dateTime.month(.abbreviated).year()))
                                        .foregroundStyle(AppTheme.secondaryText)
                                    Text(point.amount.currency(section.currencyCode))
                                        .fontWeight(.semibold)
                                }
                                .font(.caption2)
                                .frame(minHeight: 44)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Text("Mois de détachement. Les échéances suivantes sont projetées à partir de la fréquence des dividendes des 12 derniers mois. Un mois à 0 indique qu’aucun montant n’a pu être projeté.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }
        .appCard()
    }

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()

            ScrollView {
                LazyVStack(spacing: 14) {
                    Picker("Dividendes", selection: $section) {
                        ForEach(ProSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if section == .overview {
                    NavigationLink {
                        DividendProjectionView(currencies: projectionCurrencies)
                    } label: {
                        Label("Objectifs et simulations", systemImage: "target")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .appCard()
                    }
                    annualizedOverview
                    forecastCard
                    receivedSummaryCard
                    }
                    if section == .analysis {
                        annualizedOverview
                        growthAnalysis
                        concentrationAnalysis
                    }
                    if section == .history || section == .analysis {
                    Toggle("Déduire les frais enregistrés", isOn: $afterFees).appCard()
                    if dividendChartSections.isEmpty {
                        emptyDividendChartCard
                    } else {
                        ForEach(dividendChartSections) { section in
                            dividendChartCard(section)
                        }
                    }
                    }
                    if section == .history {
                        completeHistory
                    }
                    if section == .overview {
                    recentReceivedCard
                    }
                    if section == .calendar {
                    Picker("Type de date", selection: $showPaymentDates) {
                        Text("Versements").tag(true)
                        Text("Détachements").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if showPaymentDates {
                        paymentSchedule
                    } else {
                    introductionCard
                    Picker("Présentation des détachements", selection: $showCalendar) {
                        Text("Liste").tag(false)
                        Text("Calendrier").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if upcomingDividends.isEmpty {
                        EmptyStateView(
                            icon: "calendar.badge.clock",
                            title: "Aucun dividende à venir",
                            message: "Actualise les cours pour rechercher les prochaines dates de tes positions."
                        )
                        .appCard()
                    } else {
                        ForEach(monthSections) { section in
                            monthHeader(section)
                            if showCalendar { calendarGrid(section) }
                            ForEach(section.dividends.filter { dividend in
                                !showCalendar || selectedCalendarDay.map {
                                    Calendar.current.isDate($0, inSameDayAs: dividend.date)
                                } == true
                            }) { dividend in
                                dividendCard(dividend)
                            }
                        }
                    }

                    Text("Les dates peuvent être annoncées ou estimées à partir de la cadence des versements récents. Les montants utilisent le dernier dividende connu et restent indicatifs.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)
                        .padding(.horizontal, 4)
                    }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .refreshable { await refreshQuotes() }
        }
        .navigationTitle("Dividendes")
        .sheet(isPresented: Binding(get: { monthDetail != nil }, set: { if !$0 { monthDetail = nil } })) {
            NavigationStack { monthDetailContent }
                .presentationDetents([.large])
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    hideBalances.toggle()
                } label: {
                    Image(systemName: hideBalances ? "eye.slash" : "eye")
                }
                .accessibilityLabel(hideBalances ? "Afficher les montants" : "Masquer les montants")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refreshQuotes() }
                } label: {
                    if marketData.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(marketData.isRefreshing)
                .accessibilityLabel("Actualiser les dividendes")
            }
        }
        .alert("Actualisation", isPresented: Binding(
            get: { marketData.errorMessage != nil },
            set: { if !$0 { marketData.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { marketData.errorMessage = nil }
        } message: {
            Text(marketData.errorMessage ?? "")
        }
    }

    private var paymentSchedule: some View {
        let calendar = Calendar.current
        let payments = transactions.filter { transaction in
            transaction.kind == .dividend && transaction.grossAmount > 0 &&
                (transaction.portfolio.map { scopeIDs.contains($0.id) } ?? globalScope.isEmpty)
        }
        let groups = Dictionary(grouping: payments) {
            calendar.dateInterval(of: .month, for: $0.date)?.start ?? $0.date
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Prochains versements").font(.headline)
            ForEach(upcomingDividends) { dividend in
                let history = payments.filter {
                    $0.symbol == dividend.holding.symbol &&
                    $0.portfolio?.id == dividend.holding.portfolio?.id
                }.map(\.date)
                if !history.contains(where: { $0 >= dividend.date && $0 > .now }) {
                    let estimated = DividendCalculationService.estimatedPayment(after: dividend.date, payments: history, now: .now)
                    LabeledContent {
                        Text(estimated.map { $0.formatted(date: .abbreviated, time: .omitted) + " · estimé" } ?? "À confirmer")
                    } label: {
                        Text(dividend.holding.displayName)
                        Text((dividend.holding.portfolio?.name ?? dividend.holding.symbol) + " · Détachement " + dividend.date.formatted(date: .abbreviated, time: .omitted))
                    }
                }
            }
            Text("Dates de versement enregistrées").font(.headline)
            Text("Les estimations utilisent la cadence des paiements passés du même titre dans le même portefeuille.")
                .font(.footnote).foregroundStyle(AppTheme.secondaryText)
            if groups.isEmpty { Text("Aucun versement daté dans cette sélection.") }
            ForEach(groups.keys.sorted(by: >), id: \.self) { month in
                DisclosureGroup(month.formatted(.dateTime.month(.wide).year())) {
                    ForEach(groups[month] ?? []) { payment in
                        receivedDividendRow(payment)
                        if payment.date > .now { Text("Versement à venir").font(.caption) }
                    }
                }
            }
        }
        .appCard()
    }

    private func calendarGrid(_ section: DividendMonthSection) -> some View {
        let calendar = Calendar.current
        let offset = (calendar.component(.weekday, from: section.monthStart) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: section.monthStart)?.count ?? 0
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        let eventDays = Set(section.dividends.map { calendar.component(.day, from: $0.date) })
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(0..<7, id: \.self) { index in
                Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.secondaryText)
            }
            ForEach(0..<(offset + count), id: \.self) { index in
                if index < offset {
                    Color.clear.frame(height: 44).accessibilityHidden(true)
                } else {
                    let day = index - offset + 1
                    let date = calendar.date(byAdding: .day, value: day - 1, to: section.monthStart) ?? section.monthStart
                    let selected = selectedCalendarDay.map { calendar.isDate($0, inSameDayAs: date) } ?? false
                    Button { selectedCalendarDay = date } label: {
                        VStack(spacing: 2) {
                            Text("\(day)").monospacedDigit()
                            Circle().fill(eventDays.contains(day) ? AppTheme.accent : .clear).frame(width: 5, height: 5)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? AppTheme.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(!eventDays.contains(day))
                    .accessibilityLabel("Détachements du \(date.formatted(date: .long, time: .omitted))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .appCard()
    }

    private var growthAnalysis: some View {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: .now)
        let byCurrency = Dictionary(grouping: recordedDividendTransactions, by: \.currencyCode)
        return VStack(alignment: .leading, spacing: 14) {
            Label("Croissance des revenus reçus", systemImage: "chart.bar.xaxis").font(.headline)
            if hideBalances {
                Text("Montants masqués")
            } else if byCurrency.isEmpty {
                Text("Aucun paiement enregistré.")
            } else {
                ForEach(byCurrency.keys.sorted(), id: \.self) { currency in
                    let byYear = Dictionary(grouping: byCurrency[currency] ?? []) {
                        calendar.component(.year, from: $0.date)
                    }
                    let points = byYear.keys.sorted().map { year in
                        IncomeYear(year: year, amount: (byYear[year] ?? []).reduce(0.0) { $0 + receivedValue($1) })
                    }
                    Text(currency).font(.subheadline.bold())
                    Chart(points) { point in
                        BarMark(x: .value("Année", point.year), y: .value("Revenus enregistrés", point.amount))
                            .foregroundStyle(point.year == currentYear ? AppTheme.accent.opacity(0.45) : AppTheme.accent)
                            .accessibilityLabel(String(point.year))
                            .accessibilityValue(point.amount.currency(currency))
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { value in
                            AxisValueLabel {
                                if let year = value.as(Int.self) { Text(String(year)) }
                            }
                        }
                    }
                    .chartXSelection(value: $selectedIncomeYear)
                    .frame(height: 155)
                    if let point = points.first(where: { $0.year == selectedIncomeYear }) {
                        LabeledContent(String(point.year), value: point.amount.currency(currency))
                    }
                    let complete = points.filter { $0.year < currentYear }
                    if let latest = complete.last {
                        ForEach([1, 3, 5, 10], id: \.self) { years in
                            let baseline = complete.first { $0.year == latest.year - years }
                            let growth = baseline.flatMap {
                                DividendCalculationService.annualGrowth(initial: $0.amount, final: latest.amount, years: years)
                            }
                            LabeledContent("Croissance annualisée · \(years) an(s)",
                                           value: growth?.formatted(.percent.precision(.fractionLength(2))) ?? "Indisponible")
                        }
                    }
                }
                Text("Année en cours en teinte claire. Les comparaisons portent sur les années civiles écoulées et dépendent de la couverture des imports. Elles incluent l’effet des achats et des ventes.")
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }
        .appCard()
    }

    private var concentrationAnalysis: some View {
        let groups = Dictionary(grouping: holdings.filter { $0.estimatedAnnualDividendIncome > 0 }) {
            $0.portfolio?.currencyCode ?? $0.currencyCode
        }
        return VStack(alignment: .leading, spacing: 14) {
            Label("Concentration des revenus", systemImage: "chart.donut").font(.headline)
            if hideBalances {
                Text("Montants masqués")
            } else if groups.isEmpty {
                Text("Aucun revenu annualisé disponible.")
            } else {
                Picker("Seuil d’alerte pour les trois premiers titres", selection: $concentrationThreshold) {
                    ForEach([0.25, 0.40, 0.50, 0.60, 0.75], id: \.self) { value in
                        Text(value.formatted(.percent)).tag(value)
                    }
                }
                ForEach(groups.keys.sorted(), id: \.self) { currency in
                    let contributors = Dictionary(grouping: groups[currency] ?? [], by: \.symbol)
                        .map { symbol, positions in
                            IncomeContributor(symbol: symbol, amount: positions.reduce(0.0) { $0 + $1.estimatedAnnualDividendIncome })
                        }
                        .sorted { $0.amount > $1.amount }
                    let total = contributors.reduce(0.0) { $0 + $1.amount }
                    if total.isFinite && total > 0 {
                        Text(currency).font(.subheadline.bold())
                        Chart(contributors.prefix(5)) { contributor in
                            BarMark(x: .value("Part des revenus", contributor.amount / total), y: .value("Titre", contributor.symbol))
                                .foregroundStyle(AppTheme.accent)
                                .accessibilityValue((contributor.amount / total).formatted(.percent))
                        }
                        .chartXAxis(.hidden)
                        .frame(height: CGFloat(min(5, contributors.count)) * 30 + 15)
                        ForEach([1, 3, 5], id: \.self) { count in
                            let share = contributors.prefix(count).reduce(0.0) { $0 + $1.amount } / total
                            LabeledContent("Top \(count)", value: share.formatted(.percent.precision(.fractionLength(1))))
                        }
                        let topThree = contributors.prefix(3).reduce(0.0) { $0 + $1.amount } / total
                        if topThree >= concentrationThreshold {
                            Label("Le top 3 atteint ton seuil de concentration.", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
        .appCard()
    }

    private var completeHistory: some View {
        let calendar = Calendar.current
        let now = Date.now
        let years = Set(recordedDividendTransactions.map { calendar.component(.year, from: $0.date) })
            .union([calendar.component(.year, from: now)])
        let brokers = Set(recordedDividendTransactions.map(brokerName)).sorted()
        let rows = recordedDividendTransactions.filter {
            calendar.component(.year, from: $0.date) == historyYear &&
            (historyPortfolio.isEmpty || $0.portfolio?.id.uuidString == historyPortfolio) &&
            (historyBroker.isEmpty || brokerName($0) == historyBroker) &&
            (historySearch.isEmpty || $0.symbol.localizedCaseInsensitiveContains(historySearch)
                || $0.displayName.localizedCaseInsensitiveContains(historySearch))
        }
        let months = Dictionary(grouping: rows) { calendar.component(.month, from: $0.date) }
        return LazyVStack(alignment: .leading, spacing: 12) {
            Picker("Année", selection: $historyYear) {
                ForEach(years.sorted(by: >), id: \.self) { Text(String($0)).tag($0) }
            }
            Picker("Portefeuille", selection: $historyPortfolio) {
                Text("Tous dans la sélection").tag("")
                ForEach(portfolios.filter { scopeIDs.contains($0.id) }) { Text($0.name).tag($0.id.uuidString) }
            }
            Picker("Courtier", selection: $historyBroker) {
                Text("Tous").tag("")
                ForEach(brokers, id: \.self) { Text($0).tag($0) }
            }
            TextField("Rechercher par nom ou ticker", text: $historySearch).textFieldStyle(.roundedBorder)
            LabeledContent("Total \(String(historyYear))", value: historyTotal(rows))
                .font(.headline.monospacedDigit())
            if rows.isEmpty { Text("Aucun versement pour cette sélection.") }
            ForEach(months.keys.sorted(by: >), id: \.self) { month in
                let payments = months[month] ?? []
                let key = historyYear * 100 + month
                let isCurrent = historyYear == calendar.component(.year, from: now) && month == calendar.component(.month, from: now)
                DisclosureGroup(isExpanded: Binding(
                    get: { expandedHistory[key] ?? isCurrent },
                    set: { expandedHistory[key] = $0 }
                )) {
                    ForEach(payments) { transaction in
                        HStack(spacing: 8) {
                            SymbolBadge(symbol: transaction.symbol, size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(transaction.displayName).font(.subheadline.weight(.semibold))
                                Text("\(transaction.symbol) · \(brokerName(transaction))")
                                Text(transaction.date.formatted(date: .abbreviated, time: .omitted))
                            }
                            .font(.caption)
                            Spacer()
                            Text(hideBalances ? "••••" : receivedValue(transaction).currency(transaction.currencyCode))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(AppTheme.positive)
                        }
                        .padding(.vertical, 4)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Self.monthLabels[month - 1]).font(.headline)
                        Text("\(payments.count) versement(s) · \(historyTotal(payments))")
                            .font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                }
                .appCard()
            }
        }
        .onChange(of: globalScope) { historyPortfolio = ""; historyBroker = "" }
    }

    private func brokerName(_ transaction: TradeTransaction) -> String {
        switch transaction.externalSource?.split(separator: ":").first?.lowercased() {
        case "boursobank": "BoursoBank"
        case "trading212": "Trading 212"
        case "degiro": "DEGIRO"
        case "traderepublic": "Trade Republic"
        case "revolut": "Revolut"
        case nil: "Saisie manuelle"
        default: "Autre import"
        }
    }

    private func historyTotal(_ rows: [TradeTransaction]) -> String {
        if hideBalances { return "••••" }
        let groups = Dictionary(grouping: rows, by: \.currencyCode)
        if groups.isEmpty { return "—" }
        return groups.keys.sorted().map { currency in
            (groups[currency] ?? []).reduce(0.0) { $0 + receivedValue($1) }.currency(currency)
        }.joined(separator: " · ")
    }

    private var projectionCurrencies: [String] {
        Array(Set(portfolios.filter { scopeIDs.contains($0.id) }.map(\.currencyCode))).sorted()
    }

    private var annualizedOverview: some View {
        let groups = Dictionary(grouping: holdings.filter { $0.quantity > 0 }) {
            $0.portfolio?.currencyCode ?? $0.currencyCode
        }
        return VStack(alignment: .leading, spacing: 12) {
            Label("Revenus annualisés", systemImage: "banknote").font(.headline)
            if hideBalances {
                Text("Montants masqués")
            } else if groups.isEmpty {
                Text("Aucune position dans le périmètre sélectionné.")
            } else {
                ForEach(groups.keys.sorted(), id: \.self) { currency in
                    let positions = groups[currency] ?? []
                    let income = positions.reduce(0.0) { $0 + $1.estimatedAnnualDividendIncome }
                    let market = positions.reduce(0.0) { $0 + $1.marketValueInPortfolioCurrency }
                    let cost = positions.reduce(0.0) { $0 + $1.costBasisInPortfolioCurrency }
                    let current = DividendCalculationService.yield(annualIncome: income, basis: market)
                    let onCost = DividendCalculationService.yield(annualIncome: income, basis: cost)
                    if income > 0 {
                        LabeledContent("Annualisés · \(currency)", value: income.currency(currency))
                        LabeledContent("Moyenne mensuelle", value: (income / 12).currency(currency))
                        LabeledContent("Rendement actuel", value: current?.formatted(.percent.precision(.fractionLength(2))) ?? "Indisponible")
                        LabeledContent("Rendement sur prix de revient", value: onCost?.formatted(.percent.precision(.fractionLength(2))) ?? "Indisponible")
                    } else {
                        LabeledContent(currency, value: "Aucune estimation disponible")
                    }
                }
                Text("Estimation d’après les distributions sur douze mois et les quantités actuelles. Rendements hors liquidités.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.secondaryText)
            }
        }
        .monospacedDigit()
        .appCard()
    }

    private var introductionCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 27, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 54, height: 54)
                .background(AppTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text("Prochains dividendes")
                    .font(.headline)
                Text("\(upcomingDividends.count) versement\(upcomingDividends.count > 1 ? "s" : "") estimé\(upcomingDividends.count > 1 ? "s" : ""), classé\(upcomingDividends.count > 1 ? "s" : "") par date")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.secondaryText)
            }
            Spacer()
        }
        .appCard()
    }

    private var receivedSummaryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Dividendes reçus", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                Spacer()
                Text("Période glissante")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.secondaryText)
            }

            Picker("Période des dividendes reçus", selection: $historyPeriodRawValue) {
                ForEach(DividendHistoryPeriod.allCases) { period in
                    Text(period.title).tag(period.rawValue)
                }
            }
            .pickerStyle(.segmented)

            if receivedTotals.isEmpty {
                Text("Aucun dividende enregistré sur cette période.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.secondaryText)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 9) {
                    ForEach(receivedTotals) { total in
                        HStack(alignment: .firstTextBaseline) {
                            Text("Montant reçu")
                                .font(.caption)
                                .foregroundStyle(AppTheme.secondaryText)
                            Spacer()
                            Text(hideBalances ? "••••" : total.amount.currency(total.currencyCode))
                                .font(.title2.weight(.bold))
                                .foregroundStyle(total.amount >= 0 ? AppTheme.positive : AppTheme.negative)
                        }
                    }
                }

                HStack {
                    Label(
                        "\(receivedPaymentCount) versement\(receivedPaymentCount > 1 ? "s" : "")",
                        systemImage: "banknote"
                    )
                    Spacer()
                    Text(historyPeriod.title)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.secondaryText)
            }

            Text("Les annulations, retenues ou corrections fiscales enregistrées comme dividendes sont déduites du total.")
                .font(.caption2)
                .foregroundStyle(AppTheme.secondaryText)
        }
        .appCard()
    }

    private var recentReceivedCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("10 derniers dividendes reçus")
                    .font(.headline)
                Spacer()
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(AppTheme.accent)
            }

            if recentReceivedDividends.isEmpty {
                Text("Aucun dividende reçu n’est encore enregistré.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.secondaryText)
                    .padding(.vertical, 6)
            } else {
                ForEach(Array(recentReceivedDividends.enumerated()), id: \.element.id) { index, transaction in
                    receivedDividendRow(transaction)
                    if index < recentReceivedDividends.count - 1 {
                        Divider().overlay(AppTheme.border)
                    }
                }
            }
        }
        .appCard()
    }

    private var emptyDividendChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Évolution mensuelle", systemImage: "chart.bar.xaxis")
                .font(.headline)
            Text("Le graphique apparaîtra après l’enregistrement ou l’import de dividendes.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private func dividendChartCard(_ section: DividendChartSection) -> some View {
        let calendar = Calendar.current
        let months = Array(Set(section.points.map(\.month))).sorted()
        let start = months.first ?? .now
        let previousStart = calendar.date(byAdding: .year, value: -1, to: start) ?? start
        let previousEnd = calendar.date(byAdding: .year, value: -1, to: .now) ?? .now
        func period(_ first: Date, _ last: Date) -> String {
            "\(first.formatted(date: .numeric, time: .omitted)) – \(last.formatted(date: .numeric, time: .omitted))"
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Évolution mensuelle", systemImage: "chart.bar.xaxis")
                        .font(.headline)
                    Text("Comparaison des périodes · \(section.currencyCode)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                if let changePercent = section.changePercent {
                    ChangeBadge(value: changePercent)
                } else {
                    Text("Comparaison indisponible")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                chartTotal(
                    title: period(start, .now),
                    amount: section.currentTotal,
                    currencyCode: section.currencyCode,
                    color: AppTheme.accent
                )
                chartTotal(
                    title: period(previousStart, previousEnd),
                    amount: section.previousTotal,
                    currencyCode: section.currencyCode,
                    color: AppTheme.accentBlue
                )
            }

            if hideBalances {
                Label("Graphique masqué", systemImage: "eye.slash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 190)
                    .background(AppTheme.raisedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ScrollView(.horizontal) {
                Chart(section.points) { point in
                    BarMark(
                        x: .value("Mois", point.month, unit: .month),
                        y: .value("Dividendes", point.amount)
                    )
                    .position(by: .value("Période", point.series))
                    .foregroundStyle(by: .value("Période", point.series))
                    .cornerRadius(3)
                }
                .chartForegroundStyleScale([
                    "Période actuelle": AppTheme.accent,
                    "Période précédente": AppTheme.accentBlue
                ])
                .chartOverlay { proxy in monthTapOverlay(proxy, section: section) }
                .chartXAxis {
                    AxisMarks(values: months) { value in
                        AxisGridLine().foregroundStyle(AppTheme.border)
                        AxisTick().foregroundStyle(AppTheme.secondaryText)
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(Self.monthLabels[calendar.component(.month, from: date) - 1])
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(AppTheme.border)
                        AxisValueLabel()
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
                .frame(width: 520, height: 220)
                .accessibilityLabel("Dividendes mensuels des douze derniers mois comparés à l’année précédente en \(section.currencyCode)")
                }
            }

            Text("Fais défiler le graphique pour voir les douze mois. Touche un mois pour lire les deux montants.")
                .font(.caption2)
                .foregroundStyle(AppTheme.secondaryText)
        }
        .appCard()
    }

    private func chartTotal(title: String, amount: Double, currencyCode: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(AppTheme.secondaryText)
            Text(hideBalances ? "••••" : amount.currency(currencyCode))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(color)
        }
    }

    private func openMonth(_ point: DividendChartPoint, section: DividendChartSection) {
        guard !hideBalances else { return }
        detailPoints = section.points.sorted { $0.detailMonth < $1.detailMonth }
        detailCurrency = section.currencyCode
        detailPortfolio = ""
        monthDetail = point.id
    }

    private func monthTapOverlay(_ proxy: ChartProxy, section: DividendChartSection) -> some View {
        GeometryReader { geometry in
            Color.clear.contentShape(Rectangle()).gesture(
                SpatialTapGesture().onEnded { tap in
                    guard let anchor = proxy.plotFrame else { return }
                    let frame = geometry[anchor]
                    guard frame.contains(tap.location),
                          let day: Date = proxy.value(atX: tap.location.x - frame.minX) else { return }
                    let points = section.points.filter {
                        Calendar.current.isDate($0.month, equalTo: day, toGranularity: .month)
                    }
                    let range = Calendar.current.dateInterval(of: .month, for: day)
                    let middle = range.map { $0.start.addingTimeInterval($0.duration / 2) } ?? day
                    let previous = proxy.position(forX: middle).map { tap.location.x - frame.minX > $0 } ?? false
                    if let point = (previous ? points.last : points.first) { openMonth(point, section: section) }
                }
            )
        }
    }

    @ViewBuilder private var monthDetailContent: some View {
        if hideBalances {
            Label("Montants masqués", systemImage: "eye.slash")
        } else if let index = detailPoints.firstIndex(where: { $0.id == monthDetail }) {
            let point = detailPoints[index]
            let forecast = point.series == "Prévision"
            let portfolios = Set(point.rows.map(\.portfolio)).sorted()
            let rows = point.rows.filter { detailPortfolio.isEmpty || $0.portfolio == detailPortfolio }
                .sorted { $0.date < $1.date }
            List {
                Section {
                    HStack {
                        Button("Mois précédent", systemImage: "chevron.left") {
                            detailPortfolio = ""; monthDetail = detailPoints[index - 1].id
                        }.labelStyle(.iconOnly).disabled(index == 0)
                        Spacer()
                        Text(point.detailMonth.formatted(.dateTime.month(.wide).year())).font(.headline)
                        Spacer()
                        Button("Mois suivant", systemImage: "chevron.right") {
                            detailPortfolio = ""; monthDetail = detailPoints[index + 1].id
                        }.labelStyle(.iconOnly).disabled(index + 1 == detailPoints.count)
                    }
                    .buttonStyle(.borderless)
                    LabeledContent(forecast ? "Total projeté par détachement" : "Total reçu",
                                   value: point.amount.currency(detailCurrency)).monospacedDigit()
                    LabeledContent(forecast ? "Échéances projetées" : "Écritures enregistrées", value: String(point.rows.count))
                    if forecast {
                        Text("Les dates de paiement sont à confirmer. Ce total utilise le mois de détachement.")
                            .font(.footnote)
                    }
                    Picker("Portefeuille", selection: $detailPortfolio) {
                        Text("Tous").tag("")
                        ForEach(portfolios, id: \.self) { Text($0).tag($0) }
                    }
                    if !detailPortfolio.isEmpty {
                        LabeledContent("Sous-total filtré", value: rows.reduce(0.0) { $0 + $1.amount }.currency(detailCurrency))
                    }
                }
                Section("Détail") {
                    if rows.isEmpty { Text("Aucune ligne pour ce mois.") }
                    ForEach(rows) { row in
                        HStack(alignment: .top) {
                            SymbolBadge(symbol: row.symbol, size: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.name).font(.headline)
                                Text("\(row.symbol) · \(row.portfolio)").font(.caption)
                                Text(row.date.formatted(date: .abbreviated, time: .omitted)).font(.caption)
                                ForEach(row.details, id: \.self) { Text($0).font(.caption) }
                            }
                            Spacer(minLength: 4)
                            Text(row.amount.currency(detailCurrency)).font(.subheadline.monospacedDigit())
                        }
                    }
                }
            }
            .navigationTitle("Dividendes du mois")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fermer") { monthDetail = nil } }
        }
    }

    private func recordedRows(currencyCode: String, month: Date, upperBound: Date?) -> [DividendDetailRow] {
        let calendar = Calendar.current
        guard let end = calendar.date(byAdding: .month, value: 1, to: month) else { return [] }
        return recordedDividendTransactions.compactMap { transaction in
            guard transaction.currencyCode.uppercased() == currencyCode,
                  transaction.date >= month,
                  transaction.date < end,
                  upperBound.map({ transaction.date <= $0 }) ?? true
            else { return nil }
            return DividendDetailRow(id: transaction.id.uuidString, symbol: transaction.symbol,
                name: transaction.displayName, portfolio: transaction.portfolio?.name ?? "Portefeuille",
                date: transaction.date, amount: receivedValue(transaction),
                details: ["Reçu · \(transaction.date.formatted(date: .abbreviated, time: .omitted))",
                          "Détachement : à confirmer",
                          "Montant enregistré : \(transaction.grossAmount.currency(currencyCode))",
                          "Frais enregistrés : \(transaction.fees.currency(currencyCode))"])
        }
    }

    private func receivedDividendRow(_ transaction: TradeTransaction) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "banknote.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.positive)
                .frame(width: 38, height: 38)
                .background(AppTheme.positive.opacity(0.10), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(transaction.symbol)
                    .font(.subheadline.weight(.bold))
                Text(transaction.displayName)
                    .font(.caption)
                    .foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
                Text("\(transaction.date.formatted(.dateTime.day().month(.abbreviated).year())) · \(transaction.portfolio?.name ?? "Portefeuille")")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            Text(hideBalances ? "••••" : receivedValue(transaction).currency(transaction.currencyCode))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(AppTheme.positive)
        }
    }

    private func monthHeader(_ section: DividendMonthSection) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(section.monthStart.formatted(.dateTime.month(.wide).year()).capitalized)
                    .font(.title3.weight(.bold))
                Text("\(section.dividends.count) dividende\(section.dividends.count > 1 ? "s" : "") prévu\(section.dividends.count > 1 ? "s" : "")")
                    .font(.caption)
                    .foregroundStyle(AppTheme.secondaryText)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text("Total prévu")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.secondaryText)
                ForEach(section.totals) { total in
                    Text(hideBalances ? "••••" : total.amount.currency(total.currencyCode))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.positive)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 10)
    }

    private func dividendCard(_ dividend: UpcomingDividend) -> some View {
        NavigationLink {
            SecurityDetailView(
                symbol: dividend.holding.symbol,
                displayName: dividend.holding.displayName,
                currentPrice: dividend.holding.currentPrice,
                previousClose: dividend.holding.previousClose,
                currencyCode: dividend.holding.currencyCode,
                annualDividendPerShare: dividend.holding.annualDividendPerShare,
                dividendYieldPercent: dividend.holding.dividendYieldPercent,
                lastDividendPerShare: dividend.holding.lastDividendPerShare,
                lastDividendDate: dividend.holding.lastDividendDate,
                nextDividendDate: dividend.holding.nextDividendDate,
                nextDividendDateIsEstimated: dividend.holding.nextDividendDateIsEstimated,
                dividendPaymentsLastTwelveMonths: dividend.holding.dividendPaymentsLastTwelveMonths,
                quantity: dividend.holding.quantity,
                fxRateToPortfolioCurrency: dividend.holding.fxRateToPortfolioCurrency,
                portfolioCurrencyCode: dividend.portfolioCurrencyCode,
                averagePurchasePrice: dividend.holding.purchasePrice,
                portfolio: dividend.holding.portfolio
            )
        } label: {
            HStack(spacing: 14) {
                VStack(spacing: 1) {
                    Text("EX-DIV.")
                        .font(.caption2.weight(.semibold))
                    Text(dividend.date.formatted(.dateTime.day()))
                        .font(.title2.weight(.bold))
                    Text(dividend.date.formatted(.dateTime.month(.abbreviated)))
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                }
                .foregroundStyle(AppTheme.accent)
                .frame(width: 52, height: 58)
                .background(AppTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Date ex-dividende : \(dividend.date.formatted(date: .long, time: .omitted))")

                SymbolBadge(symbol: dividend.holding.symbol, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(dividend.holding.symbol)
                            .font(.headline)
                        Text(dividend.holding.nextDividendDateIsEstimated ? "DATE ESTIMÉE" : "DATE ANNONCÉE")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(dividend.holding.nextDividendDateIsEstimated ? AppTheme.accent : AppTheme.positive)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                (dividend.holding.nextDividendDateIsEstimated ? AppTheme.accent : AppTheme.positive).opacity(0.11),
                                in: Capsule()
                            )
                    }
                    Text(dividend.holding.displayName)
                        .font(.caption)
                        .foregroundStyle(AppTheme.secondaryText)
                        .lineLimit(1)
                    Text("\(dividend.holding.portfolio?.name ?? "Portefeuille") · \(dividend.holding.quantity.formatted(.number.precision(.fractionLength(0...4)))) actions")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 4) {
                    Text(
                        hideBalances
                            ? "••••"
                            : dividend.estimatedPerShare > 0
                                ? dividend.estimatedAmount.currency(dividend.portfolioCurrencyCode)
                                : "—"
                    )
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.positive)
                    if dividend.estimatedPerShare > 0 {
                        Text("≈ \(dividend.estimatedPerShare.currency(dividend.holding.currencyCode))/action")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.secondaryText)
                    } else {
                        Text("Montant indisponible")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.secondaryText)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .appCard()
    }

    @MainActor
    private func refreshQuotes() async {
        await marketData.refresh(
            holdings: holdings,
            watchlistItems: watchlistItems,
            context: modelContext
        )
    }
}

private struct DividendProjectionView: View {
    let currencies: [String]
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("nexa.dividends.simulationGoal") private var goal = 1000.0
    @State private var currency = ""
    @State private var initialCapital = 0.0
    @State private var monthlyContribution = 0.0
    @State private var yieldPercent = 0.0
    @State private var lowerYieldPercent = 0.0
    @State private var higherYieldPercent = 0.0
    @State private var reinvestmentPercent = 100.0
    @AppStorage("nexa.dividends.simulationTax") private var taxPercent = 0.0
    @AppStorage("nexa.dividends.simulationInflation") private var inflationPercent = 0.0
    @State private var years = 10
    @State private var selection: Int?

    private var displayCurrency: String { currency.isEmpty ? (currencies.first ?? "EUR") : currency }

    var body: some View {
        Form {
            if hideBalances {
                Label("Montants masqués", systemImage: "eye.slash")
            } else {
                inputs
                results
            }
        }
        .navigationTitle("Objectifs et simulations")
        .monospacedDigit()
    }

    private var inputs: some View {
        Section("Hypothèses") {
            Picker("Devise du scénario", selection: $currency) {
                Text("Devise du périmètre (\(currencies.first ?? "EUR"))").tag("")
                ForEach(Array(Set(currencies + ["EUR", "USD", "GBP", "CHF", "CAD", "JPY"])).sorted(), id: \.self) {
                    Text($0).tag($0)
                }
            }
            amountField("Capital initial", value: $initialCapital)
            amountField("Apport de fin de mois", value: $monthlyContribution)
            amountField("Objectif mensuel net", value: $goal)
            amountField("Pessimiste · rendement (%)", value: $lowerYieldPercent)
            amountField("Neutre · rendement (%)", value: $yieldPercent)
            amountField("Optimiste · rendement (%)", value: $higherYieldPercent)
            amountField("Retenue simulée sur les dividendes (%)", value: $taxPercent)
            amountField("Inflation annuelle (%)", value: $inflationPercent)
            Stepper("Durée · \(years) ans", value: $years, in: 1...50)
            VStack(alignment: .leading) {
                Text("Réinvestissement · \(reinvestmentPercent.formatted(.number)) %")
                Slider(value: $reinvestmentPercent, in: 0...100, step: 5)
                    .accessibilityLabel("Pourcentage réinvesti")
            }
            Text("Les cours, rendements et apports restent constants. La retenue saisie s’applique aux distributions avant réinvestissement. Le pouvoir d’achat est exprimé dans la monnaie d’aujourd’hui. Les frais sont exclus.")
                .font(.footnote)
                .foregroundStyle(AppTheme.secondaryText)
        }
    }

    private func amountField(_ label: String, value: Binding<Double>) -> some View {
        LabeledContent(label) {
            TextField(label, value: value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }

    private var results: some View {
        let rate = yieldPercent / 100
        let tax = taxPercent / 100
        let inflation = inflationPercent / 100
        let netRate = rate * (1 - tax)
        let projected = DividendCalculationService.project(initialCapital: initialCapital,
            monthlyContribution: monthlyContribution, annualYield: rate,
            reinvestment: reinvestmentPercent / 100, years: years, taxRate: tax, inflation: inflation)
        let cashOnly = DividendCalculationService.project(initialCapital: initialCapital,
            monthlyContribution: monthlyContribution, annualYield: rate, reinvestment: 0, years: years, taxRate: tax, inflation: inflation)
        let lower = DividendCalculationService.project(initialCapital: initialCapital,
            monthlyContribution: monthlyContribution, annualYield: lowerYieldPercent / 100,
            reinvestment: reinvestmentPercent / 100, years: years, taxRate: tax, inflation: inflation)
        let higher = DividendCalculationService.project(initialCapital: initialCapital,
            monthlyContribution: monthlyContribution, annualYield: higherYieldPercent / 100,
            reinvestment: reinvestmentPercent / 100, years: years, taxRate: tax, inflation: inflation)
        let ordered = lowerYieldPercent <= yieldPercent && yieldPercent <= higherYieldPercent
        return Section("Résultats simulés") {
            if !(0...1).contains(tax) || !(0...1).contains(inflation) {
                Text("Renseigne une retenue et une inflation comprises entre 0 et 100 %.")
            } else if !ordered || lower.isEmpty || higher.isEmpty {
                Text("Saisis trois rendements dans l’ordre croissant, entre 0 et 100 %.")
            } else {
            if let required = DividendCalculationService.requiredCapital(monthlyGoal: goal, annualYield: netRate),
               yieldPercent <= 100 {
                LabeledContent("Capital théorique nécessaire", value: required.currency(displayCurrency))
                let reached = projected.first { $0.realCapital * netRate / 12 >= goal }
                let timing = initialCapital * netRate / 12 >= goal
                    ? "Déjà atteint"
                    : reached.map { "Année \($0.year)" } ?? "Hors horizon"
                if !projected.isEmpty { LabeledContent("Objectif", value: timing) }
            } else {
                Text("Renseigne un objectif positif et un rendement supérieur à 0 % pour estimer le capital nécessaire.")
            }
            if let last = projected.last, let baseline = cashOnly.last {
                Chart {
                    ForEach(projected) { point in
                        LineMark(x: .value("Année", point.year), y: .value("Capital investi", point.capital))
                            .foregroundStyle(by: .value("Scénario", "Neutre"))
                    }
                    ForEach(lower) { point in
                        LineMark(x: .value("Année", point.year), y: .value("Capital investi", point.capital))
                            .foregroundStyle(by: .value("Scénario", "Pessimiste"))
                    }
                    ForEach(higher) { point in
                        LineMark(x: .value("Année", point.year), y: .value("Capital investi", point.capital))
                            .foregroundStyle(by: .value("Scénario", "Optimiste"))
                    }
                    ForEach(cashOnly) { point in
                        LineMark(x: .value("Année", point.year), y: .value("Capital investi", point.capital))
                            .foregroundStyle(by: .value("Scénario", "Neutre sans réinvestissement"))
                    }
                }
                .chartXSelection(value: $selection)
                .frame(height: 180)
                let point = projected.first { $0.year == selection } ?? last
                LabeledContent("Capital · année \(point.year)", value: point.capital.currency(displayCurrency))
                LabeledContent("Capital en monnaie d’aujourd’hui", value: point.realCapital.currency(displayCurrency))
                LabeledContent("Dividendes bruts de l’année", value: point.grossIncome.currency(displayCurrency))
                LabeledContent("Dividendes nets simulés", value: point.income.currency(displayCurrency))
                LabeledContent("Dividendes nets en monnaie d’aujourd’hui", value: point.realIncome.currency(displayCurrency))
                LabeledContent("Capital final sans réinvestissement", value: baseline.capital.currency(displayCurrency))
                if let downside = lower.last, let upside = higher.last {
                    LabeledContent("Capital final pessimiste", value: downside.capital.currency(displayCurrency))
                    LabeledContent("Capital final optimiste", value: upside.capital.currency(displayCurrency))
                }
            } else {
                Text("Saisis un capital et un apport positifs ou nuls, et un rendement de 0 à 100 %.")
            }
            }
        }
    }
}
