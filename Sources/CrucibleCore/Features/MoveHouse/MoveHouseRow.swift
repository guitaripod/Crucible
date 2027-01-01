import Foundation

/// A row of Move House where its list stands beside the two servers, on a television and on a desk.
package struct MoveHouseRow: Hashable, Sendable {
    package enum Kind: Hashable, Sendable {
        case action(MoveHouseModel.Action)
        case from, to, turnAround
        case belonging(Belonging)
        case behind, guesses
        /// Both servers hear of everything from now on.
        case inStep
    }

    package let kind: Kind
    package let title: String
    package var subtitle: String?
    package var value: String?
    package let symbol: String
    package var isEnabled = true
    /// Whether what the row stands for comes along; nil where there is nothing to choose.
    package var isOn: Bool?
    /// Whether pressing it opens something.
    package var opens = false

    /// The likeliest thing to do keeps one name, so the focus stays on it while it turns from Move into Stop.
    package var id: String {
        switch kind {
        case .action(let action): isFirst ? "moveHouse.action" : "moveHouse.action.\(action.rawValue)"
        case .from: "moveHouse.from"
        case .to: "moveHouse.to"
        case .turnAround: "moveHouse.turnAround"
        case .belonging(let what): "moveHouse.\(what.rawValue)"
        case .behind: "moveHouse.behind"
        case .guesses: "moveHouse.guesses"
        case .inStep: "moveHouse.inStep"
        }
    }

    fileprivate var isFirst = false
}

extension MoveHouseModel {
    /// Everything there is to do and to choose, the next thing to do first.
    package var rows: [MoveHouseRow] {
        var rows = actions.enumerated().map { row(for: $1, isFirst: $0 == 0) }
        if let isInStep { rows.append(MoveHouseRow(kind: .inStep, title: InStepCopy.afterMove, subtitle: InStepCopy.afterMoveDetail, symbol: InStepCopy.symbol, isOn: isInStep)) }
        if new != nil {
            rows.append(MoveHouseRow(kind: .from, title: MoveHouseCopy.from, value: old?.name, symbol: "house", isEnabled: !isMoving, opens: !isMoving))
            rows.append(MoveHouseRow(kind: .to, title: MoveHouseCopy.to, value: new?.name, symbol: "house.fill", isEnabled: !isMoving, opens: !isMoving))
            if !isMoving { rows.append(MoveHouseRow(kind: .turnAround, title: MoveHouseCopy.turnAround, symbol: "arrow.up.arrow.down")) }
        }
        rows += belongings.map { what, count, isTaken in
            MoveHouseRow(kind: .belonging(what), title: MoveHouseCopy.name(of: what), subtitle: count.formatted(), symbol: MoveHouseCopy.symbol(of: what), isEnabled: stage == .ready, isOn: isTaken)
        }
        guard let plan else { return rows }
        if !behind.isEmpty {
            rows.append(MoveHouseRow(kind: .behind, title: MoveHouseCopy.staysBehind, value: behind.count.formatted(), symbol: "minus.circle", opens: true))
        }
        if !plan.guesses.isEmpty {
            rows.append(MoveHouseRow(kind: .guesses, title: MoveHouseCopy.foundByName, value: plan.guesses.count.formatted(), symbol: "character.magnify", opens: true))
        }
        return rows
    }

    /// What the old server alone will have.
    package var behind: [MoveHouseCopy.Line] {
        guard let plan, let new else { return [] }
        return MoveHouseCopy.behind(plan, to: new)
    }

    private func row(for action: Action, isFirst: Bool) -> MoveHouseRow {
        MoveHouseRow(kind: .action(action), title: MoveHouseCopy.title(of: action, in: self), symbol: action.symbol, isEnabled: action != .move || isReady, opens: action == .signIn, isFirst: isFirst)
    }

    package func row(_ id: String) -> MoveHouseRow? { rows.first { $0.id == id } }
}

private extension MoveHouseModel.Action {
    var symbol: String {
        switch self {
        case .signIn: "plus"
        case .move: "arrow.right.circle"
        case .stop: "stop.circle"
        case .again: "arrow.clockwise"
        case .open: "checkmark.circle"
        }
    }
}
