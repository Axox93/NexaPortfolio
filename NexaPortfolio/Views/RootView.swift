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
                AllocationOverview()
            }
            .tabItem { Label("Patrimoine", systemImage: "chart.line.uptrend.xyaxis") }
            .tag(NexaTab.analytics)

            NavigationStack {
                List {
                    Section("Gestion") {
                        NavigationLink { WatchlistsView() } label: { Label("Listes de surveillance", systemImage: "star") }
                    }
                    Section("Application") {
                        NavigationLink { PortfolioAnalyticsView() } label: { Label("Exporter PDF / CSV", systemImage: "doc.text") }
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

private struct AllocationOverview: View {
    @Query(sort: \Portfolio.createdAt) private var portfolios: [Portfolio]
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("nexa.home.portfolios") private var scope = ""
    @AppStorage("nexa.valuationHistory") private var history = Data()
    @State private var period = "1M"
    @State private var selectedDate: Date?

    private struct Sample: Codable, Identifiable {
        let date: Date
        let amount: Double
        let scope: String
        var id: Date { date }
    }

    private func timeline(_ selected: [Portfolio], currency: String) -> some View {
        let calendar = Calendar.current
        let now = Date.now
        let days = ["1J": 1, "7J": 7]
        let months = ["1M": 1, "3M": 3, "6M": 6, "1A": 12]
        let cutoff = days[period].flatMap { calendar.date(byAdding: .day, value: -$0, to: now) }
            ?? months[period].flatMap { calendar.date(byAdding: .month, value: -$0, to: now) }
            ?? (period == "YTD" ? calendar.dateInterval(of: .year, for: now)?.start : nil)
            ?? .distantPast
        let key = ([currency] + selected.map { $0.id.uuidString }.sorted()).joined(separator: "/")
        let samples = ((try? JSONDecoder().decode([Sample].self, from: history)) ?? [])
            .filter { $0.scope == key && $0.date >= cutoff }.sorted { $0.date < $1.date }
        let point = selectedDate.flatMap { date in
            samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        return Section("Valorisation · \(currency)") {
            LabeledContent("Titres et liquidités", value: selected.reduce(0.0) { $0 + $1.totalValue }.currency(currency))
                .font(.headline.monospacedDigit())
            Picker("Période", selection: $period) {
                ForEach(["1J", "7J", "1M", "3M", "6M", "YTD", "1A", "Tout"], id: \.self) { Text($0) }
            }
            if samples.count > 1 {
                Chart {
                    ForEach(samples) { sample in
                        LineMark(x: .value("Date", sample.date), y: .value("Patrimoine", sample.amount))
                            .foregroundStyle(AppTheme.accent)
                    }
                    if let point { RuleMark(x: .value("Relevé", point.date)) }
                }
                .chartXSelection(value: $selectedDate)
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 180)
                if let point {
                    LabeledContent(point.date.formatted(date: .abbreviated, time: .shortened), value: point.amount.currency(currency))
                }
            } else {
                Text("Historique insuffisant sur cette période. Les relevés sont enregistrés lors des actualisations des cours dans Accueil.")
                    .font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
            Text("Variation de valorisation, apports et retraits compris.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }

    var body: some View {
        let ids = Set(scope.split(separator: ",").map(String.init))
        let matches = portfolios.filter { ids.contains($0.id.uuidString) }
        let selected = matches.isEmpty ? portfolios : matches
        let groups = Dictionary(grouping: selected, by: \.currencyCode)
        List {
            if hideBalances {
                Label("Montants masqués", systemImage: "eye.slash")
            } else if selected.isEmpty {
                Text("Aucun portefeuille dans la sélection.")
            } else {
                ForEach(groups.keys.sorted(), id: \.self) { currency in
                    timeline(groups[currency] ?? [], currency: currency)
                    Section("Répartition · \(currency)") {
                        ForEach(groups[currency] ?? []) { portfolio in
                            DisclosureGroup(portfolio.name) {
                                LabeledContent("Valeur des positions", value: portfolio.holdingsValue.currency(currency))
                                LabeledContent("Liquidités", value: portfolio.cashBalance.currency(currency))
                                ForEach(portfolio.holdings.sorted { $0.marketValueInPortfolioCurrency > $1.marketValueInPortfolioCurrency }) { holding in
                                    LabeledContent(holding.displayName, value: holding.marketValueInPortfolioCurrency.currency(currency))
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Patrimoine")
        .onChange(of: period) { selectedDate = nil }
        .onChange(of: scope) { selectedDate = nil }
    }
}

private struct PortfolioAnalyticsView: View {
    @Query(sort: \Portfolio.createdAt) private var allPortfolios: [Portfolio]
    @AppStorage("nexa.home.portfolios") private var globalScope = ""
    @State private var singlePortfolio: UUID?

    private var portfolios: [Portfolio] {
        if let single = allPortfolios.first(where: { $0.id == singlePortfolio }) { return [single] }
        let ids = Set(globalScope.split(separator: ",").map(String.init))
        let selected = allPortfolios.filter { ids.contains($0.id.uuidString) }
        return selected.isEmpty ? allPortfolios : selected
    }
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
                Section("Périmètre du rapport") {
                    Picker("Portefeuilles", selection: $singlePortfolio) {
                        Text("Sélection de l’accueil").tag(UUID?.none)
                        ForEach(allPortfolios) { portfolio in
                            Text(portfolio.name).tag(Optional(portfolio.id))
                        }
                    }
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
        .navigationTitle("Rapports d’analyse")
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
