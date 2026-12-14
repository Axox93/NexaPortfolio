import SwiftUI
import SwiftData
import Charts
import UIKit
import UniformTypeIdentifiers

enum NexaTab: Hashable {
    case home, portfolios, dividends, analytics, more
}

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Portfolio.createdAt) private var portfolios: [Portfolio]
    @Query(sort: \Watchlist.createdAt) private var watchlists: [Watchlist]
    @State private var tab: NexaTab = .home
    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                DashboardView(openTab: { tab = $0 })
            }
            .tabItem { Label("Accueil", systemImage: "house.fill") }
            .tag(NexaTab.home)

            NavigationStack {
                PortfolioView()
            }
            .tabItem { Label("Portefeuilles", systemImage: "briefcase.fill") }
            .tag(NexaTab.portfolios)

            NavigationStack {
                DividendsView()
            }
            .tabItem { Label("Dividendes", systemImage: "banknote.fill") }
            .tag(NexaTab.dividends)

            NavigationStack {
                PortfolioAnalyticsView()
            }
            .tabItem { Label("Analyses", systemImage: "chart.bar.xaxis") }
            .tag(NexaTab.analytics)

            NavigationStack {
                List {
                    Section("Gestion") {
                        NavigationLink { WatchlistsView() } label: { Label("Listes de surveillance", systemImage: "star") }
                    }
                    Section("Application") {
                        NavigationLink { SettingsView() } label: { Label("Réglages et sauvegardes", systemImage: "gearshape") }
                    }
                }
                .navigationTitle("Plus")
            }
            .tabItem { Label("Plus", systemImage: "ellipsis") }
            .tag(NexaTab.more)
        }
        .tint(AppTheme.accent)
        .task { createInitialDataIfNeeded() }
    }

    private func createInitialDataIfNeeded() {
        if portfolios.isEmpty {
            modelContext.insert(Portfolio(name: "Principal", currencyCode: "EUR"))
        }
        if watchlists.isEmpty {
            modelContext.insert(Watchlist(name: "À surveiller"))
        }
        try? modelContext.save()
    }
}

private struct PortfolioAnalyticsView: View {
    @Query(sort: \Portfolio.createdAt) private var allPortfolios: [Portfolio]
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("nexa.home.portfolios") private var globalScope = ""
    @AppStorage("nexa.analysis.expert") private var expert = false
    @State private var singlePortfolio: UUID?
    @State private var capitalShock = 20
    @State private var incomeShock = 20

    private var portfolios: [Portfolio] {
        if let single = allPortfolios.first(where: { $0.id == singlePortfolio }) { return [single] }
        let ids = Set(globalScope.split(separator: ",").map(String.init))
        let selected = allPortfolios.filter { ids.contains($0.id.uuidString) }
        return selected.isEmpty ? allPortfolios : selected
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppTheme.spacing) {
                Picker("Portefeuilles analysés", selection: $singlePortfolio) {
                    Text("Sélection de l’accueil").tag(UUID?.none)
                    ForEach(allPortfolios) { portfolio in
                        Text(portfolio.name).tag(Optional(portfolio.id))
                    }
                }
                .frame(minHeight: 44)
                Picker("Niveau d’analyse", selection: $expert) {
                    Text("Essentiel").tag(false)
                    Text("Expert").tag(true)
                }
                .pickerStyle(.segmented)
                if let date = portfolios.flatMap(\.holdings).compactMap(\.lastUpdated).max() {
                    Text("Dernier cours actualisé · \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
                if hideBalances {
                    Label("Données financières masquées", systemImage: "eye.slash").appCard()
                } else {
                    NavigationLink { VirtualPortfoliosView() } label: {
                        Label("Portefeuilles virtuels", systemImage: "flask")
                            .frame(minHeight: 44).appCard()
                    }
                    NavigationLink {
                        AnalysisReportView(portfolios: portfolios)
                    } label: {
                        Label("Rapport d’analyse PDF ou CSV", systemImage: "doc.text")
                            .frame(minHeight: 44).appCard()
                    }
                    NavigationLink {
                        HistoricalComparisonView()
                    } label: {
                        Label("Comparaison historique sur séries", systemImage: "chart.xyaxis.line")
                            .frame(minHeight: 44).appCard()
                    }
                    NavigationLink {
                        AllocationTargetView(portfolios: portfolios)
                    } label: {
                        Label("Allocation cible par portefeuille", systemImage: "target")
                            .frame(minHeight: 44).appCard()
                    }
                    NavigationLink {
                        LocalScreenerView(holdings: portfolios.flatMap(\.holdings))
                    } label: {
                        Label("Screener des titres détenus et suivis", systemImage: "magnifyingglass")
                            .frame(minHeight: 44).appCard()
                    }
                    NavigationLink {
                        ETFOverlapView()
                    } label: {
                        Label("Chevauchement des ETF", systemImage: "square.on.square")
                            .frame(minHeight: 44).appCard()
                    }
                    NavigationLink {
                        riskDetail
                    } label: {
                        Label("Risques et scénarios", systemImage: "shield")
                            .frame(minHeight: 44).appCard()
                    }
                    NavigationLink {
                        feesDetail
                    } label: {
                        Label("Frais enregistrés", systemImage: "receipt")
                            .frame(minHeight: 44).appCard()
                    }
                    if expert {
                        NavigationLink {
                            DatedPerformanceView()
                        } label: {
                            Label("Calculer TWR et XIRR avec mes relevés", systemImage: "chart.line.uptrend.xyaxis")
                                .frame(minHeight: 44).appCard()
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Performance pondérée", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
                            LabeledContent("TWR", value: "Indisponible")
                            LabeledContent("XIRR", value: "Indisponible")
                            Text("Ces calculs nécessitent les apports et retraits datés. Le TWR requiert aussi les valorisations avant et après les flux.")
                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        }
                        .appCard()
                    }
                    if portfolios.allSatisfy({ $0.holdingsValue <= 0 }) {
                        Text("Ajoute une position pour afficher sa répartition.").appCard()
                    }
                    ForEach(Array(Set(portfolios.map(\.currencyCode))).sorted(), id: \.self) { currency in
                        allocation(currency)
                    }
                }
            }
            .padding(AppTheme.spacing)
        }
        .background(AppTheme.background)
        .navigationTitle("Analyses")
    }

