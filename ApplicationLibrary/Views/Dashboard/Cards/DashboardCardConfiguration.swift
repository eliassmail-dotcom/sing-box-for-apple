import Foundation
import Library

@MainActor
public final class DashboardCardConfiguration: ObservableObject {
    @Published public private(set) var enabledCards: [DashboardCard] = []
    @Published public private(set) var cardOrder: [DashboardCard] = []
    @Published public private(set) var isLoading = true

    public init() {
        Task {
            await reload()
        }
    }

    public func reload() async {
        isLoading = true
        enabledCards = await loadEnabledCards()
        cardOrder = await loadCardOrder()
        isLoading = false
    }

    public func isEnabled(_ card: DashboardCard) -> Bool {
        enabledCards.contains(card)
    }

    public func toggleCard(_ card: DashboardCard) {
        guard card != .profile else { return }

        // Update state synchronously so UI reflects change immediately
        if enabledCards.contains(card) {
            enabledCards.removeAll { $0 == card }
        } else {
            enabledCards = insertInOrder(card, into: enabledCards)
        }

        // Save asynchronously in background
        Task {
            await saveEnabledCards()
        }
    }

    public func moveCard(from source: IndexSet, to destination: Int) async {
        cardOrder.move(fromOffsets: source, toOffset: destination)
        await saveCardOrder()
    }

    public func resetToDefault() async {
        await SharedPreferences.enabledDashboardCards.set([])
        await SharedPreferences.dashboardCardOrder.set([])
        await reload()
    }

    public var orderedEnabledCards: [DashboardCard] {
        cardOrder.filter { enabledCards.contains($0) }
    }

    private func loadEnabledCards() async -> [DashboardCard] {
        let saved = await SharedPreferences.enabledDashboardCards.get()
        guard !saved.isEmpty else { return DashboardCard.defaultCards }

        var cards = saved.compactMap { migrateCardName($0) }.compactMap { DashboardCard(rawValue: $0) }
        // Earlier versions displayed strategy/Gemini in separate cards.
        // Migrate a previously enabled node card to the consolidated mode card.
        if (saved.contains("strategyNode") || saved.contains("geminiNode")) && !cards.contains(.strategyMode) {
            cards.append(.strategyMode)
        }
        // One-time migration for existing installations: make the new
        // Resilience widget visible next to Strategy without re-enabling it
        // after a user explicitly hides it in Dashboard Items. Persisting the
        // new card's order is the migration marker; order is loaded second.
        let previousOrder = await SharedPreferences.dashboardCardOrder.get()
        if cards.contains(.strategyMode) &&
            !cards.contains(.currentRoutes) &&
            !previousOrder.contains(DashboardCard.currentRoutes.rawValue) {
            cards.append(.currentRoutes)
        }
        if cards.contains(.strategyMode) &&
            !cards.contains(.resilience) &&
            !previousOrder.contains(DashboardCard.resilience.rawValue) {
            cards.append(.resilience)
        }
        // Same one-time pattern for the Corp toggle: visible next to the
        // operational cards until the user explicitly hides it.
        if cards.contains(.strategyMode) &&
            !cards.contains(.corp) &&
            !previousOrder.contains(DashboardCard.corp.rawValue) {
            cards.append(.corp)
        }
        if !cards.contains(.profile) {
            cards.append(.profile)
        }
        await SharedPreferences.enabledDashboardCards.set(cards.map(\.rawValue))
        return cards
    }

    private func loadCardOrder() async -> [DashboardCard] {
        let saved = await SharedPreferences.dashboardCardOrder.get()
        guard !saved.isEmpty else { return DashboardCard.defaultOrder }

        var order = saved.compactMap { migrateCardName($0) }.compactMap { DashboardCard(rawValue: $0) }
        // One-time layout migration: put live routes first and keep profile
        // configuration below the operational Dashboard.
        if !order.contains(.currentRoutes) {
            order.insert(.currentRoutes, at: 0)
            if let profileIndex = order.firstIndex(of: .profile) {
                order.remove(at: profileIndex)
                order.append(.profile)
            }
        }
        let existingSet = Set(order)
        let newCards = DashboardCard.allCases.filter { !existingSet.contains($0) }
        var insertedFromNew: [DashboardCard] = []
        if newCards.contains(.resilience),
           let strategyIndex = order.firstIndex(of: .strategyMode) {
            // Keep the new independent widget adjacent to the Strategy card,
            // also when an existing user has a customized Dashboard order.
            order.insert(.resilience, at: strategyIndex + 1)
            insertedFromNew.append(.resilience)
        }
        if newCards.contains(.corp) {
            // The Corp toggle sits right after the resilience widget (or the
            // Strategy card on pre-resilience installs); otherwise it appends.
            if let resilienceIndex = order.firstIndex(of: .resilience) {
                order.insert(.corp, at: resilienceIndex + 1)
            } else if let strategyIndex = order.firstIndex(of: .strategyMode) {
                order.insert(.corp, at: strategyIndex + 1)
            } else {
                order.append(.corp)
            }
            insertedFromNew.append(.corp)
        }
        order.append(contentsOf: newCards.filter { !insertedFromNew.contains($0) })
        await SharedPreferences.dashboardCardOrder.set(order.map(\.rawValue))
        return order
    }

    private func migrateCardName(_ name: String) -> String {
        switch name {
        case "traffic":
            return "uploadTraffic"
        case "trafficTotal":
            return "downloadTraffic"
        default:
            return name
        }
    }

    private func saveEnabledCards() async {
        await SharedPreferences.enabledDashboardCards.set(enabledCards.map(\.rawValue))
    }

    private func saveCardOrder() async {
        await SharedPreferences.dashboardCardOrder.set(cardOrder.map(\.rawValue))
    }

    private func insertInOrder(_ card: DashboardCard, into cards: [DashboardCard]) -> [DashboardCard] {
        guard let cardIndex = cardOrder.firstIndex(of: card) else {
            return cards + [card]
        }

        let insertIndex = cards.filter { enabledCard in
            guard let enabledIndex = cardOrder.firstIndex(of: enabledCard) else { return false }
            return enabledIndex < cardIndex
        }.count

        var result = cards
        result.insert(card, at: insertIndex)
        return result
    }
}
