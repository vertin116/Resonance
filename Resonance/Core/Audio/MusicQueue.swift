import Foundation
import SwiftUI

enum PlayMode: String, Codable, CaseIterable {
    case ordered, shuffle, one, all
    var title: String {
        switch self {
        case .ordered: "顺序播放"
        case .shuffle: "随机播放"
        case .one: "单曲循环"
        case .all: "列表循环"
        }
    }
    var icon: String {
        switch self {
        case .ordered: "arrow.right"
        case .shuffle: "shuffle"
        case .one: "repeat.1"
        case .all: "repeat"
        }
    }
}

struct MusicQueue: Codable {
    struct Entry: Identifiable, Codable, Equatable {
        let id: UUID
        let track: UUID
    }
    private(set) var order: [Entry] = []
    private var original: [Entry] = []
    private(set) var index = 0
    private(set) var mode: PlayMode = .ordered
    var current: Entry? { order.indices.contains(index) ? order[index] : nil }

    init(_ ids: [UUID] = [], at start: Int = 0, mode: PlayMode = .ordered) {
        original = ids.map { Entry(id: UUID(), track: $0) }
        order = original
        index = order.indices.contains(start) ? start : 0
        change(mode)
    }

    mutating func change(_ value: PlayMode) {
        let item = current
        mode = value
        order = original
        if let item, value == .shuffle {
            order = [item] + original.filter { $0 != item }.shuffled()
        }
        index = order.firstIndex(where: { $0 == item }) ?? 0
    }

    mutating func select(_ position: Int) {
        if order.indices.contains(position) { index = position }
    }

    mutating func prune(_ keep: (UUID) -> Bool) {
        let item = current
        order.removeAll { !keep($0.track) }
        let live = Set(order.map(\.id))
        original.removeAll { !live.contains($0.id) }
        index = order.firstIndex(where: { $0 == item }) ?? min(index, max(0, order.count - 1))
    }

    var upcoming: [Entry] { Array(order.dropFirst(index + 1)) }

    mutating func enqueue(_ id: UUID, next: Bool) {
        let entry = Entry(id: UUID(), track: id)
        let natural = original.firstIndex { $0.id == current?.id }
        original.insert(entry, at: next ? (natural.map { $0 + 1 } ?? original.count) : original.count)
        order.insert(entry, at: next ? min(index + 1, order.count) : order.count)
    }

    mutating func removeUpcoming(_ offsets: IndexSet) {
        let items = upcoming
        let removed = Set(offsets.filter { items.indices.contains($0) }.map { items[$0].id })
        order.removeAll { removed.contains($0.id) }
        original.removeAll { removed.contains($0.id) }
    }

    mutating func moveUpcoming(_ offsets: IndexSet, to destination: Int) {
        var items = upcoming
        guard destination <= items.count, destination >= 0,
              offsets.allSatisfy({ items.indices.contains($0) }) else { return }
        items.move(fromOffsets: offsets, toOffset: destination)
        order = Array(order.prefix(index + 1)) + items
        if mode != .shuffle { original = order }
    }

    mutating func advance(back: Bool = false, natural: Bool = false) -> Bool {
        guard !order.isEmpty else { return false }
        if natural && mode == .one { return true }
        let next = index + (back ? -1 : 1)
        if order.indices.contains(next) { index = next; return true }
        guard mode == .all || !natural else { return false }
        index = back ? order.count - 1 : 0
        return true
    }
}
