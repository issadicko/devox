import Foundation

/// Des copies à coller une par une, dans l'ordre où elles ont été ajoutées.
public struct PasteSeries: Equatable {
    public private(set) var items: [ClipItem] = []
    /// Nombre d'éléments déjà collés.
    public private(set) var position = 0
    /// Chaque nouvelle copie rejoint la série.
    public private(set) var isCollecting = false

    public init() {}

    public var remaining: Int { items.count - position }
    public var isActive: Bool { isCollecting || remaining > 0 }

    public mutating func startCollecting() { self = PasteSeries(); isCollecting = true }
    public mutating func stopCollecting() { isCollecting = false }
    public mutating func clear() { self = PasteSeries() }

    /// Copier deux fois la même valeur l'ajoute deux fois : deux champs peuvent la demander.
    public mutating func collect(_ item: ClipItem) { if isCollecting { items.append(item) } }

    /// Ajoute ou retire une copie choisie à la main.
    public mutating func toggle(_ item: ClipItem) {
        // Une série déjà entamée ne se modifie pas : on en commence une autre.
        if position > 0 { let collecting = isCollecting; self = PasteSeries(); isCollecting = collecting }
        if let index = items.firstIndex(where: { $0.id == item.id }) { items.remove(at: index) } else { items.append(item) }
    }

    /// Rang d'une copie dans la série, à partir de 1. `nil` si elle est absente ou déjà collée.
    public func rank(of id: UUID) -> Int? { items[position...].firstIndex { $0.id == id }.map { $0 + 1 } }

    /// Donne l'élément suivant. La collecte s'arrête au premier collage.
    public mutating func next() -> ClipItem? {
        isCollecting = false
        guard position < items.count else { return nil }
        position += 1
        return items[position - 1]
    }
}
