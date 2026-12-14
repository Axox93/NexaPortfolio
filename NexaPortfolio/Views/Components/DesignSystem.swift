import SwiftUI
import UIKit
import PhotosUI
import ImageIO

enum AppAppearance: String, CaseIterable, Identifiable {
    case light
    case dark
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: "Jour"
        case .dark: "Nuit"
        case .system: "Système"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

enum PortfolioPerformancePeriod: String, CaseIterable, Identifiable {
    case sinceInception
    case sixMonths
    case threeMonths
    case oneMonth
    case oneWeek
    case oneDay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sinceInception: "Depuis le début"
        case .sixMonths: "6 mois"
        case .threeMonths: "3 mois"
        case .oneMonth: "1 mois"
        case .oneWeek: "1 semaine"
        case .oneDay: "24 h"
        }
    }

    var metricTitle: String {
        switch self {
        case .sinceInception: "Depuis le début"
        default: title
        }
    }

    var startDate: Date? {
        let calendar = Calendar.current
        switch self {
        case .sinceInception:
            return nil
        case .oneDay:
            return calendar.date(byAdding: .day, value: -1, to: .now)
        case .sixMonths:
            return calendar.date(byAdding: .month, value: -6, to: .now)
        case .threeMonths:
            return calendar.date(byAdding: .month, value: -3, to: .now)
        case .oneMonth:
            return calendar.date(byAdding: .month, value: -1, to: .now)
        case .oneWeek:
            return calendar.date(byAdding: .day, value: -7, to: .now)
        }
    }
}

struct PerformancePeriodMenu: View {
    @Binding var selection: String

    private var selectedPeriod: PortfolioPerformancePeriod {
        PortfolioPerformancePeriod(rawValue: selection) ?? .oneDay
    }

    var body: some View {
        Menu {
            Picker("Période", selection: $selection) {
                ForEach(PortfolioPerformancePeriod.allCases) { period in
                    Text(period.title).tag(period.rawValue)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selectedPeriod.title)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppTheme.accentBlue)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(AppTheme.accentBlue.opacity(0.10), in: Capsule())
        }
        .accessibilityLabel("Choisir la période de performance")
    }
}

enum AppTheme {
    static let spacing: CGFloat = 16
    static let radius: CGFloat = 20
    static let financialTitle = Font.largeTitle.bold().monospacedDigit()

    static let background = adaptive(
        light: rgb(0xF3F5F7),
        dark: rgb(0x101619)
    )
    static let card = adaptive(
        light: .white,
        dark: rgb(0x1C2529)
    )
    static let raisedCard = adaptive(
        light: UIColor(red: 0.925, green: 0.945, blue: 0.970, alpha: 1),
        dark: UIColor(red: 0.095, green: 0.125, blue: 0.19, alpha: 1)
    )
    static let heroStart = card
    static let accent = adaptive(
        light: rgb(0x087552),
        dark: rgb(0x39D4A1)
    )
    static let accentBlue = adaptive(
        light: UIColor(red: 0.12, green: 0.40, blue: 0.86, alpha: 1),
        dark: UIColor(red: 0.32, green: 0.60, blue: 1.0, alpha: 1)
    )
    static let positive = adaptive(
        light: UIColor(red: 0.03, green: 0.50, blue: 0.28, alpha: 1),
        dark: UIColor(red: 0.28, green: 0.86, blue: 0.57, alpha: 1)
    )
    static let negative = adaptive(
        light: UIColor(red: 0.82, green: 0.12, blue: 0.18, alpha: 1),
        dark: UIColor(red: 1.0, green: 0.38, blue: 0.42, alpha: 1)
    )
    static let primaryText = adaptive(light: rgb(0x10251F), dark: rgb(0xF5F8F7))
    static let secondaryText = adaptive(
        light: UIColor.black.withAlphaComponent(0.58),
        dark: UIColor.white.withAlphaComponent(0.62)
    )
    static let border = adaptive(
        light: UIColor.black.withAlphaComponent(0.08),
        dark: UIColor.white.withAlphaComponent(0.06)
    )

    static let allocationColors: [Color] = [
        accent,
        accentBlue,
        Color(red: 0.73, green: 0.48, blue: 1.0),
        Color(red: 1.0, green: 0.67, blue: 0.28),
        Color(red: 0.95, green: 0.36, blue: 0.72),
        Color(red: 0.34, green: 0.78, blue: 0.98)
    ]

    private static func rgb(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(AppTheme.spacing)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppTheme.radius))
            .overlay {
                RoundedRectangle(cornerRadius: AppTheme.radius)
                    .stroke(AppTheme.border, lineWidth: 1)
            }
    }
}

extension View {
    func appCard() -> some View { modifier(CardModifier()) }
}