    private var riskDetail: some View {
        let positions = portfolios.flatMap(\.holdings).filter { $0.quantity > 0 }
        let groups = Dictionary(grouping: positions) { $0.portfolio?.currencyCode ?? $0.currencyCode }
        return List {
            if hideBalances {
                Label("Montants masqués", systemImage: "eye.slash")
            } else if groups.isEmpty {
                Text("Aucune position ouverte dans la sélection.")
            } else {
                Section("Hypothèses de baisse") {
                    Picker("Valeur des actifs", selection: $capitalShock) {
                        ForEach([0, 10, 20, 30, 50], id: \.self) { Text("−\($0) %").tag($0) }
                    }
                    Picker("Dividendes annualisés", selection: $incomeShock) {
                        ForEach([0, 10, 20, 30, 50], id: \.self) { Text("−\($0) %").tag($0) }
                    }
                    Text("Ces chocs indépendants s’appliquent aux actifs détenus, hors liquidités. Ils illustrent une hypothèse sans estimer sa probabilité.")
                        .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                }
                ForEach(groups.keys.sorted(), id: \.self) { currency in
                    let rows = groups[currency] ?? []
                    let exposureBySymbol = Dictionary(grouping: rows) { row in
                        let ticker = row.symbol.uppercased()
                        return ticker == "FDJ" ? "FDJ.PA" : ticker
                    }.values.map { $0.reduce(0.0) { $0 + $1.marketValueInPortfolioCurrency } }
                    let exposure = exposureBySymbol.reduce(0, +)
                    let income = rows.reduce(0.0) { $0 + $1.estimatedAnnualDividendIncome }
                    Section("Impact simulé · \(currency)") {
                        if let loss = PortfolioPerformanceEngine.shockImpact(exposure: exposure, decline: Double(capitalShock) / 100), exposure > 0 {
                            LabeledContent("Variation des actifs", value: loss.currency(currency))
                            LabeledContent("Actifs après baisse", value: (exposure + loss).currency(currency))
                        } else {
                            LabeledContent("Valeur des actifs", value: "Indisponible")
                        }
                        if let loss = PortfolioPerformanceEngine.shockImpact(exposure: income, decline: Double(incomeShock) / 100), income > 0 {
                            LabeledContent("Revenu annuel après baisse", value: (income + loss).currency(currency))
                            LabeledContent("Revenu mensuel après baisse", value: ((income + loss) / 12).currency(currency))
                        } else {
                            LabeledContent("Revenus annualisés", value: "Aucune estimation")
                        }
                    }
                    Section("Concentration directe · \(currency)") {
                        ForEach([1, 3, 5, 10], id: \.self) { count in
                            let share = PortfolioPerformanceEngine.concentration(exposureBySymbol, top: count)
                            LabeledContent("Top \(count)", value: share?.formatted(.percent.precision(.fractionLength(1))) ?? "Indisponible")
                        }
                    }
                }
                Section("Historique requis") {
                    Text("La volatilité, le drawdown et le Sharpe du portefeuille nécessitent une série de rendements neutralisant les apports et retraits.")
                        .font(.footnote)
                }
            }
        }
        .monospacedDigit()
        .navigationTitle("Risques et scénarios")
    }

