import SwiftUI
import SwiftData
import Charts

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
                    NavigationLink {
                        feesDetail
                    } label: {
                        Label("Frais enregistrés", systemImage: "receipt")
                            .frame(minHeight: 44).appCard()
                    }
                    if expert {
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
