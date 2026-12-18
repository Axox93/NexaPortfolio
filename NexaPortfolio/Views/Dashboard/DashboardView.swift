import SwiftUI
import SwiftData
import Charts

private enum DashboardPositionSort: String, CaseIterable, Identifiable {
    case value
    case alphabetical
    case dividendYield

    var id: String { rawValue }

    var title: String {
        switch self {
        case .value: "Valeur détenue"
        case .alphabetical: "Ordre alphabétique"
        case .dividendYield: "Dividende le plus élevé"
        }
    }
}

struct DashboardView: View {
    let openTab: (NexaTab) -> Void
    @State private var searching = false
    @State private var searchResult: SymbolSearchResult?
    @State private var detailResult: SymbolSearchResult?
    @AppStorage("nexa.valuationHistory") private var valuationData = Data()
    @State private var historyRange = "1A"
    @State private var historySelection: Date?

    private struct Valuation: Codable, Identifiable {
        let date: Date
        let amount: Double
        let scope: String
        var id: Date { date }
    }

    private var valuationScope: String {
        ([primaryCurrency] + portfolios.map { $0.id.uuidString }.sorted()).joined(separator: "/")
    }

    private var valuations: [Valuation] {
        (try? JSONDecoder().decode([Valuation].self, from: valuationData)) ?? []
    }
    @AppStorage("nexa.monthlyDividendGoal") private var monthlyGoal = 0.0
    @State private var editingGoal = false
    @State private var goalInput = ""
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var marketData: MarketDataStore

    @Query(sort: \Portfolio.createdAt) private var allPortfolios: [Portfolio]
    @Query(sort: \Holding.symbol) private var allHoldings: [Holding]
    @Query(sort: \WatchlistItem.addedAt) private var watchlistItems: [WatchlistItem]
    @Query(sort: \TradeTransaction.date, order: .reverse) private var allTransactions: [TradeTransaction]
    @AppStorage("nexa.home.portfolios") private var selectedIDs = ""
    @AppStorage("nexa.home.order") private var sectionOrder = "history,income,goal,portfolios,positions,activity"
    @AppStorage("nexa.home.hidden") private var hiddenSections = ""
    @State private var customizingHome = false
    @AppStorage("nexa.home.hiddenMetrics") private var hiddenMetrics = ""
    @State private var metricDetail: HomeMetric?

    private struct HomeMetric: Identifiable {
        let title: String
        let value: String
        let explanation: String
        var id: String { title }
    }

    private var homeMetrics: [HomeMetric] {
        func amount(_ value: Double) -> String {
            hasMixedCurrencies ? "Par devise" : value.currency(primaryCurrency)
        }
        let received = transactions.filter { $0.kind == .dividend && $0.date <= .now }
        let receivedCurrencies = Set(received.map(\.currencyCode))
        let receivedValue = receivedCurrencies.sorted().map { currency in
            received.filter { $0.currencyCode == currency }
                .reduce(0.0) { $0 + $1.grossAmount - $1.fees }.currency(currency)
        }.joined(separator: " · ")
        return [
            HomeMetric(title: "Coût des positions", value: amount(portfolios.reduce(0) { $0 + $1.costBasis }), explanation: "Coût des titres encore détenus, calculé avec leur prix de revient. Le capital net investi nécessite un historique des apports, retraits et transferts."),
            HomeMetric(title: "Plus-value latente", value: amount(totalGain), explanation: "Valeur actuelle des positions ouvertes moins leur coût."),
            HomeMetric(title: "Plus-value réalisée", value: realizedSales, explanation: "Résultat des ventes rapprochées des achats enregistrés, au coût moyen et après frais. Les devises restent séparées. Une vente sans coût documenté rend le total indisponible."),
            HomeMetric(title: "Dividendes reçus", value: receivedValue.isEmpty ? "Aucun enregistrement" : receivedValue, explanation: "Dividendes enregistrés, nets des frais saisis, regroupés par devise de transaction."),
            HomeMetric(title: "Dividendes annualisés", value: holdings.isEmpty ? "Indisponible" : amount(estimatedAnnualDividendIncome), explanation: "Montants des douze derniers mois par titre, appliqués aux quantités détenues aujourd’hui."),
            HomeMetric(title: "Rendement actuel", value: holdings.isEmpty || hasMixedCurrencies ? "Indisponible" : (portfolioDividendYieldPercent / 100).formatted(.percent.precision(.fractionLength(2))), explanation: "Dividendes annualisés rapportés à la valeur de marché des positions."),
            HomeMetric(title: "Moyenne mensuelle", value: holdings.isEmpty ? "Indisponible" : amount(estimatedAnnualDividendIncome / 12), explanation: "Estimation annualisée divisée par douze. Les détachements peuvent être répartis de façon irrégulière.")
        ]
    }