    private var feesDetail: some View {
        let transactions = portfolios.flatMap(\.transactions).filter { $0.fees != 0 }
        let currencies = Dictionary(grouping: transactions, by: \.currencyCode)
        return List {
            if hideBalances {
                Label("Montants masqués", systemImage: "eye.slash")
            } else if currencies.isEmpty {
                Text("Aucun frais saisi ou importé dans ce périmètre.")
            } else {
                ForEach(currencies.keys.sorted(), id: \.self) { currency in
                    let rows = currencies[currency] ?? []
                    let total = rows.reduce(0.0) { $0 + $1.fees }
                    let years = Dictionary(grouping: rows) { Calendar.current.component(.year, from: $0.date) }
                    Section(currency) {
                        LabeledContent("Total enregistré", value: total.currency(currency))
                        ForEach(years.keys.sorted(by: >), id: \.self) { year in
                            LabeledContent(String(year), value: (years[year] ?? []).reduce(0.0) { $0 + $1.fees }.currency(currency))
                        }
                    }
                }
                Text("Les relevés ne détaillent pas toujours la nature des frais et retenues. Les frais internes des ETF ne figurent pas dans ces totaux.")
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        }
        .monospacedDigit()
        .navigationTitle("Frais enregistrés")
    }

    private func allocation(_ currency: String) -> some View {
        let group = portfolios.filter { $0.currencyCode == currency && $0.holdingsValue > 0 }
        let positions = group.flatMap(\.holdings).filter { $0.marketValueInPortfolioCurrency > 0 }
        let total = positions.reduce(0.0) { $0 + $1.marketValueInPortfolioCurrency }
        let largest = positions.map(\.marketValueInPortfolioCurrency).sorted(by: >)
        let topFive = largest.prefix(5).reduce(0, +)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Répartition · \(currency)").font(.headline)
            if total > 0 {
                Chart(group) { portfolio in
                    SectorMark(angle: .value("Valeur", portfolio.holdingsValue), innerRadius: .ratio(0.68), angularInset: 2)
                        .foregroundStyle(by: .value("Portefeuille", portfolio.id.uuidString))
                }
                .chartLegend(.hidden)
                .frame(height: 160)
                ForEach(group) { portfolio in
                    LabeledContent(portfolio.name, value: (portfolio.holdingsValue / total).formatted(.percent.precision(.fractionLength(1))))
                }
                Divider()
                LabeledContent("Poids des 5 principales positions", value: (topFive / total).formatted(.percent.precision(.fractionLength(1))))
                ForEach(Array(Set(positions.map(\.currencyCode))).sorted(), id: \.self) { assetCurrency in
                    let value = positions.filter { $0.currencyCode == assetCurrency }.reduce(0.0) { $0 + $1.marketValueInPortfolioCurrency }
                    LabeledContent("Exposition · \(assetCurrency)", value: (value / total).formatted(.percent.precision(.fractionLength(1))))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }
}

private struct AnalysisReportView: View {
    let portfolios: [Portfolio]
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var includeTransactions = false
    @State private var start = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
    @State private var end = Date.now
    @State private var exporting = false
    @State private var document: ReportDocument?
    @State private var format: UTType = .pdf
    @State private var exportError = false

    var body: some View {
        Form {
            if hideBalances {
                Label("Export masqué par le mode confidentialité", systemImage: "eye.slash")
            } else {
                Section("Période des transactions") {
                    DatePicker("Début", selection: $start, displayedComponents: .date)
                    DatePicker("Fin", selection: $end, displayedComponents: .date)
                    Toggle("Inclure le détail des transactions", isOn: $includeTransactions)
                    Text("Les valorisations correspondent aux dernières données disponibles. La période filtre les dividendes, les frais et les transactions.")
                        .font(.footnote)
                }
                Section("Exporter") {
                    Button("Enregistrer le PDF", systemImage: "doc.richtext") { prepare(.pdf) }
                    Button("Enregistrer le CSV", systemImage: "tablecells") { prepare(.commaSeparatedText) }
                }
                .disabled(portfolios.isEmpty || Calendar.current.startOfDay(for: start) > Calendar.current.startOfDay(for: end))
            }
        }
        .navigationTitle("Rapport d’analyse")
        .fileExporter(isPresented: $exporting, document: document, contentType: format, defaultFilename: "Nexa-Rapport-Analyse") { result in
            document = nil
            if case .failure = result { exportError = true }
        }
        .onChange(of: hideBalances) {
            if hideBalances { exporting = false; document = nil }
        }
        .alert("Le rapport n’a pas pu être enregistré", isPresented: $exportError) {
            Button("OK", role: .cancel) {}
        }
    }

    private func prepare(_ type: UTType) {
        guard !hideBalances else { return }
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: start)
        guard let limit = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)),
              first < limit else { return }
        var records = [["Section", "Portefeuille", "Indicateur", "Devise", "Valeur"]]
        records.append(["Période", "", "Du", "", first.formatted(date: .numeric, time: .omitted)])
        records.append(["Période", "", "Au", "", end.formatted(date: .numeric, time: .omitted)])
        for portfolio in portfolios {
            let transactions = portfolio.transactions.filter { $0.date >= first && $0.date < limit }
            let currency = portfolio.currencyCode
            records += [
                ["Situation", portfolio.name, "Valeur disponible", currency, String(portfolio.totalValue)],
                ["Situation", portfolio.name, "Prix de revient des positions ouvertes", currency, String(portfolio.costBasis)],
                ["Situation", portfolio.name, "Plus-value latente", currency, String(portfolio.unrealizedGain)],
                ["Situation", portfolio.name, "Liquidités", currency, String(portfolio.cashBalance)]
            ]
            let holdings = portfolio.holdings.filter { $0.quantity > 0 }
            let exposures = Dictionary(grouping: holdings, by: \.symbol).values.map {
                $0.reduce(0.0) { $0 + $1.marketValueInPortfolioCurrency }
            }
            if let top = PortfolioPerformanceEngine.concentration(exposures, top: 5) {
                records.append(["Diversification", portfolio.name, "Poids des cinq principaux titres (%)", "", String(top * 100)])
            }
            if let date = holdings.compactMap(\.lastUpdated).max() {
                records.append(["Sources", portfolio.name, "Dernier cours actualisé", "", date.formatted(date: .numeric, time: .shortened)])
            }
            let groups = Dictionary(grouping: transactions, by: \.currencyCode)
            for code in groups.keys.sorted() {
                let rows = groups[code] ?? []
                let dividends = rows.filter { $0.kind == .dividend }
                if !dividends.isEmpty {
                    records.append(["Dividendes", portfolio.name, "Montants enregistrés", code, String(dividends.reduce(0.0) { $0 + $1.grossAmount })])
                }
                records.append(["Frais", portfolio.name, "Frais enregistrés, nature selon la source", code, String(rows.reduce(0.0) { $0 + $1.fees })])
            }
            if includeTransactions {
                for transaction in transactions.sorted(by: { $0.date < $1.date }) {
                    let date = transaction.date.formatted(date: .numeric, time: .omitted)
                    records.append(["Transactions", portfolio.name, "\(date) · \(transaction.kind.title) · \(transaction.symbol)",
                                    transaction.currencyCode, String(transaction.grossAmount)])
                }
            }
        }
        records.append(["Sources", "", "Positions SwiftData et transactions saisies ou importées. Les montants sont présentés dans leur devise. TWR, indices et frais internes des ETF exclus.", "", ""])
        format = type
        document = ReportDocument(data: type == .pdf ? renderPDF(records) : csv(records))
        exporting = true
    }

