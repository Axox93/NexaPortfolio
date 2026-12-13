import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Portfolio.createdAt) private var portfolios: [Portfolio]
    @Query(sort: \Holding.symbol) private var holdings: [Holding]
    @Query(sort: \TradeTransaction.date) private var transactions: [TradeTransaction]
    @Query(sort: \Watchlist.createdAt) private var watchlists: [Watchlist]

    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("refreshOnLaunch") private var refreshOnLaunch = true
    @AppStorage("appearance.mode") private var appearanceRawValue = AppAppearance.dark.rawValue

    @State private var backupDocument = NexaBackupDocument()
    @State private var showingBackupExporter = false
    @State private var showingBackupImporter = false
    @State private var showingRestoreConfirmation = false
    @State private var pendingBackup: LocalBackupPackage?
    @State private var backupNotice: String?

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()

            List {
                Section("Affichage") {
                    Picker("Apparence", selection: $appearanceRawValue) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.title).tag(appearance.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle(isOn: $hideBalances) {
                        Label("Masquer les montants", systemImage: "eye.slash")
                    }
                    Toggle(isOn: $refreshOnLaunch) {
                        Label("Actualiser au démarrage", systemImage: "arrow.clockwise")
                    }
                }

                Section("Données") {
                    LabeledContent("Portefeuilles", value: "\(portfolios.count)")
                    LabeledContent("Positions", value: "\(holdings.count)")
                    LabeledContent("Transactions", value: "\(transactions.count)")
                    LabeledContent("Listes de suivi", value: "\(watchlists.count)")

                    ShareLink(item: exportText) {
                        Label("Exporter un relevé", systemImage: "square.and.arrow.up")
                    }
                }

                Section("Sauvegarde locale") {
                    Button {
                        createLocalBackup()
                    } label: {
                        Label("Créer une sauvegarde", systemImage: "externaldrive.badge.plus")
                    }

                    Button {
                        showingBackupImporter = true
                    } label: {
                        Label("Restaurer une sauvegarde", systemImage: "arrow.clockwise.icloud")
                    }

                    Text("Le fichier contient les portefeuilles, positions, transactions et listes de suivi. Les mots de passe, cookies et clés API du Trousseau ne sont jamais exportés.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)
                }

                Section("Connexions") {
                    NavigationLink {
                        Trading212SettingsView()
                    } label: {
                        Label("Trading 212", systemImage: "link.circle.fill")
                    }

                    Text("Importe automatiquement les achats, ventes, dividendes, positions et liquidités avec une clé API en lecture seule.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)

                    NavigationLink {
                        DegiroSettingsView()
                    } label: {
                        Label("DEGIRO", systemImage: "doc.text.magnifyingglass")
                    }

                    Text("Importe les achats, ventes et dividendes depuis les relevés CSV officiels, sans identifiant ni mot de passe.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)

                    NavigationLink {
                        TradeRepublicSettingsView()
                    } label: {
                        Label("Trade Republic", systemImage: "doc.richtext")
                    }

                    Text("Importe localement l’export de transactions CSV ou les relevés PDF, sans PIN ni code 2FA.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)

                    NavigationLink {
                        RevolutSettingsView()
                    } label: {
                        Label("Revolut", systemImage: "building.columns.fill")
                    }

                    Text("Importe localement l’historique CSV d’investissements Revolut, sans identifiant ni code de connexion.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)

                    NavigationLink {
                        BoursoBankSettingsView()
                    } label: {
                        Label("BoursoBank", systemImage: "building.columns.circle.fill")
                    }

                    Text("Synchronise le PEA et les comptes-titres en lecture seule via une connexion non officielle avec validation dans l’application BoursoBank.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)
                }

                Section("Analyse") {
                    NavigationLink {
                        AnalystSettingsView()
                    } label: {
                        Label("Analystes et avis IA", systemImage: "sparkles")
                    }

                    Text("Combine Twelve Data, Finnhub et Alpha Vantage, affiche chaque source séparément, puis calcule l’avis local de Nexa pour tes positions et les titres suivis.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)
                }

                Section("À propos des cours") {
                    Label("Actualisation manuelle et sans clé API", systemImage: "network")
                    Text("Les cours sont obtenus depuis un service public et peuvent être retardés ou indisponibles. Les valeurs sont indicatives.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)
                }

                Section("Application") {
                    LabeledContent("Version", value: "2.9.2")
                    Label("Stockage privé sur cet appareil", systemImage: "lock.shield")
                    Label("Aucune limite de listes ou d’opérations", systemImage: "infinity")
                }

                Section {
                    Text("Nexa Portfolio est un outil de suivi personnel, pas un service de conseil financier. Vérifie toujours les données avant toute décision d’investissement.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("Réglages")
        .fileExporter(
            isPresented: $showingBackupExporter,
            document: backupDocument,
            contentType: .json,
            defaultFilename: backupFilename
        ) { result in
            switch result {
            case .success:
                backupNotice = "La sauvegarde locale a été créée."
            case let .failure(error):
                backupNotice = "La sauvegarde n’a pas pu être créée : \(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showingBackupImporter) {
            LocalDocumentPicker(
                contentTypes: [.json, .data],
                allowsMultipleSelection: false,
                onSelection: importBackup,
                onCancel: { showingBackupImporter = false }
            )
        }
        .confirmationDialog(
            "Restaurer cette sauvegarde ?",
            isPresented: $showingRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remplacer les données locales", role: .destructive) {
                restorePendingBackup()
            }
            Button("Annuler", role: .cancel) {
                pendingBackup = nil
            }
        } message: {
            if let pendingBackup {
                Text("Sauvegarde du \(pendingBackup.createdAt.formatted(date: .abbreviated, time: .shortened)) : \(pendingBackup.summary). Les données actuellement présentes dans l’application seront remplacées.")
            }
        }
        .alert("Sauvegarde locale", isPresented: Binding(
            get: { backupNotice != nil },
            set: { if !$0 { backupNotice = nil } }
        )) {
            Button("OK", role: .cancel) { backupNotice = nil }
        } message: {
            Text(backupNotice ?? "")
        }
    }

    private var backupFilename: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "NexaPortfolio-sauvegarde-\(formatter.string(from: .now))"
    }

    private func createLocalBackup() {
        do {
            backupDocument = NexaBackupDocument(data: try LocalBackupService.makeBackup(
                portfolios: portfolios,
                watchlists: watchlists
            ))
            showingBackupExporter = true
        } catch {
            backupNotice = "La sauvegarde n’a pas pu être préparée : \(error.localizedDescription)"
        }
    }

    private func importBackup(_ urls: [URL]) {
        showingBackupImporter = false
        do {
            let staged = try LocalDocumentStager.stage(urls)
            defer { LocalDocumentStager.remove(staged) }
            guard let url = staged.urls.first else { throw LocalBackupError.emptyFile }
            pendingBackup = try LocalBackupService.decode(Data(contentsOf: url))
            showingRestoreConfirmation = true
        } catch {
            backupNotice = "Cette sauvegarde ne peut pas être ouverte : \(error.localizedDescription)"
        }
    }

    private func restorePendingBackup() {
        guard let pendingBackup else { return }
        do {
            try LocalBackupService.restore(pendingBackup, context: modelContext)
            self.pendingBackup = nil
            backupNotice = "Restauration terminée : \(pendingBackup.summary)."
        } catch {
            backupNotice = "La restauration a échoué : \(error.localizedDescription)"
        }
    }

    private var exportText: String {
        var lines = [
            "Nexa Portfolio — export du \(Date.now.formatted(date: .abbreviated, time: .shortened))",
            "",
            "POSITIONS",
            "Portefeuille;Symbole;Nom;Quantité;Prix moyen;Cours;Devise;Dividende annuel/action;Rendement dividende (%)"
        ]

        for portfolio in portfolios {
            for holding in portfolio.holdings {
                lines.append([
                    portfolio.name,
                    holding.symbol,
                    holding.displayName,
                    String(holding.quantity),
                    String(holding.purchasePrice),
                    String(holding.currentPrice),
                    holding.currencyCode,
                    String(holding.annualDividendPerShare),
                    String(holding.dividendYieldPercent)
                ].map(csvEscape).joined(separator: ";"))
            }
        }

        lines.append(contentsOf: ["", "TRANSACTIONS", "Portefeuille;Type;Symbole;Quantité;Prix;Frais;Devise;Date;Source;Identifiant externe;Notes"])
        for transaction in transactions {
            lines.append([
                transaction.portfolio?.name ?? "",
                transaction.kind.title,
                transaction.symbol,
                String(transaction.quantity),
                String(transaction.price),
                String(transaction.fees),
                transaction.currencyCode,
                transaction.date.ISO8601Format(),
                transaction.externalSource ?? "Manuel",
                transaction.externalIdentifier ?? "",
                transaction.notes
            ].map(csvEscape).joined(separator: ";"))
        }
        return lines.joined(separator: "\n")
    }

    private func csvEscape(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}