    private var realizedSales: String {
        var totals: [String: Double] = [:]
        for portfolio in portfolios {
            let groups = Dictionary(grouping: portfolio.transactions.filter { $0.kind != .dividend && $0.date <= .now }, by: \.symbol)
            for trades in groups.values where trades.contains(where: { $0.kind == .sell }) {
                guard Set(trades.map(\.currencyCode)).count == 1,
                      let currency = trades.first?.currencyCode,
                      trades.allSatisfy({ $0.price > 0 && $0.quantity > 0 })
                else { return "Indisponible · historique incomplet" }
                var quantity = 0.0
                var cost = 0.0
                for trade in trades.sorted(by: { $0.date < $1.date }) {
                    if trade.kind == .buy {
                        quantity += trade.quantity
                        cost += trade.grossAmount + trade.fees
                    } else {
                        guard quantity > 0, trade.quantity <= quantity + 0.00000001 else {
                            return "Indisponible · achats manquants"
                        }
                        let allocated = cost * min(1, trade.quantity / quantity)
                        totals[currency, default: 0] += trade.grossAmount - trade.fees - allocated
                        cost -= allocated
                        quantity = max(0, quantity - trade.quantity)
                    }
                }
            }
        }
        return totals.isEmpty ? "Aucune vente enregistrée" :
            totals.keys.sorted().map { totals[$0, default: 0].currency($0) }.joined(separator: " · ")
    }

    private let sectionNames = [
        "history": "Valorisation", "income": "Dividendes", "goal": "Objectif mensuel",
        "portfolios": "Mes portefeuilles", "positions": "Positions", "activity": "Activité récente",
        "metrics": "Indicateurs financiers"
    ]

    private var orderedSections: [String] {
        let order = sectionOrder.split(separator: ",").map(String.init).filter { sectionNames[$0] != nil }
        return order.contains("metrics") ? order : ["metrics"] + order
    }

    private var portfolios: [Portfolio] {
        let ids = Set(selectedIDs.split(separator: ",").map(String.init))
        let matches = allPortfolios.filter { ids.contains($0.id.uuidString) }
        return matches.isEmpty ? allPortfolios : matches
    }

    private var holdings: [Holding] {
        let ids = Set(portfolios.map(\.id))
        return allHoldings.filter { $0.portfolio.map { ids.contains($0.id) } ?? false }
    }

    private var transactions: [TradeTransaction] {
        let ids = Set(portfolios.map(\.id))
        return allTransactions.filter { $0.portfolio.map { ids.contains($0.id) } ?? false }
    }

    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("refreshOnLaunch") private var refreshOnLaunch = true
    @AppStorage("trading212.environment") private var trading212EnvironmentRawValue = Trading212Environment.demo.rawValue
    @AppStorage("trading212.autoSync") private var trading212AutoSync = true
    @AppStorage("boursobank.autoSync") private var boursoBankAutoSync = true
    @AppStorage("dashboard.positionSort") private var positionSortRawValue = DashboardPositionSort.value.rawValue
    @AppStorage("portfolio.performancePeriod") private var performancePeriodRawValue = PortfolioPerformancePeriod.oneDay.rawValue
    @State private var trading212SyncInProgress = false
    @State private var boursoBankSyncInProgress = false
    @State private var historicalPerformance: PortfolioPerformanceSnapshot?
    @State private var isLoadingPerformance = false
    @State private var editingHolding: Holding?

    private var primaryCurrency: String { portfolios.first?.currencyCode ?? "EUR" }
    private var totalValue: Double { portfolios.reduce(0) { $0 + $1.totalValue } }
    private var totalGain: Double { holdings.reduce(0) { $0 + $1.unrealizedGain } }
    private var selectedPerformancePeriod: PortfolioPerformancePeriod {
        PortfolioPerformancePeriod(rawValue: performancePeriodRawValue) ?? .oneDay
    }

    private var displayedPerformance: PortfolioPerformanceSnapshot? {
        historicalPerformance
    }

    private var estimatedAnnualDividendIncome: Double {
        holdings.reduce(0) { $0 + $1.estimatedAnnualDividendIncome }
    }