    private func csv(_ records: [[String]]) -> Data {
        let lines = records.map { row in
            row.map { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                let protect = trimmed.first.map { "=+-@".contains($0) } == true && Double(trimmed) == nil
                let escaped = (protect ? "'" + value : value).replacingOccurrences(of: "\"", with: "\"\"")
                return "\"" + escaped + "\""
            }.joined(separator: ";")
        }
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    private func renderPDF(_ records: [[String]]) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            var y: CGFloat = 0
            func beginPage() {
                context.beginPage()
                let title = "Nexa Portfolio · Rapport d’analyse" as NSString
                title.draw(at: CGPoint(x: 40, y: 36), withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 22),
                    .foregroundColor: UIColor(red: 0.07, green: 0.52, blue: 0.39, alpha: 1)
                ])
                y = 81
            }
            beginPage()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 10),
                .foregroundColor: UIColor.black
            ]
            for row in records.dropFirst() {
                var fields = Array(row.prefix(3)).filter { !$0.isEmpty }
                if let value = Double(row[4]), !row[3].isEmpty {
                    fields.append(value.currency(row[3]))
                } else if !row[4].isEmpty {
                    fields.append(row[4])
                }
                let line = String(fields.joined(separator: " · ").prefix(800)) as NSString
                let size = line.boundingRect(with: CGSize(width: 515, height: CGFloat.greatestFiniteMagnitude),
                    options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
                let height = ceil(size.height) + 8
                if y + height > 802 { beginPage() }
                line.draw(with: CGRect(x: 40, y: y, width: 515, height: height),
                    options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
                y += height
            }
        }
    }

    private struct ReportDocument: FileDocument {
        static var readableContentTypes: [UTType] { [.pdf, .commaSeparatedText] }
        let data: Data
        init(data: Data) { self.data = data }
        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
            self.data = data
        }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }
}

