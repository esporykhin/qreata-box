import Foundation

public struct EditHistory {
    private var past: [EditState] = []
    private var future: [EditState] = []
    public private(set) var current: EditState
    private let maxDepth = 100

    public init(initial: EditState) { current = initial }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public mutating func push(_ state: EditState) {
        guard state != current else { return }
        past.append(current)
        if past.count > maxDepth { past.removeFirst() }
        current = state
        future = []
    }

    public mutating func undo() -> EditState? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        current = previous
        return current
    }

    public mutating func redo() -> EditState? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        current = next
        return current
    }
}