    private var portfolioDividendYieldPercent: Double {
        let holdingsValue = holdings.reduce(0) { $0 + $1.marketValueInPortfolioCurrency }
        guard holdingsValue > 0 else { return 0 }
        return estimatedAnnualDividendIncome / holdingsValue * 100
    }

    private var positionSort: DashboardPositionSort {
        DashboardPositionSort(rawValue: positionSortRawValue) ?? .value
    }

    private struct ConsolidatedPosition: Identifiable {
        let id: String
        let lines: [Holding]

        var symbol: String { lines[0].symbol }
        var name: String { lines[0].displayName }
        var quantity: Double { lines.reduce(0) { $0 + $1.quantity } }
        var yield: Double { lines.map(\.dividendYieldPercent).max() ?? 0 }
    }

    private func positionKey(_ holding: Holding) -> String {
        let symbol = holding.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch symbol {
        case "FDJ", "FDJ.PA": return "FDJ.PA"
        default: return symbol
        }
    }

    private var consolidatedPositions: [ConsolidatedPosition] {
        Dictionary(grouping: holdings.filter { $0.quantity > 0 }, by: positionKey)
            .map { ConsolidatedPosition(id: $0.key, lines: $0.value) }
            .sorted { lhs, rhs in
                switch positionSort {
                case .value:
                    let a = lhs.lines.reduce(0.0) { $0 + ($1.portfolio?.currencyCode == primaryCurrency ? $1.marketValueInPortfolioCurrency : 0) }
                    let b = rhs.lines.reduce(0.0) { $0 + ($1.portfolio?.currencyCode == primaryCurrency ? $1.marketValueInPortfolioCurrency : 0) }
                    if a != b { return a > b }
                case .alphabetical:
                    let order = lhs.name.localizedStandardCompare(rhs.name)
                    if order != .orderedSame { return order == .orderedAscending }
                case .dividendYield:
                    if lhs.yield != rhs.yield { return lhs.yield > rhs.yield }
                }
                return lhs.id < rhs.id
            }
    }

