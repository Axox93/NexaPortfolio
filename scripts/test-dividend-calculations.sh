#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
{
    printf 'import Foundation\n'
    sed -n '/^enum DividendCalculationService {$/,/^}$/p' NexaPortfolio/Models/Models.swift
    sed -n '/^enum PortfolioPerformanceEngine {$/,/^}$/p' NexaPortfolio/Models/Models.swift
    cat <<'SWIFT'
func near(_ actual: Double?, _ expected: Double, _ name: String) {
    guard let actual, abs(actual - expected) < 0.000001 else {
        fatalError("\(name): expected \(expected), got \(String(describing: actual))")
    }
}

near(DividendCalculationService.requiredCapital(monthlyGoal: 1000, annualYield: 0.05), 240000, "Capital cible")
precondition(DividendCalculationService.requiredCapital(monthlyGoal: 1000, annualYield: 0) == nil)
near(DividendCalculationService.annualGrowth(initial: 100, final: 121, years: 2), 0.10, "CAGR")
precondition(DividendCalculationService.annualGrowth(initial: 0, final: 10, years: 1) == nil)
near(DividendCalculationService.recordedAmount(amount: 100, fees: 15, afterRecordedFees: true), 85, "Après frais")
near(DividendCalculationService.yield(annualIncome: 100, basis: 2500), 0.04, "Rendement")
for reinvestment in [0.0, 0.5, 1.0] {
    let result = DividendCalculationService.project(initialCapital: 1000, monthlyContribution: 0,
        annualYield: 0.12, reinvestment: reinvestment, years: 1).first
    near(result?.capital, 1000 * pow(1 + 0.01 * reinvestment, 12), "Réinvestissement")
}
let zeroYield = DividendCalculationService.project(initialCapital: 100, monthlyContribution: 50,
    annualYield: 0, reinvestment: 1, years: 2).last
near(zeroYield?.capital, 1300, "Apports")
near(zeroYield?.income, 0, "Rendement nul")
let taxed = DividendCalculationService.project(initialCapital: 1000, monthlyContribution: 0,
    annualYield: 0.12, reinvestment: 0, years: 1, taxRate: 0.25, inflation: 0.10).first
near(taxed?.grossIncome, 120, "Brut")
near(taxed?.income, 90, "Net simulé")
near(taxed?.realIncome, 90 / 1.10, "Revenu réel")
near(taxed?.realCapital, 1000 / 1.10, "Capital réel")
let taxedReinvestment = DividendCalculationService.project(initialCapital: 1000, monthlyContribution: 0,
    annualYield: 0.12, reinvestment: 1, years: 1, taxRate: 0.25).first
near(taxedReinvestment?.capital, 1000 * pow(1.0075, 12), "Réinvestissement net")
print("Tests de calcul des dividendes réussis.")
let paymentBase = Date(timeIntervalSince1970: 1_700_000_000)
var paymentCalendar = Calendar(identifier: .gregorian)
paymentCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
func paymentDay(_ offset: Int) -> Date {
    paymentCalendar.date(byAdding: .day, value: offset, to: paymentCalendar.startOfDay(for: paymentBase))!
}
precondition(DividendCalculationService.estimatedPayment(after: paymentDay(80),
    payments: [paymentDay(0), paymentDay(30), paymentDay(60)],
    now: paymentDay(75), calendar: paymentCalendar) == paymentDay(90))
precondition(DividendCalculationService.estimatedPayment(after: paymentDay(80),
    payments: [paymentDay(0), paymentDay(60)],
    now: paymentDay(75), calendar: paymentCalendar) == nil)
near(PortfolioPerformanceEngine.timeWeightedReturn([
    .init(openingAfterFlow: 1000, closingBeforeFlow: 1100),
    .init(openingAfterFlow: 1600, closingBeforeFlow: 1760)
]), 0.21, "TWR avec apport")
near(PortfolioPerformanceEngine.maximumDrawdown([100, 120, 90]), 0.25, "Drawdown")
precondition(PortfolioPerformanceEngine.timeWeightedReturn([]) == nil)
let start = Date(timeIntervalSince1970: 0)
let half = start.addingTimeInterval(365 * 86_400 / 2)
let end = start.addingTimeInterval(365 * 86_400)
near(PortfolioPerformanceEngine.xirr([
    .init(date: start, amount: -1000),
    .init(date: half, amount: -100),
    .init(date: end, amount: 1320)
]), 0.21, "XIRR avec apport intermédiaire")
precondition(PortfolioPerformanceEngine.xirr([.init(date: start, amount: -100), .init(date: end, amount: -50)]) == nil)
print("Tests de performance réussis.")
let statement = PortfolioPerformanceEngine.statementReturns("2025-01-01;1000;0\n2025-06-01;1100;500\n2026-01-01;1760;0")
near(statement?.twr, 0.21, "TWR sur relevés")
precondition(PortfolioPerformanceEngine.statementReturns("2025-01-01;100;0\n2025-01-01;110;0") == nil)
let comparison = PortfolioPerformanceEngine.compareSeries("2025-01-01;40\n2025-03-01;44", "2024-12-01;70\n2025-01-01;80\n2025-03-01;100")
near(comparison?.first?.reference, 100, "Base 100 commune")
near(comparison?.last?.portfolio, 110, "Performance portefeuille")
near(comparison?.last?.reference, 125, "Performance référence")
let replay = comparison.flatMap { PortfolioPerformanceEngine.replay($0, initial: 1000, monthly: 100, fee: 0.01) }
near(replay?.portfolio, 1188, "Backtest portefeuille après frais")
near(replay?.reference, 1336.5, "Backtest référence après frais")
near(replay?.contributions, 1100, "Backtest apports")
near(PortfolioPerformanceEngine.shockImpact(exposure: 10_000, decline: 0.30), -3000, "Choc des actifs")
near(PortfolioPerformanceEngine.shockImpact(exposure: 1000, decline: 0), 0, "Choc nul")
near(PortfolioPerformanceEngine.concentration([10, 20, 30, 40], top: 3), 0.90, "Top 3")
precondition(PortfolioPerformanceEngine.concentration([0, 0], top: 3) == nil)
let etfA = PortfolioPerformanceEngine.composition("MSFT 10\nAAPL 5") ?? [:]
let etfB = PortfolioPerformanceEngine.composition("msft 6\nAAPL 8") ?? [:]
near(PortfolioPerformanceEngine.overlap(etfA, etfB).values.reduce(0, +), 0.11, "Chevauchement partiel")
precondition(PortfolioPerformanceEngine.composition("MSFT 70\nAAPL 40") == nil)
precondition(PortfolioPerformanceEngine.composition("MSFT 10\nmsft 5") == nil)
SWIFT
} | swift -