private struct HistoricalComparisonView: View {
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var primary = ""
    @State private var benchmark = ""
    @State private var referenceName = ""
    @State private var compatible = false
    @State private var initialCapital = 0.0
    @State private var monthlyContribution = 0.0
    @State private var feePercent = 0.0
    @State private var benchmarkSymbol = "^GSPC"
    @State private var benchmarkSource = ""
    @State private var loadingBenchmark = false
    @State private var benchmarkError = false

    var body: some View {
        Form {
            if hideBalances {
                Label("Données masquées", systemImage: "eye.slash")
            } else {
                Section("Séries historiques") {
                    TextField("Nom de la référence", text: $referenceName)
                    Text("Colle deux séries au format AAAA-MM-JJ ; niveau. Utilise des niveaux de performance corrigés des flux pour le portefeuille.")
                        .font(.footnote)
                    Text("Portefeuille").font(.headline)
                    TextEditor(text: $primary).frame(minHeight: 90).accessibilityLabel("Historique du portefeuille")
                    Text("Référence").font(.headline)
                    Picker("Indice de référence", selection: $benchmarkSymbol) {
                        Text("S&P 500").tag("^GSPC")
                        Text("Nasdaq 100").tag("^NDX")
                        Text("CAC 40").tag("^FCHI")
                    }
                    Button("Charger 12 mois de cours") { Task { await loadBenchmark() } }
                        .disabled(loadingBenchmark)
                    if loadingBenchmark { ProgressView() }
                    if benchmarkError { Text("Historique indisponible. Réessaie ou colle une série.") }
                    if !benchmarkSource.isEmpty { Text(benchmarkSource).font(.footnote) }
                    TextEditor(text: $benchmark).frame(minHeight: 90).accessibilityLabel("Historique de la référence")
                    Toggle("Même devise et même traitement des dividendes", isOn: $compatible)
                }
                Section("Évolution en base 100") {
                    if compatible, let points = PortfolioPerformanceEngine.compareSeries(primary, benchmark),
                       let last = points.last {
                        Chart {
                            ForEach(points) { point in
                                LineMark(x: .value("Date", point.date), y: .value("Niveau", point.portfolio), series: .value("Série", "Portefeuille"))
                                    .foregroundStyle(AppTheme.accent)
                                LineMark(x: .value("Date", point.date), y: .value("Niveau", point.reference), series: .value("Série", "Référence"))
                                    .foregroundStyle(AppTheme.accentBlue)
                                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
                            }
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 180)
                        LabeledContent("Portefeuille", value: (last.portfolio / 100 - 1).formatted(.percent.precision(.fractionLength(2))))
                        LabeledContent(referenceName.isEmpty ? "Référence" : referenceName, value: (last.reference / 100 - 1).formatted(.percent.precision(.fractionLength(2))))
                        LabeledContent("Écart", value: "\((last.portfolio - last.reference).formatted(.number.precision(.fractionLength(2)))) pts")
                        ShareLink(item: (["Date;Portefeuille base 100;Référence base 100"] + points.map {
                            "\($0.date.ISO8601Format());\($0.portfolio);\($0.reference)"
                        }).joined(separator: "\n")) {
                            Label("Exporter la comparaison CSV", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Text("Deux dates communes au minimum, avec des niveaux positifs et une seule ligne par date.")
                    }
                }
                Section("Backtest · apports identiques") {
                    TextField("Capital initial", value: $initialCapital, format: .number).keyboardType(.decimalPad)
                    TextField("Apport mensuel", value: $monthlyContribution, format: .number).keyboardType(.decimalPad)
                    TextField("Frais par versement (%)", value: $feePercent, format: .number).keyboardType(.decimalPad)
                    if compatible, let points = PortfolioPerformanceEngine.compareSeries(primary, benchmark),
                       let result = PortfolioPerformanceEngine.replay(points, initial: initialCapital,
                          monthly: monthlyContribution, fee: feePercent / 100) {
                        LabeledContent("Apports cumulés", value: result.contributions.formatted(.number.precision(.fractionLength(2))))
                        LabeledContent("Capital final du portefeuille", value: result.portfolio.formatted(.number.precision(.fractionLength(2))))
                        LabeledContent("Capital final de la référence", value: result.reference.formatted(.number.precision(.fractionLength(2))))
                    }
                    Text("Simulation dans la devise commune des séries. Apport au premier point commun disponible de chaque nouveau mois. Les mois sans point commun sont ignorés.")
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("Comparaison historique")
        .onChange(of: primary) { compatible = false }
        .onChange(of: benchmark) { compatible = false }
    }

    @MainActor
    private func loadBenchmark() async {
        let end = Date.now
        guard let start = Calendar.current.date(byAdding: .year, value: -1, to: end) else { return }
        let symbol = benchmarkSymbol
        loadingBenchmark = true
        benchmarkError = false
        defer { loadingBenchmark = false }
        do {
            let history = try await MarketDataClient.shared.historicalPrices(for: symbol, from: start, to: end)
            let dateFormat = ISO8601DateFormatter()
            dateFormat.formatOptions = [.withFullDate]
            benchmark = history.points.map { "\(dateFormat.string(from: $0.date));\($0.price)" }.joined(separator: "\n")
            referenceName = symbol
            benchmarkSource = "Yahoo Finance · \(symbol) · \(history.currency) · clôtures, dividendes exclus"
            compatible = false
        } catch { benchmarkError = true }
    }
}

private struct VirtualPortfoliosView: View {
    private struct Account: Codable, Identifiable {
        var id = UUID()
        var name: String
        var cash: Double
        var positions: [String: Double] = [:]
    }
    @AppStorage("nexa.virtual.accounts") private var data = Data()
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var selected: UUID?
    @State private var name = ""
    @State private var initial = 0.0
    @State private var symbol = ""
    @State private var quantity = 0.0
    @State private var price = 0.0
    @State private var failure = false

    private var accounts: [Account] { (try? JSONDecoder().decode([Account].self, from: data)) ?? [] }

    var body: some View {
        Form {
            if hideBalances {
                Label("Montants masqués", systemImage: "eye.slash")
            } else {
                Section("Créer un portefeuille virtuel") {
                    TextField("Nom", text: $name)
                    TextField("Capital initial en EUR", value: $initial, format: .number).keyboardType(.decimalPad)
                    Button("Créer") {
                        let account = Account(name: name.trimmingCharacters(in: .whitespacesAndNewlines), cash: initial)
                        if save(accounts + [account]) { selected = account.id; name = "" }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !initial.isFinite || initial < 0)
                }
                if !accounts.isEmpty {
                    Picker("Portefeuille virtuel", selection: $selected) {
                        Text("Choisir").tag(UUID?.none)
                        ForEach(accounts) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                if let account = accounts.first(where: { $0.id == selected }) {
                    Section("Positions simulées") {
                        LabeledContent("Liquidités", value: account.cash.currency("EUR"))
                        ForEach(account.positions.keys.sorted(), id: \.self) { ticker in
                            LabeledContent {
                                Text((account.positions[ticker] ?? 0).formatted(.number))
                            } label: {
                                HStack { SymbolBadge(symbol: ticker); Text(ticker) }
                            }
                        }
                    }
                    Section("Opération fictive") {
                        TextField("Ticker", text: $symbol).textInputAutocapitalization(.characters)
                        TextField("Quantité", value: $quantity, format: .number).keyboardType(.decimalPad)
                        TextField("Prix unitaire en EUR", value: $price, format: .number).keyboardType(.decimalPad)
                        Button("Simuler un achat") { trade(buy: true, account: account) }
                        Button("Simuler une vente") { trade(buy: false, account: account) }
                    }
                }
            }
        }
        .navigationTitle("Portefeuilles virtuels")
        .alert("Opération impossible", isPresented: $failure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Vérifie le ticker, le prix, la quantité et le solde disponible.")
        }
    }

    private func save(_ accounts: [Account]) -> Bool {
        guard let encoded = try? JSONEncoder().encode(accounts) else { failure = true; return false }
        data = encoded
        return true
    }

    private func trade(buy: Bool, account: Account) {
        let ticker = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let amount = quantity * price
        let available = account.positions[ticker] ?? 0
        guard !ticker.isEmpty, quantity.isFinite, quantity > 0, price.isFinite, price > 0,
              amount.isFinite, buy ? amount <= account.cash : quantity <= available else { failure = true; return }
        var updated = accounts
        guard let index = updated.firstIndex(where: { $0.id == account.id }) else { return }
        let balance = account.cash + (buy ? -amount : amount)
        let remaining = available + (buy ? quantity : -quantity)
        guard balance.isFinite, remaining.isFinite else { failure = true; return }
        updated[index].cash = balance
        updated[index].positions[ticker] = remaining > 0 ? remaining : nil
        if save(updated) { quantity = 0; price = 0 }
    }
}

private struct AllocationTargetView: View {
    let portfolios: [Portfolio]
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("nexa.analysis.targets") private var savedTargets = Data()
    @State private var budget = 0.0
    @State private var currencySelection = ""

    private var currencies: [String] { Array(Set(portfolios.map(\.currencyCode))).sorted() }
    private var currency: String { currencySelection.isEmpty ? (currencies.first ?? "EUR") : currencySelection }
    private var targets: [String: Double] { (try? JSONDecoder().decode([String: Double].self, from: savedTargets)) ?? [:] }

    var body: some View {
        let group = portfolios.filter { $0.currencyCode == currency }
        let balance = group.reduce(0.0) { $0 + $1.totalValue }
        let targetSum = group.reduce(0.0) { $0 + (targets[$1.id.uuidString] ?? 0) }
        let valid = abs(targetSum - 100) < 0.000001 && group.allSatisfy {
            (0...100).contains(targets[$0.id.uuidString] ?? 0) && $0.totalValue >= 0
        } && budget.isFinite && budget >= 0 && balance.isFinite && (balance + budget).isFinite
        let deficits = group.map { max(0, (balance + budget) * (targets[$0.id.uuidString] ?? 0) / 100 - $0.totalValue) }
        let totalDeficit = deficits.reduce(0.0, +)
        return Form {
            if hideBalances {
                Label("Montants masqués", systemImage: "eye.slash")
            } else if portfolios.isEmpty {
                Text("Aucun portefeuille dans la sélection.")
            } else {
                Section("Hypothèses") {
                    Picker("Devise", selection: $currencySelection) {
                        Text("Devise initiale").tag("")
                        ForEach(currencies, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Nouvel apport", value: $budget, format: .number).keyboardType(.decimalPad)
                    LabeledContent("Total des cibles", value: (targetSum / 100).formatted(.percent))
                    Text("Répartition théorique entre portefeuilles, liquidités incluses. L’apport est réparti proportionnellement aux écarts positifs et suppose des frais nuls.")
                        .font(.footnote)
                }
                ForEach(Array(group.enumerated()), id: \.element.id) { index, portfolio in
                    Section(portfolio.name) {
                        if balance > 0 {
                            LabeledContent("Poids actuel", value: (portfolio.totalValue / balance).formatted(.percent.precision(.fractionLength(2))))
                        }
                        TextField("Cible (%)", value: Binding(
                            get: { targets[portfolio.id.uuidString] ?? 0 },
                            set: { value in
                                guard value.isFinite else { return }
                                var updated = targets
                                updated[portfolio.id.uuidString] = value
                                if let encoded = try? JSONEncoder().encode(updated) { savedTargets = encoded }
                            }
                        ), format: .number).keyboardType(.decimalPad)
                        if valid {
                            let adjustment = (balance + budget) * (targets[portfolio.id.uuidString] ?? 0) / 100 - portfolio.totalValue
                            LabeledContent("Écart théorique après apport", value: adjustment.currency(currency))
                            LabeledContent("Part de l’apport proposée", value: (totalDeficit > 0 ? budget * deficits[index] / totalDeficit : 0).currency(currency))
                        }
                    }
                }
                if !valid { Text("Les cibles doivent totaliser 100 % et les montants être positifs ou nuls.") }
            }
        }
        .navigationTitle("Allocation cible")
        .monospacedDigit()
    }
}

private struct LocalScreenerView: View {
    let holdings: [Holding]
    @Query private var watched: [WatchlistItem]
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("nexa.screener.minimumYield") private var minimumYield = 0.0
    @State private var search = ""

    private struct Asset: Identifiable {
        let id: String
        let name: String
        let yield: Double?
    }

    private var assets: [Asset] {
        let positions = holdings.map {
            Asset(id: $0.symbol, name: $0.displayName, yield: $0.lastUpdated == nil ? nil : $0.dividendYieldPercent)
        }
        let watchlist = watched.map {
            Asset(id: $0.symbol, name: $0.displayName, yield: $0.lastUpdated == nil ? nil : $0.dividendYieldPercent)
        }
        let grouped = Dictionary(grouping: positions + watchlist, by: \.id)
        let unique: [Asset] = grouped.values.compactMap { rows in
            rows.first { $0.yield != nil } ?? rows.first
        }
        let filtered = unique.filter { asset in
            let matchesName = search.isEmpty || asset.id.localizedCaseInsensitiveContains(search)
                || asset.name.localizedCaseInsensitiveContains(search)
            let matchesYield = hideBalances || minimumYield == 0 || (asset.yield ?? -Double.infinity) >= minimumYield
            return matchesName && matchesYield
        }
        return filtered.sorted { lhs, rhs in
            if hideBalances || lhs.yield == rhs.yield { return lhs.id < rhs.id }
            return (lhs.yield ?? -Double.infinity) > (rhs.yield ?? -Double.infinity)
        }
    }

    var body: some View {
        List {
            Section {
                if !hideBalances {
                    Stepper("Rendement minimal · \(minimumYield.formatted(.number)) %",
                            value: $minimumYield, in: 0...25, step: 0.5)
                }
                Text("Catalogue local des positions sélectionnées et des titres suivis.")
                    .font(.footnote)
            }
            if assets.isEmpty { Text("Aucun titre correspondant.") }
            ForEach(assets) { asset in
                LabeledContent {
                    if !hideBalances {
                        Text(asset.yield.map { ($0 / 100).formatted(.percent.precision(.fractionLength(2))) } ?? "Indisponible")
                            .monospacedDigit()
                    }
                } label: {
                    HStack {
                        SymbolBadge(symbol: asset.id)
                        VStack(alignment: .leading) {
                            Text(asset.name)
                            Text(asset.id).font(.caption).foregroundStyle(AppTheme.secondaryText)
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Nom ou ticker")
        .navigationTitle("Screener local")
    }
}

private struct DatedPerformanceView: View {
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var input = ""
    @State private var complete = false

    var body: some View {
        Form {
            if hideBalances {
                Label("Données masquées", systemImage: "eye.slash")
            } else {
                Section("Relevés dans une devise commune") {
                    Text("Une ligne par date au format AAAA-MM-JJ ; valeur avant flux ; flux net. Saisis les apports en positif et les retraits en négatif. La première et la dernière ligne sont des valorisations sans flux.")
                    TextEditor(text: $input).frame(minHeight: 140)
                        .accessibilityLabel("Historique des valorisations et flux")
                    Toggle("Toutes les dates de flux sont présentes", isOn: $complete)
                }
                Section("Résultats") {
                    if complete, let result = PortfolioPerformanceEngine.statementReturns(input) {
                        LabeledContent("TWR sur la période", value: result.twr?.formatted(.percent.precision(.fractionLength(2))) ?? "Indisponible")
                        LabeledContent("XIRR annuel", value: result.xirr?.formatted(.percent.precision(.fractionLength(2))) ?? "Indisponible")
                    } else {
                        Text("Deux dates distinctes au minimum. Les valeurs d’ouverture doivent être strictement positives. Vérifie le format et confirme la couverture des flux.")
                    }
                    Text("Le XIRR est réservé aux séries de flux où le signe ne change qu’une fois. Les relevés saisis sont conservés uniquement pendant cette consultation.")
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("Performance sur relevés")
        .onChange(of: input) { complete = false }
    }
}

private struct ETFOverlapView: View {
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var left = ""
    @State private var right = ""

    var body: some View {
        Form {
            if hideBalances {
                Label("Analyse masquée", systemImage: "eye.slash")
            } else {
                Section("Compositions publiées") {
                    editor("ETF A", value: $left)
                    editor("ETF B", value: $right)
                    Text("Une ligne par titre, avec son ISIN ou un identifiant identique dans les deux fonds, puis son poids en pourcentage. Exemple AAPL 4,25.")
                        .font(.footnote)
                }
                Section("Chevauchement des lignes saisies") {
                    if let first = PortfolioPerformanceEngine.composition(left),
                       let second = PortfolioPerformanceEngine.composition(right) {
                        let overlap = PortfolioPerformanceEngine.overlap(first, second)
                        LabeledContent("Couverture ETF A", value: first.values.reduce(0, +).formatted(.percent.precision(.fractionLength(2))))
                        LabeledContent("Couverture ETF B", value: second.values.reduce(0, +).formatted(.percent.precision(.fractionLength(2))))
                        LabeledContent("Poids commun", value: overlap.values.reduce(0, +).formatted(.percent.precision(.fractionLength(2))))
                        LabeledContent("Titres communs", value: String(overlap.count))
                        ForEach(overlap.keys.sorted { (overlap[$0] ?? 0) > (overlap[$1] ?? 0) }, id: \.self) { key in
                            LabeledContent(key, value: (overlap[key] ?? 0).formatted(.percent.precision(.fractionLength(2))))
                        }
                        Text("Le calcul additionne le plus petit poids de chaque titre commun. Les titres non saisis sont exclus et les poids partiels conservent leur part du fonds.")
                            .font(.footnote)
                    } else {
                        Text("Renseigne deux compositions valides. Chaque titre doit apparaître une seule fois et le total de chaque fonds doit être au plus de 100 %.")
                            .font(.footnote)
                    }
                }
            }
        }
        .monospacedDigit()
        .navigationTitle("Chevauchement des ETF")
    }

    private func editor(_ title: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            TextEditor(text: value)
                .frame(minHeight: 90)
                .autocorrectionDisabled()
                .accessibilityLabel("Composition \(title)")
        }
    }
}