    private func consolidatedRow(_ position: ConsolidatedPosition) -> some View {
        let values = Dictionary(grouping: position.lines) { $0.portfolio?.currencyCode ?? $0.currencyCode }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SymbolBadge(symbol: position.symbol)
                VStack(alignment: .leading, spacing: 3) {
                    Text(position.name).font(.subheadline.bold())
                    Text(hideBalances ? position.symbol : "\(position.symbol) · \(position.quantity.formatted(.number.precision(.fractionLength(0...6)))) titres")
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    if hideBalances {
                        Text("••••")
                    } else {
                        ForEach(values.keys.sorted(), id: \.self) { currency in
                            Text((values[currency] ?? []).reduce(0.0) { $0 + $1.marketValueInPortfolioCurrency }.currency(currency))
                        }
                    }
                }
                .font(.subheadline.weight(.semibold).monospacedDigit())
            }
            DisclosureGroup("Détail par portefeuille") {
                ForEach(position.lines) { holding in
                    HStack {
                        Text(holding.portfolio?.name ?? holding.symbol)
                        Spacer()
                        if !hideBalances {
                            Text(holding.quantity.formatted(.number.precision(.fractionLength(0...6))))
                        }
                        Button { editingHolding = holding } label: {
                            Image(systemName: "pencil").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Modifier \(holding.displayName)")
                    }
                    .font(.caption)
                }
            }
            .font(.caption)
        }
    }

    private var marketDataIsStale: Bool {
        let cutoff = Date.now.addingTimeInterval(-15 * 60)
        let dates = holdings.map(\.lastUpdated) + watchlistItems.map(\.lastUpdated)
        guard !dates.isEmpty else { return false }
        return dates.contains { date in
            guard let date else { return true }
            return date < cutoff
        }
    }

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()

            ScrollView {
                LazyVStack(spacing: 18) {
                    scopeMenu
                    heroCard
                    ForEach(orderedSections.filter { !hiddenSections.split(separator: ",").contains(Substring($0)) }, id: \.self) { section in
                        homeSection(section)
                    }
                    Button("Personnaliser mon accueil") { customizingHome = true }
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .refreshable { await refreshQuotes() }
        }
        .navigationTitle("Accueil")
        .sheet(isPresented: $customizingHome) {
            NavigationStack {
                List {
                    ForEach(orderedSections, id: \.self) { section in
                        Toggle(sectionNames[section] ?? section, isOn: Binding(
                            get: { !hiddenSections.split(separator: ",").contains(Substring(section)) },
                            set: { visible in
                                var hidden = Set(hiddenSections.split(separator: ",").map(String.init))
                                if visible { hidden.remove(section) } else { hidden.insert(section) }
                                hiddenSections = hidden.sorted().joined(separator: ",")
                            }
                        ))
                    }
                    .onMove { from, to in
                        var order = orderedSections
                        order.move(fromOffsets: from, toOffset: to)
                        sectionOrder = order.joined(separator: ",")
                    }
                    Section("Indicateurs financiers") {
                        ForEach(homeMetrics) { metric in
                            Toggle(metric.title, isOn: Binding(
                                get: { !hiddenMetrics.split(separator: "|").contains(Substring(metric.id)) },
                                set: { visible in
                                    var hidden = Set(hiddenMetrics.split(separator: "|").map(String.init))
                                    if visible { hidden.remove(metric.id) } else { hidden.insert(metric.id) }
                                    hiddenMetrics = hidden.sorted().joined(separator: "|")
                                }
                            ))
                        }
                    }
                    Button("Restaurer la disposition par défaut") {
                        sectionOrder = "history,income,goal,portfolios,positions,activity"
                        hiddenSections = ""
                        hiddenMetrics = ""
                    }
                }
                .navigationTitle("Personnaliser")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Fermer") { customizingHome = false } }
                    ToolbarItem(placement: .primaryAction) { EditButton() }
                }
            }
        }
        .sheet(item: $metricDetail) { metric in
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    if !hideBalances { Text(metric.value).font(.title2.bold().monospacedDigit()) }
                    Text(metric.explanation)
                }
                .padding()
                .navigationTitle(metric.title)
                .toolbar { Button("Fermer") { metricDetail = nil } }
            }
        }
        .sheet(isPresented: $searching, onDismiss: {
            detailResult = searchResult
            searchResult = nil
        }) {
            SecuritySearchView { result in searchResult = result }
        }
        .navigationDestination(item: $detailResult) { result in
            SearchQuoteDetail(result: result)
        }
        .alert("Objectif mensuel en \(primaryCurrency)", isPresented: $editingGoal) {
            TextField("Montant", text: $goalInput).keyboardType(.decimalPad)
            Button("Enregistrer") {
                if let value = Double(goalInput.replacingOccurrences(of: ",", with: ".")), value.isFinite, value >= 0 {
                    monthlyGoal = value
                }
            }
            Button("Annuler", role: .cancel) {}
        }
        .task {
            await synchronizeTrading212IfNeeded()
            await synchronizeBoursoBankIfNeeded()
            if refreshOnLaunch, marketDataIsStale {
                await refreshQuotes()
            }
        }
        .task(id: performanceTaskID) {
            await loadSelectedPerformance()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await synchronizeTrading212IfNeeded()
                await synchronizeBoursoBankIfNeeded()
                if refreshOnLaunch, marketDataIsStale {
                    await refreshQuotes()
                }
                await loadSelectedPerformance()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { searching = true } label: { Label("Rechercher un titre", systemImage: "magnifyingglass") }
            }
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
                .accessibilityLabel("Actualiser les cours")
            }
        }
        .sheet(item: $editingHolding) { holding in
            HoldingEditor(holding: holding)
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

    @ViewBuilder
    private func homeSection(_ section: String) -> some View {
        switch section {
        case "history": valuationCard
        case "income": dividendIncomeCard
        case "metrics": metricsGrid
        case "goal": goalCard
        case "portfolios": portfolioList
        case "positions": positionsCard
        case "activity": recentActivityCard
        default: EmptyView()
        }
    }

    private var metricsGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Indicateurs financiers").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                ForEach(homeMetrics.filter { !hiddenMetrics.split(separator: "|").contains(Substring($0.id)) }) { metric in
                    Button { metricDetail = metric } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(metric.title).font(.caption).foregroundStyle(AppTheme.secondaryText)
                            Text(hideBalances ? "••••" : metric.value).font(.headline.monospacedDigit())
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .appCard()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var scopeMenu: some View {
        Menu {
            Button("Tous les portefeuilles") { selectedIDs = "" }
            Section("Un portefeuille") {
                ForEach(allPortfolios) { portfolio in
                    Button(portfolio.name) { selectedIDs = portfolio.id.uuidString }
                }
            }
            Section("Sélection personnalisée") {
                ForEach(allPortfolios) { portfolio in
                    let id = portfolio.id.uuidString
                    Toggle(portfolio.name, isOn: Binding(
                        get: { selectedIDs.split(separator: ",").contains(Substring(id)) },
                        set: { included in
                            var ids = Set(selectedIDs.split(separator: ",").map(String.init))
                            if included { ids.insert(id) } else { ids.remove(id) }
                            selectedIDs = ids.sorted().joined(separator: ",")
                        }
                    ))
                }
            }
        } label: {
            Label(selectedIDs.isEmpty ? "Tous les portefeuilles" : "\(portfolios.count) portefeuille(s)", systemImage: "line.3.horizontal.decrease")
                .frame(minHeight: 44)
        }
    }

    @MainActor
    private func synchronizeBoursoBankIfNeeded() async {
        guard boursoBankAutoSync, !boursoBankSyncInProgress,
              let storedSession = try? BoursoBankSessionKeychain.load(),
              let accountID = UserDefaults.standard.string(forKey: "boursobank.accountID"),
              !accountID.isEmpty
        else { return }

        let defaults = UserDefaults.standard
        let portfolioKey = "boursobank.portfolioID.\(accountID)"
        let lastSyncKey = "boursobank.lastSyncTimestamp.\(accountID)"
        let lastSyncTimestamp = defaults.double(forKey: lastSyncKey)
        guard Date.now.timeIntervalSince1970 - lastSyncTimestamp >= 15 * 60,
              let portfolioID = defaults.string(forKey: portfolioKey),
              let portfolio = allPortfolios.first(where: { $0.id.uuidString == portfolioID })
        else { return }
        guard await BoursoBankSyncGate.shared.acquire() else { return }

        boursoBankSyncInProgress = true
        defer { boursoBankSyncInProgress = false }
        do {
            let client = BoursoBankClient(storedSession: storedSession)
            let accounts = try await client.tradingAccounts()
            guard let account = accounts.first(where: { $0.id == accountID }) else {
                throw BoursoBankError.noTradingAccount
            }
            let snapshot = try await client.snapshot(for: account)
            _ = try await BoursoBankImporter.synchronize(
                snapshot: snapshot,
                client: client,
                into: portfolio,
                context: modelContext
            )
            defaults.set(Date.now.timeIntervalSince1970, forKey: lastSyncKey)
            await BoursoBankSyncGate.shared.release()
        } catch {
            await BoursoBankSyncGate.shared.release()
            // La connexion manuelle dans Réglages expliquera une session expirée ou un changement du site.
        }
    }

    @MainActor
    private func synchronizeTrading212IfNeeded() async {
        guard trading212AutoSync, !trading212SyncInProgress,
              let environment = Trading212Environment(rawValue: trading212EnvironmentRawValue),
              let credentials = try? Trading212Keychain.load(for: environment)
        else { return }

        let defaults = UserDefaults.standard
        let portfolioKey = "trading212.portfolioID.\(environment.rawValue)"
        let lastSyncKey = "trading212.lastSyncTimestamp.\(environment.rawValue)"
        let lastSyncTimestamp = defaults.double(forKey: lastSyncKey)
        guard Date.now.timeIntervalSince1970 - lastSyncTimestamp >= 15 * 60,
              let portfolioID = defaults.string(forKey: portfolioKey),
              let portfolio = allPortfolios.first(where: { $0.id.uuidString == portfolioID })
        else { return }
        guard await Trading212SyncGate.shared.acquire() else { return }

        trading212SyncInProgress = true
        defer { trading212SyncInProgress = false }
        do {
            let lastSyncDate = lastSyncTimestamp > 0
                ? Date(timeIntervalSince1970: lastSyncTimestamp)
                : nil
            let snapshot = try await Trading212Client(
                environment: environment,
                credentials: credentials
            ).snapshot(since: lastSyncDate)
            _ = try await Trading212Importer.synchronize(
                snapshot: snapshot,
                environment: environment,
                into: portfolio,
                context: modelContext
            )
            defaults.set(Date.now.timeIntervalSince1970, forKey: lastSyncKey)
            await Trading212SyncGate.shared.release()
        } catch {
            await Trading212SyncGate.shared.release()
            // Une synchronisation manuelle dans Réglages affichera le détail de l’erreur.
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Nexa · Valeur totale", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.secondaryText)
                Spacer()
                performanceSelection
            }

            Text(hideBalances ? "••••••" : (hasMixedCurrencies ? "Plusieurs devises" : totalValue.currency(primaryCurrency)))
                .font(AppTheme.financialTitle)
                .contentTransition(.numericText())

            if !hideBalances {
            HStack(spacing: 24) {
                if let displayedPerformance {
                    metric(
                        title: selectedPerformancePeriod.metricTitle,
                        value: displayedPerformance.amount,
                        color: displayedPerformance.amount >= 0 ? AppTheme.positive : AppTheme.negative
                    )
                } else {
                    unavailablePerformanceMetric
                }
                if !hasMixedCurrencies {
                    metric(title: "Gain/perte latente", value: totalGain, color: totalGain >= 0 ? AppTheme.positive : AppTheme.negative)
                }
            }
            }
            if let date = holdings.compactMap(\.lastUpdated).max() {
                Text("Dernier cours actualisé · \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }
        .padding(20)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AppTheme.heroStart, AppTheme.card],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(AppTheme.accent.opacity(0.14))
                        .frame(width: 170, height: 170)
                        .blur(radius: 10)
                        .offset(x: 55, y: -65)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(AppTheme.accent.opacity(0.18), lineWidth: 1)
        }
    }

    private func metric(title: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(AppTheme.secondaryText)
            Text(hideBalances ? "••••" : value.currency(primaryCurrency))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(color)
        }
    }

    private var performanceSelection: some View {
        HStack(spacing: 6) {
            if isLoadingPerformance {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 62)
            } else if let displayedPerformance {
                ChangeBadge(value: displayedPerformance.percent)
            } else {
                Text("—")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.secondaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(AppTheme.secondaryText.opacity(0.09), in: Capsule())
            }
            PerformancePeriodMenu(selection: $performancePeriodRawValue)
        }
    }

    private var unavailablePerformanceMetric: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(selectedPerformancePeriod.metricTitle)
                .font(.caption)
                .foregroundStyle(AppTheme.secondaryText)
            Text(isLoadingPerformance ? "Calcul…" : "Indisponible")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(AppTheme.secondaryText)
            if !isLoadingPerformance && selectedPerformancePeriod == .oneDay {
                Text("Le calcul exige un cours de référence et un taux de change pour toutes les positions concernées.")
                    .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            }
        }
    }

    private var allocationCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Répartition")
                .font(.headline)

            HStack(spacing: 20) {
                Chart(holdings.prefix(8)) { holding in
                    SectorMark(
                        angle: .value("Valeur", holding.marketValueInPortfolioCurrency),
                        innerRadius: .ratio(0.68),
                        angularInset: 2
                    )
                    .cornerRadius(4)
                    .foregroundStyle(by: .value("Action", holding.displayName))
                }
                .chartLegend(.hidden)
                .frame(width: 126, height: 126)

                VStack(spacing: 10) {
                    ForEach(Array(holdings.sorted { $0.marketValue > $1.marketValue }.prefix(4).enumerated()), id: \.element.id) { index, holding in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(AppTheme.allocationColors[index % AppTheme.allocationColors.count])
                                .frame(width: 8, height: 8)
                            Text(holding.displayName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(totalValue > 0 ? holding.marketValueInPortfolioCurrency / totalValue : 0, format: .percent.precision(.fractionLength(1)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.secondaryText)
                        }
                    }
                }
            }
        }
        .appCard()
    }

    private var positionsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Principales positions")
                        .font(.headline)
                    Text("\(min(5, consolidatedPositions.count)) sur \(consolidatedPositions.count) titres")
                        .font(.caption)
                        .foregroundStyle(AppTheme.secondaryText)
                }
                Spacer()
                Picker("Trier les positions", selection: $positionSortRawValue) {
                    ForEach(DashboardPositionSort.allCases) { sort in
                        Text(sort.title).tag(sort.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(AppTheme.accent)
            }

            ForEach(consolidatedPositions.prefix(5)) { position in
                consolidatedRow(position)
            }
            NavigationLink {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(consolidatedPositions) { position in
                            consolidatedRow(position).appCard()
                        }
                    }
                    .padding(AppTheme.spacing)
                }
                .background(AppTheme.background)
                .navigationTitle("Toutes les positions")
            } label: {
                Label("Voir toutes les positions", systemImage: "list.bullet")
                    .frame(minHeight: 44)
            }
        }
        .appCard()
    }

    private var dividendIncomeCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Revenus de dividendes", systemImage: "banknote.fill")
                    .font(.headline)
                Spacer()
                DividendBadge(yieldPercent: portfolioDividendYieldPercent)
            }

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Estimation annuelle")
                        .font(.caption)
                        .foregroundStyle(AppTheme.secondaryText)
                    Text(hideBalances ? "••••" : (hasMixedCurrencies ? "Par portefeuille" : estimatedAnnualDividendIncome.currency(primaryCurrency)))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.positive)
                }
                Spacer()
                Text("12 derniers mois")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.secondaryText)
            }

            let dividendHoldings = holdings
                .filter { $0.dividendYieldPercent > 0 }
                .sorted { $0.estimatedAnnualDividendIncome > $1.estimatedAnnualDividendIncome }

            if dividendHoldings.isEmpty {
                Text("Aucun dividende détecté dans tes positions.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.secondaryText)
            } else {
                ForEach(dividendHoldings.prefix(3)) { holding in
                    HStack {
                        Text(holding.displayName)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                        Text(holding.dividendYieldPercent / 100, format: .percent.precision(.fractionLength(2)))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                        Spacer()
                        Text(hideBalances ? "••••" : holding.estimatedAnnualDividendIncome.currency(holding.portfolio?.currencyCode ?? primaryCurrency))
                            .font(.subheadline.monospacedDigit())
                    }
                }
            }
            Button("Voir tous les dividendes") { openTab(.dividends) }
                .frame(minHeight: 44)
        }
        .appCard()
    }

    private var recentActivityCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Activité récente")
                .font(.headline)

            if transactions.isEmpty {
                Text("Aucune transaction enregistrée.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.secondaryText)
                    .padding(.vertical, 10)
            } else {
                ForEach(transactions.prefix(3)) { transaction in
                    HStack(spacing: 12) {
                        Image(systemName: transaction.kind.systemImage)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 36, height: 36)
                            .background(AppTheme.accent.opacity(0.1), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(transaction.kind.title) · \(displayName(for: transaction))")
                                .font(.subheadline.weight(.semibold))
                            Text(transaction.date, format: .dateTime.day().month(.abbreviated).year())
                                .font(.caption)
                                .foregroundStyle(AppTheme.secondaryText)
                        }
                        Spacer()
                        Text(hideBalances ? "••••" : transaction.grossAmount.currency(transaction.currencyCode))
                            .font(.subheadline.monospacedDigit())
                    }
                }
            }
        }
        .appCard()
    }

    private var hasMixedCurrencies: Bool {
        Set(portfolios.map(\.currencyCode)).count > 1
    }

    private var portfolioList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mes portefeuilles").font(.headline)
            ForEach(portfolios) { portfolio in
                NavigationLink {
                    PortfolioView(initialPortfolioID: portfolio.id)
                } label: {
                    LabeledContent {
                        Text(hideBalances ? "••••" : portfolio.totalValue.currency(portfolio.currencyCode))
                            .monospacedDigit()
                    } label: {
                        Label(portfolio.name, systemImage: "briefcase")
                        Text("\(portfolio.holdings.count) positions")
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        .appCard()
    }

    private var goalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Objectif de dividendes mensuels", systemImage: "target").font(.headline)
            if monthlyGoal > 0 && !hideBalances && !hasMixedCurrencies {
                let monthly = max(0, estimatedAnnualDividendIncome / 12)
                Text("\(monthly.currency(primaryCurrency)) / \(monthlyGoal.currency(primaryCurrency))")
                    .monospacedDigit()
                ProgressView(value: min(monthly, monthlyGoal), total: monthlyGoal)
                Text("Reste \(max(0, monthlyGoal - monthly).currency(primaryCurrency)) par mois")
                    .font(.caption)
            }
            Button(monthlyGoal > 0 ? "Modifier l’objectif" : "Définir un objectif") {
                goalInput = monthlyGoal > 0 && !hideBalances ? String(monthlyGoal) : ""
                editingGoal = true
            }
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private func refreshQuotes() async {
        await marketData.refresh(holdings: allHoldings, watchlistItems: watchlistItems, context: modelContext)
        recordValuation()
        await loadSelectedPerformance()
    }

    private func recordValuation() {
        guard marketData.errorMessage == nil else { return }
        let now = Date.now
        let previous = valuations
        let groups = Dictionary(grouping: portfolios, by: \.currencyCode)
        let samples = groups.compactMap { currency, group -> Valuation? in
            let positions = group.flatMap(\.holdings).filter { $0.quantity > 0 }
            guard positions.allSatisfy({ holding in
                holding.currentPrice > 0 && (holding.lastUpdated.map { now.timeIntervalSince($0) < 4 * 86_400 } ?? false)
            }) else { return nil }
            let scope = ([currency] + group.map { $0.id.uuidString }.sorted()).joined(separator: "/")
            if let latest = previous.last(where: { $0.scope == scope }), now.timeIntervalSince(latest.date) < 900 { return nil }
            let value = group.reduce(0.0) { $0 + $1.totalValue }
            return value.isFinite ? Valuation(date: now, amount: value, scope: scope) : nil
        }
        guard !samples.isEmpty else { return }
        if let encoded = try? JSONEncoder().encode(Array((previous + samples).suffix(20_000))) {
            valuationData = encoded
        }
    }

    private var valuationCard: some View {
        let days = ["1J": 1, "1S": 7, "1M": 30, "3M": 90, "6M": 180, "1A": 365]
        let cutoff = historyRange == "YTD"
            ? Calendar.current.dateInterval(of: .year, for: .now)?.start ?? .distantPast
            : days[historyRange].map { Date.now.addingTimeInterval(-Double($0) * 86_400) } ?? .distantPast
        let points = valuations.filter { $0.scope == valuationScope && $0.date >= cutoff }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Historique de valorisation").font(.headline)
            if hideBalances {
                Label("Montants masqués", systemImage: "eye.slash")
                    .foregroundStyle(AppTheme.secondaryText)
            } else if points.count < 2 || hasMixedCurrencies {
                Text(hasMixedCurrencies
                     ? "La courbe consolidée nécessite une devise commune."
                     : "Nexa enregistre la valeur lors des prochaines actualisations. La courbe apparaîtra dès que deux relevés seront disponibles sur cette période.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.secondaryText)
            } else {
                let selected = historySelection.flatMap { date in
                    points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                }
                if let selected {
                    LabeledContent(selected.date.formatted(date: .abbreviated, time: .shortened), value: selected.amount.currency(primaryCurrency))
                        .font(.caption.monospacedDigit())
                }
                Chart {
                    ForEach(points) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Valeur", point.amount))
                            .foregroundStyle(AppTheme.accent)
                    }
                    if let selected {
                        RuleMark(x: .value("Date sélectionnée", selected.date))
                            .foregroundStyle(AppTheme.secondaryText)
                    }
                }
                .chartXSelection(value: $historySelection)
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 180)
            }
            Picker("Période de valorisation", selection: $historyRange) {
                ForEach(["1J", "1S", "1M", "3M", "6M", "1A", "YTD", "Max"], id: \.self) { Text($0) }
            }
            .pickerStyle(.menu)
            .onChange(of: historyRange) { historySelection = nil }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private func positionSubtitle(for holding: Holding) -> String {
        let portfolioName = holding.portfolio?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return portfolioName.isEmpty ? holding.symbol : "\(holding.symbol) · \(portfolioName)"
    }

    private func displayName(for transaction: TradeTransaction) -> String {
        holdings.first {
            $0.symbol == transaction.symbol && $0.portfolio?.id == transaction.portfolio?.id
        }?.displayName ?? transaction.displayName
    }

    @MainActor
    private func loadSelectedPerformance() async {
        isLoadingPerformance = true
        defer { isLoadingPerformance = false }
        let requestID = performanceTaskID
        let result = await marketData.performance(
            portfolios: portfolios,
            since: selectedPerformancePeriod.startDate
        )
        guard !Task.isCancelled, requestID == performanceTaskID else { return }
        historicalPerformance = result
    }

    private var performanceTaskID: String {
        let positionSignature = holdings.reduce(0) {
            $0 + $1.currentPrice + $1.quantity + $1.purchasePrice
        }
        return "\(valuationScope)-\(performancePeriodRawValue)-\(transactions.count)-\(positionSignature)"
    }
}

private struct SearchQuoteDetail: View {
    let result: SymbolSearchResult
    @EnvironmentObject private var marketData: MarketDataStore
    @State private var quote: MarketQuote?
    @State private var failed = false

    var body: some View {
        Group {
            if let quote {
                SecurityDetailView(symbol: result.symbol, displayName: result.displayName,
                    currentPrice: quote.price, previousClose: quote.previousClose, currencyCode: quote.currencyCode,
                    annualDividendPerShare: quote.annualDividendPerShare, dividendYieldPercent: quote.dividendYieldPercent,
                    lastDividendPerShare: quote.lastDividendPerShare, lastDividendDate: quote.lastDividendDate,
                    nextDividendDate: quote.nextDividendDate, nextDividendDateIsEstimated: quote.nextDividendDateIsEstimated,
                    dividendPaymentsLastTwelveMonths: quote.dividendPaymentsLastTwelveMonths)
            } else if failed {
                ContentUnavailableView("Cours indisponible", systemImage: "chart.line.uptrend.xyaxis")
            } else {
                ProgressView("Chargement du cours…")
            }
        }
        .task {
            do { quote = try await marketData.quote(for: result.symbol) }
            catch { failed = true }
        }
    }
}
