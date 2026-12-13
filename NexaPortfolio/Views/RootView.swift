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
    @Query(sort: \Portfolio.createdAt) private var portfolios: [Portfolio]
    @AppStorage("hideBalances") private var hideBalances = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppTheme.spacing) {
                if hideBalances {
                    Label("Données financières masquées", systemImage: "eye.slash").appCard()
                } else if portfolios.allSatisfy({ $0.holdingsValue <= 0 }) {
                    Text("Ajoute une position pour afficher sa répartition.").appCard()
                } else {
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