struct ChangeBadge: View {
    let value: Double

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: value >= 0 ? "arrow.up.right" : "arrow.down.right")
            Text(value, format: .number.precision(.fractionLength(2)))
            Text("%")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(value >= 0 ? AppTheme.positive : AppTheme.negative)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background((value >= 0 ? AppTheme.positive : AppTheme.negative).opacity(0.12), in: Capsule())
    }
}

struct DividendBadge: View {
    let yieldPercent: Double

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "banknote.fill")
            if yieldPercent > 0 {
                Text("Div. \(yieldPercent / 100, format: .percent.precision(.fractionLength(2)))")
            } else {
                Text("Aucun dividende")
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(yieldPercent > 0 ? AppTheme.accent : AppTheme.secondaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            (yieldPercent > 0 ? AppTheme.accent : AppTheme.secondaryText).opacity(0.09),
            in: Capsule()
        )
    }
}

private actor AssetLogoService {
    static let shared = AssetLogoService()
    private var requests: [String: Task<Data?, Never>] = [:]
    private var failures: [String: Date] = [:]
    private let files: [String: String] = [
        "AAPL": "Apple_Logo.svg",
        "MSFT": "Microsoft_icon.svg",
        "NVDA": "Nvidia_logo.svg",
        "VWCE": "Vanguard.svg"
    ]

    func automaticLogo(for key: String) async -> Data? {
        guard let file = files[key] else { return nil }
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NexaAssetLogos", isDirectory: true)
        let cached = directory.appendingPathComponent(key + ".png")
        if let data = try? Data(contentsOf: cached) { return data }
        if let active = requests[key] { return await active.value }
        if let until = failures[key], until > .now { return nil }
        let task = Task<Data?, Never> {
            guard let url = URL(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(file)?width=128") else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.setValue("NexaPortfolio/3.2 (https://github.com/Axox93/NexaPortfolio)", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count <= 512_000,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 192
                  ] as CFDictionary),
                  let png = UIImage(cgImage: image).pngData() else { return nil }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? png.write(to: cached, options: .atomic)
            return png
        }
        requests[key] = task
        let result = await task.value
        requests[key] = nil
        if result == nil { failures[key] = .now.addingTimeInterval(3600) }
        return result
    }
}

typealias SymbolBadge = AssetLogoView

struct AssetLogoView: View {
    let symbol: String
    var size: CGFloat = 38
    @State private var downloaded: Data?
    @State private var picking = false
    @State private var selectedPhoto: PhotosPickerItem?
    @AppStorage("nexa.assetLogo.revision") private var revision = 0

    private var key: String {
        let ticker = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return switch ticker {
        case "FDJ", "FDJU", "FDJU.PA": "FDJ.PA"
        case "VWCE.DE", "VWCE.MI", "VWCE.AS", "VWRA.L", "VWRP.L", "IE00BK5BQT80": "VWCE"
        default: ticker
        }
    }

    private var localKey: String { "nexa.assetLogo." + key }

    private var initials: String {
        String(symbol.prefix(3)).uppercased()
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AppTheme.accentBlue.opacity(0.85), AppTheme.accent.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(initials)
                .font(.system(size: size * 0.26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            if let data = displayedLogo(revision: revision),
               let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().padding(size * 0.12)
                    .frame(width: size, height: size)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: size * 0.25))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Logo \(symbol)")
        .contextMenu {
            Button("Choisir un logo", systemImage: "photo") { picking = true }
            if UserDefaults.standard.data(forKey: localKey) != nil {
                Button("Retirer le logo personnalisé", role: .destructive) {
                    UserDefaults.standard.removeObject(forKey: localKey)
                    revision += 1
                }
            }
        }
        .photosPicker(isPresented: $picking, selection: $selectedPhoto, matching: .images)
        .task(id: selectedPhoto) {
            guard let selectedPhoto,
                  let data = try? await selectedPhoto.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 192
                  ] as CFDictionary), !Task.isCancelled,
                  let png = UIImage(cgImage: image).pngData() else { return }
            UserDefaults.standard.set(png, forKey: localKey)
            revision += 1
        }
        .task(id: key) {
            downloaded = nil
            let image = await AssetLogoService.shared.automaticLogo(for: key)
            if !Task.isCancelled { downloaded = image }
        }
    }

    private func displayedLogo(revision: Int) -> Data? {
        UserDefaults.standard.data(forKey: localKey) ?? downloaded
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 70, height: 70)
                .background(AppTheme.accent.opacity(0.1), in: Circle())
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

extension Double {
    func currency(_ code: String = "EUR") -> String {
        formatted(.currency(code: code).precision(.fractionLength(2)))
    }
}
