import Foundation

// MARK: - Presets & Density Configuration

public struct BoardPreset: Identifiable, Hashable, Codable {
    public let id: String
    public let name: String
    public let rows: Int
    public let cols: Int
    public let mines: Int

    public init(id: String, name: String, rows: Int, cols: Int, mines: Int) {
        self.id = id
        self.name = name
        self.rows = rows
        self.cols = cols
        self.mines = mines
    }

    public static let beginner = BoardPreset(id: "beginner", name: "初级", rows: 9, cols: 9, mines: 10)
    public static let intermediate = BoardPreset(id: "intermediate", name: "中级", rows: 16, cols: 16, mines: 40)
    public static let expert = BoardPreset(id: "expert", name: "高级", rows: 16, cols: 30, mines: 99)
    public static let expertPortrait = BoardPreset(id: "expert_portrait", name: "竖屏高级", rows: 30, cols: 16, mines: 99)

    public static let standardList: [BoardPreset] = [
        .beginner, .intermediate, .expert, .expertPortrait
    ]
}

public enum DensityMode: String, CaseIterable, Identifiable {
    case classic = "classic"
    case easy = "easy"
    case medium = "medium"
    case hard = "hard"
    case manual = "manual"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .classic: return "传统自动"
        case .easy: return "轻松 (~12.3%)"
        case .medium: return "标准 (~15.6%)"
        case .hard: return "硬核 (~20.6%)"
        case .manual: return "手动指定"
        }
    }
}

// MARK: - Dynamic Bitset for Exact Global Mine-Count DP (Arbitrary Mine Counts)

private struct MineCountBitset {
    var words: [UInt64]
    let maxBit: Int

    init(maxBit: Int) {
        self.maxBit = max(0, maxBit)
        let wordCount = (self.maxBit >> 6) + 1
        self.words = Array(repeating: 0, count: wordCount)
    }

    static func single(_ bit: Int, maxBit: Int) -> MineCountBitset {
        var bs = MineCountBitset(maxBit: maxBit)
        bs.set(bit)
        return bs
    }

    mutating func set(_ bit: Int) {
        guard bit >= 0 && bit <= maxBit else { return }
        words[bit >> 6] |= (1 &<< (bit & 63))
    }

    func contains(_ bit: Int) -> Bool {
        guard bit >= 0 && bit <= maxBit else { return false }
        return (words[bit >> 6] & (1 &<< (bit & 63))) != 0
    }

    var isEmpty: Bool {
        for w in words where w != 0 { return false }
        return true
    }

    func intersects(_ other: MineCountBitset) -> Bool {
        let count = min(words.count, other.words.count)
        for i in 0..<count {
            if (words[i] & other.words[i]) != 0 { return true }
        }
        return false
    }

    func intersectsRange(lo: Int, hi: Int) -> Bool {
        let clampedLo = max(0, lo)
        let clampedHi = min(maxBit, hi)
        if clampedLo > clampedHi { return false }
        for b in clampedLo...clampedHi {
            if contains(b) { return true }
        }
        return false
    }

    func convolved(with other: MineCountBitset, maxVal: Int) -> MineCountBitset {
        var res = MineCountBitset(maxBit: maxVal)
        let wordCount = res.words.count
        for wi in 0..<other.words.count {
            var w = other.words[wi]
            while w != 0 {
                let tz = w.trailingZeroBitCount
                let shift = (wi << 6) + tz
                w &= w &- 1
                if shift > maxVal { break }

                let wordShift = shift >> 6
                let bitShift = shift & 63
                for ai in 0..<words.count {
                    let aw = words[ai]
                    if aw == 0 { continue }
                    let dst = ai + wordShift
                    if dst >= wordCount { break }
                    if bitShift == 0 {
                        res.words[dst] |= aw
                    } else {
                        res.words[dst] |= (aw &<< bitShift)
                        if dst + 1 < wordCount {
                            res.words[dst + 1] |= (aw &>> (64 - bitShift))
                        }
                    }
                }
            }
        }
        // Mask excess high bits beyond maxVal
        let topBit = maxVal & 63
        if topBit < 63 && !res.words.isEmpty {
            let mask: UInt64 = (1 &<< (topBit + 1)) &- 1
            res.words[wordCount - 1] &= mask
        }
        return res
    }
}

// MARK: - Deduction & Generation Result Models

public enum DeductionRule: String {
    case singleSafe = "single_safe"
    case singleMine = "single_mine"
    case singleBoth = "single_both"
    case subsetDiff = "subset_diff"
    case cspLocal = "csp_local"
    case globalCount = "global_count"
    case globalZero = "global_zero"
    case globalAllMines = "global_all_mines"

    public var title: String {
        switch self {
        case .singleSafe: return "单格规则 · 确定安全"
        case .singleMine, .singleBoth: return "单格规则 · 确定是雷"
        case .subsetDiff: return "相邻差分推理"
        case .cspLocal: return "局部组合逻辑"
        case .globalCount, .globalZero, .globalAllMines: return "剩余总雷数推演"
        }
    }

    public var explanationPrefix: String {
        switch self {
        case .singleSafe: return "高亮数字周围的雷已全部标齐"
        case .singleMine, .singleBoth: return "高亮数字剩余未翻格数正好等于剩余雷数"
        case .subsetDiff: return "对比高亮的两个相邻数字的共享区域与差集"
        case .cspLocal: return "枚举高亮边界数字的所有合法布雷组合后发现"
        case .globalCount: return "结合高亮边界约束与盘面剩余总雷数推算"
        case .globalZero: return "盘面所有地雷已全部确定"
        case .globalAllMines: return "剩余未翻开格子数恰好等于剩余雷数"
        }
    }
}

public struct LogicalStep {
    public let tier: Int
    public let rule: DeductionRule
    public let safes: [Int]
    public let mines: [Int]
    public let clues: [Int]
    public let contradiction: Bool
    public let capped: Bool
}

public enum HintKind {
    case deduction
    case wrongFlag
    case flagConflict
}

public struct LogicalHint: Equatable {
    public let kind: HintKind
    public let title: String
    public let message: String
    public let clues: [Int]
    public let safes: [Int]
    public let mines: [Int]
    public let badFlags: [Int]
}

public struct SolveResult {
    public let solved: Bool
    public let solvedCount: Int
    public let revealedCount: Int
    public let deducedMines: Int
    public let state: [UInt8]
    public let adj: [UInt8]
    public let frontierUnknowns: [Int]
    public let deepUnknowns: [Int]
    public let maxTierUsed: Int
    public let steps: Int
}

public struct GeneratedBoard {
    public let mines: [Bool]
    public let adj: [UInt8]
    public let verifiedNoGuess: Bool
    public let maxTierUsed: Int
    public let steps: Int
    public let solves: Int
    public let elapsedMs: Double
}

public struct SmartDoubleTapPlan {
    /// Cells directly opened by double-tapping the anchor cell
    public let directTargets: [Int]
    /// Whether this move was triggered by user's flags matching adj[anchor] (honest chord)
    /// vs purely local logical deduction around anchor
    public let isFlagChord: Bool
    /// Additional safe cells that can be cleanly swept in connected flag-satisfied region
    public let cascadeSeeded: Bool
}

// MARK: - Core No-Guess Minesweeper Engine

public enum MinesweeperEngine {

    public static func maxRecommendedMines(rows: Int, cols: Int) -> Int {
        let area = rows * cols
        let byOpening = max(1, area - 9)
        let byDensity = max(1, Int(Double(area) * 0.25))
        return min(byOpening, byDensity)
    }

    public static func recommendedMines(rows: Int, cols: Int, densityMode: DensityMode = .classic) -> Int {
        let area = Double(rows * cols)
        let ratio: Double
        switch densityMode {
        case .easy:
            ratio = 10.0 / 81.0
        case .medium:
            ratio = 40.0 / 256.0
        case .hard:
            ratio = 99.0 / 480.0
        case .classic, .manual:
            if area <= 81.0 {
                ratio = 10.0 / 81.0
            } else if area <= 256.0 {
                let t = (area - 81.0) / (256.0 - 81.0)
                ratio = (10.0 / 81.0) * (1.0 - t) + (40.0 / 256.0) * t
            } else if area <= 480.0 {
                let t = (area - 256.0) / (480.0 - 256.0)
                ratio = (40.0 / 256.0) * (1.0 - t) + (99.0 / 480.0) * t
            } else {
                ratio = 99.0 / 480.0
            }
        }
        let maxSafe = maxRecommendedMines(rows: rows, cols: cols)
        return max(1, min(maxSafe, Int((area * ratio).rounded())))
    }

    public static func buildNeighbors(rows: Int, cols: Int) -> [[Int]] {
        let n = rows * cols
        var result = Array(repeating: [Int](), count: n)
        for r in 0..<rows {
            for c in 0..<cols {
                var list: [Int] = []
                list.reserveCapacity(8)
                for dr in -1...1 {
                    let nr = r + dr
                    if nr < 0 || nr >= rows { continue }
                    for dc in -1...1 {
                        if dr == 0 && dc == 0 { continue }
                        let nc = c + dc
                        if nc < 0 || nc >= cols { continue }
                        list.append(nr * cols + nc)
                    }
                }
                result[r * cols + c] = list
            }
        }
        return result
    }

    public static func computeAdjacency(mines: [Bool], neighbors: [[Int]]) -> [UInt8] {
        let n = mines.count
        var adj = Array(repeating: UInt8(0), count: n)
        for i in 0..<n {
            if mines[i] {
                adj[i] = 9
                continue
            }
            var cnt: UInt8 = 0
            for nb in neighbors[i] {
                if mines[nb] { cnt &+= 1 }
            }
            adj[i] = cnt
        }
        return adj
    }

    // MARK: - Internal Active Constraint & Component CSP

    private struct ActiveConstraint {
        let cell: Int
        let rem: Int
        let unknowns: [Int]
    }

    private struct CellGroup {
        var cells: [Int]
        let localCs: [Int]
        var cap: Int { cells.count }
    }

    private struct ComponentCSPResult {
        let capped: Bool
        let contradiction: Bool
        let groups: [CellGroup]
        let mineMask: MineCountBitset
        let canZeroMask: [MineCountBitset]
        let canOneMask: [MineCountBitset]
        let maxCap: Int
    }

    private static func solveComponentCSP(
        compConstraints: [Int],
        compUnknowns: [Int],
        activeConstraints: [ActiveConstraint],
        cellToConstraints: [Int: [Int]],
        remTotalMines: Int,
        maxNodes: Int
    ) -> ComponentCSPResult {
        let numC = compConstraints.count
        var globalToLocalC: [Int: Int] = [:]
        globalToLocalC.reserveCapacity(numC)
        for i in 0..<numC {
            globalToLocalC[compConstraints[i]] = i
        }

        // Group symmetric cells sharing identical active constraints
        var sigToGroup: [[Int]: Int] = [:]
        var rawGroups: [CellGroup] = []
        for u in compUnknowns {
            let cs = cellToConstraints[u] ?? []
            var localCs = cs.compactMap { globalToLocalC[$0] }
            localCs.sort()
            if let gIdx = sigToGroup[localCs] {
                rawGroups[gIdx].cells.append(u)
            } else {
                sigToGroup[localCs] = rawGroups.count
                rawGroups.append(CellGroup(cells: [u], localCs: localCs))
            }
        }

        let numG = rawGroups.count
        var cToRawG = Array(repeating: [Int](), count: numC)
        for g in 0..<numG {
            for c in rawGroups[g].localCs {
                cToRawG[c].append(g)
            }
        }

        // Frontier-connected variable ordering (close constraints as early as possible)
        var startG = 0
        for g in 1..<numG {
            if rawGroups[g].localCs.count > rawGroups[startG].localCs.count {
                startG = g
            }
        }

        var orderedIdx: [Int] = []
        orderedIdx.reserveCapacity(numG)
        var addedG = Array(repeating: false, count: numG)
        var closedCount = cToRawG.map { $0.count }
        var activeC = Array(repeating: false, count: numC)

        addedG[startG] = true
        orderedIdx.append(startG)
        for c in rawGroups[startG].localCs {
            activeC[c] = true
            closedCount[c] -= 1
        }

        while orderedIdx.count < numG {
            var bestG = -1
            var bestScore = -1e9
            for g in 0..<numG {
                if addedG[g] { continue }
                var score = 0.0
                for c in rawGroups[g].localCs {
                    if closedCount[c] == 1 {
                        score += 100.0
                    } else if activeC[c] {
                        score += 20.0
                    } else {
                        score += 1.0
                    }
                }
                score -= Double(rawGroups[g].cap) * 0.5
                if score > bestScore {
                    bestScore = score
                    bestG = g
                }
            }
            addedG[bestG] = true
            orderedIdx.append(bestG)
            for c in rawGroups[bestG].localCs {
                activeC[c] = true
                closedCount[c] -= 1
            }
        }

        let groups = orderedIdx.map { rawGroups[$0] }
        let caps = groups.map { $0.cap }
        let groupCs = groups.map { $0.localCs }
        var cRemNeeded = compConstraints.map { activeConstraints[$0].rem }
        var cRemCap = compConstraints.map { activeConstraints[$0].unknowns.count }

        let maxCap = compUnknowns.count
        let bitLimit = min(maxCap, remTotalMines)
        var assignment = Array(repeating: 0, count: numG)
        var mineMask = MineCountBitset(maxBit: bitLimit)
        var canZeroMask = Array(repeating: MineCountBitset(maxBit: bitLimit), count: numG)
        var canOneMask = Array(repeating: MineCountBitset(maxBit: bitLimit), count: numG)

        var nodes = 0
        var capped = false
        var totalSolutions = 0

        func dfs(_ gIdx: Int, _ curMines: Int) {
            if capped { return }
            nodes += 1
            if nodes > maxNodes {
                capped = true
                return
            }
            if gIdx == numG {
                totalSolutions += 1
                mineMask.set(curMines)
                for g in 0..<numG {
                    let val = assignment[g]
                    if val < caps[g] { canZeroMask[g].set(curMines) }
                    if val > 0 { canOneMask[g].set(curMines) }
                }
                return
            }

            let cap = caps[gIdx]
            let lcs = groupCs[gIdx]

            var lo = 0
            var hi = min(cap, remTotalMines - curMines)
            for c in lcs {
                let otherCap = cRemCap[c] - cap
                let needed = cRemNeeded[c]
                let minForC = needed - otherCap
                if minForC > lo { lo = minForC }
                if needed < hi { hi = needed }
            }
            if lo > hi { return }

            for c in lcs { cRemCap[c] -= cap }
            for val in lo...hi {
                assignment[gIdx] = val
                for c in lcs { cRemNeeded[c] -= val }
                dfs(gIdx + 1, curMines + val)
                for c in lcs { cRemNeeded[c] += val }
                if capped { break }
            }
            for c in lcs { cRemCap[c] += cap }
        }

        dfs(0, 0)

        if capped {
            return ComponentCSPResult(
                capped: true, contradiction: false, groups: groups,
                mineMask: MineCountBitset(maxBit: bitLimit),
                canZeroMask: canZeroMask, canOneMask: canOneMask, maxCap: maxCap
            )
        }
        if totalSolutions == 0 {
            return ComponentCSPResult(
                capped: false, contradiction: true, groups: groups,
                mineMask: mineMask, canZeroMask: canZeroMask, canOneMask: canOneMask, maxCap: maxCap
            )
        }
        return ComponentCSPResult(
            capped: false, contradiction: false, groups: groups,
            mineMask: mineMask, canZeroMask: canZeroMask, canOneMask: canOneMask, maxCap: maxCap
        )
    }

    // MARK: - Sound Single-Step Logical Solver

    public static func findLogicalStep(
        state: [UInt8],
        adj: [UInt8],
        neighbors: [[Int]],
        totalMines: Int,
        maxNodes: Int = 12000,
        explain: Bool = false,
        maxTier: Int = 3
    ) -> LogicalStep? {
        let n = state.count
        var revealedCount = 0
        var knownMines = 0
        var activeConstraints: [ActiveConstraint] = []
        var cellToConstraints: [Int: [Int]] = [:]

        for i in 0..<n {
            let s = state[i]
            if s == 2 {
                knownMines += 1
            } else if s == 1 {
                revealedCount += 1
                var adjMines = 0
                var unknowns: [Int] = []
                for u in neighbors[i] {
                    let us = state[u]
                    if us == 2 {
                        adjMines += 1
                    } else if us == 0 {
                        unknowns.append(u)
                    }
                }
                if !unknowns.isEmpty {
                    let rem = Int(adj[i]) - adjMines
                    if rem < 0 || rem > unknowns.count {
                        return LogicalStep(tier: 1, rule: .singleSafe, safes: [], mines: [], clues: [i], contradiction: true, capped: false)
                    }
                    if explain {
                        if rem == 0 {
                            return LogicalStep(tier: 1, rule: .singleSafe, safes: unknowns, mines: [], clues: [i], contradiction: false, capped: false)
                        }
                        if rem == unknowns.count {
                            return LogicalStep(tier: 1, rule: .singleMine, safes: [], mines: unknowns, clues: [i], contradiction: false, capped: false)
                        }
                    }
                    let cIdx = activeConstraints.count
                    activeConstraints.append(ActiveConstraint(cell: i, rem: rem, unknowns: unknowns))
                    for u in unknowns {
                        cellToConstraints[u, default: []].append(cIdx)
                    }
                }
            }
        }

        if !explain {
            var safeSet = Set<Int>()
            var mineSet = Set<Int>()
            var clueList: [Int] = []
            for c in activeConstraints {
                if c.rem == 0 {
                    clueList.append(c.cell)
                    for u in c.unknowns { safeSet.insert(u) }
                } else if c.rem == c.unknowns.count {
                    clueList.append(c.cell)
                    for u in c.unknowns { mineSet.insert(u) }
                }
            }
            if !safeSet.isEmpty || !mineSet.isEmpty {
                let rule: DeductionRule = (!safeSet.isEmpty && !mineSet.isEmpty) ? .singleBoth : (!safeSet.isEmpty ? .singleSafe : .singleMine)
                return LogicalStep(
                    tier: 1, rule: rule,
                    safes: Array(safeSet), mines: Array(mineSet),
                    clues: clueList, contradiction: false, capped: false
                )
            }
        }

        let remTotalMines = totalMines - knownMines
        let totalUnknown = n - revealedCount - knownMines
        if totalUnknown == 0 { return nil }
        if remTotalMines < 0 || remTotalMines > totalUnknown {
            return LogicalStep(tier: 1, rule: .globalCount, safes: [], mines: [], clues: [], contradiction: true, capped: false)
        }
        if remTotalMines == 0 {
            let safes = (0..<n).filter { state[$0] == 0 }
            return LogicalStep(tier: 1, rule: .globalZero, safes: safes, mines: [], clues: [], contradiction: false, capped: false)
        }
        if remTotalMines == totalUnknown {
            let mines = (0..<n).filter { state[$0] == 0 }
            return LogicalStep(tier: 1, rule: .globalAllMines, safes: [], mines: mines, clues: [], contradiction: false, capped: false)
        }

        // Tier 2: Pairwise Subset / Difference Rule
        if maxTier >= 2 && activeConstraints.count >= 2 {
            var seenPairs = Set<Int64>()
            var safeSet = Set<Int>()
            var mineSet = Set<Int>()
            var clueSet = Set<Int>()

            for cIndices in cellToConstraints.values {
                let len = cIndices.count
                if len < 2 { continue }
                for a in 0..<len {
                    for b in (a + 1)..<len {
                        let iA = cIndices[a]
                        let iB = cIndices[b]
                        let loIdx = min(iA, iB)
                        let hiIdx = max(iA, iB)
                        let key = (Int64(loIdx) << 32) | Int64(hiIdx)
                        if !seenPairs.insert(key).inserted { continue }

                        let cA = activeConstraints[iA]
                        let cB = activeConstraints[iB]
                        let aOnly = cA.unknowns.filter { !cB.unknowns.contains($0) }
                        let bOnly = cB.unknowns.filter { !cA.unknowns.contains($0) }
                        if aOnly.isEmpty && bOnly.isEmpty { continue }

                        let diff = cA.rem - cB.rem
                        if diff == aOnly.count {
                            if explain {
                                return LogicalStep(tier: 2, rule: .subsetDiff, safes: bOnly, mines: aOnly, clues: [cA.cell, cB.cell], contradiction: false, capped: false)
                            }
                            for u in aOnly { mineSet.insert(u) }
                            for u in bOnly { safeSet.insert(u) }
                            clueSet.insert(cA.cell)
                            clueSet.insert(cB.cell)
                        } else if -diff == bOnly.count {
                            if explain {
                                return LogicalStep(tier: 2, rule: .subsetDiff, safes: aOnly, mines: bOnly, clues: [cA.cell, cB.cell], contradiction: false, capped: false)
                            }
                            for u in bOnly { mineSet.insert(u) }
                            for u in aOnly { safeSet.insert(u) }
                            clueSet.insert(cA.cell)
                            clueSet.insert(cB.cell)
                        }
                    }
                }
            }

            if !safeSet.isEmpty || !mineSet.isEmpty {
                return LogicalStep(
                    tier: 2, rule: .subsetDiff,
                    safes: Array(safeSet), mines: Array(mineSet),
                    clues: Array(clueSet), contradiction: false, capped: false
                )
            }
        }

        // Tier 3: Connected-Component Exact CSP + Global Mine-Count Coupling
        if maxTier < 3 || activeConstraints.isEmpty { return nil }

        var visitedC = Array(repeating: false, count: activeConstraints.count)
        var visitedU = Set<Int>()
        var components: [(constraints: [Int], unknowns: [Int])] = []

        for i in 0..<activeConstraints.count {
            if visitedC[i] { continue }
            var compC: [Int] = []
            var compU: [Int] = []
            var stack = [i]
            visitedC[i] = true
            while let ci = stack.popLast() {
                compC.append(ci)
                for u in activeConstraints[ci].unknowns {
                    if visitedU.insert(u).inserted {
                        compU.append(u)
                        if let adjCs = cellToConstraints[u] {
                            for nci in adjCs where !visitedC[nci] {
                                visitedC[nci] = true
                                stack.append(nci)
                            }
                        }
                    }
                }
            }
            components.append((compC, compU))
        }

        var compResults: [ComponentCSPResult] = []
        compResults.reserveCapacity(components.count)
        var anyCapped = false
        var localSafeSet = Set<Int>()
        var localMineSet = Set<Int>()
        var localClueSet = Set<Int>()

        for comp in components {
            let res = solveComponentCSP(
                compConstraints: comp.constraints,
                compUnknowns: comp.unknowns,
                activeConstraints: activeConstraints,
                cellToConstraints: cellToConstraints,
                remTotalMines: remTotalMines,
                maxNodes: maxNodes
            )
            if res.contradiction {
                return LogicalStep(
                    tier: 3, rule: .cspLocal, safes: [], mines: [],
                    clues: comp.constraints.map { activeConstraints[$0].cell },
                    contradiction: true, capped: false
                )
            }
            compResults.append(res)
            if res.capped {
                anyCapped = true
                continue
            }

            var foundHere = false
            var hereSafes: [Int] = []
            var hereMines: [Int] = []
            for g in 0..<res.groups.count {
                let canZero = res.canZeroMask[g].intersects(res.mineMask)
                let canOne = res.canOneMask[g].intersects(res.mineMask)
                if !canOne && canZero {
                    foundHere = true
                    for c in res.groups[g].cells {
                        localSafeSet.insert(c)
                        hereSafes.append(c)
                    }
                } else if !canZero && canOne {
                    foundHere = true
                    for c in res.groups[g].cells {
                        localMineSet.insert(c)
                        hereMines.append(c)
                    }
                }
            }
            if foundHere {
                let compClues = comp.constraints.map { activeConstraints[$0].cell }
                if explain {
                    return LogicalStep(tier: 3, rule: .cspLocal, safes: hereSafes, mines: hereMines, clues: compClues, contradiction: false, capped: false)
                }
                for cl in compClues { localClueSet.insert(cl) }
            }
        }

        if !localSafeSet.isEmpty || !localMineSet.isEmpty {
            return LogicalStep(
                tier: 3, rule: .cspLocal,
                safes: Array(localSafeSet), mines: Array(localMineSet),
                clues: Array(localClueSet), contradiction: false, capped: anyCapped
            )
        }

        // Global mine-count coupling (only when all components solved exhaustively)
        if !anyCapped && !compResults.isEmpty {
            let m = compResults.count
            let frontierCount = visitedU.count
            let outsideCount = totalUnknown - frontierCount

            var prefix = Array(repeating: MineCountBitset(maxBit: remTotalMines), count: m)
            var suffix = Array(repeating: MineCountBitset(maxBit: remTotalMines), count: m)
            prefix[0] = MineCountBitset.single(0, maxBit: remTotalMines)
            if m > 1 {
                for i in 1..<m {
                    prefix[i] = prefix[i - 1].convolved(with: compResults[i - 1].mineMask, maxVal: remTotalMines)
                }
            }
            suffix[m - 1] = MineCountBitset.single(0, maxBit: remTotalMines)
            if m > 1 {
                for i in stride(from: m - 2, through: 0, by: -1) {
                    suffix[i] = suffix[i + 1].convolved(with: compResults[i + 1].mineMask, maxVal: remTotalMines)
                }
            }

            let totalFrontMask = prefix[m - 1].convolved(with: compResults[m - 1].mineMask, maxVal: remTotalMines)
            let minF = max(0, remTotalMines - outsideCount)
            let maxF = remTotalMines

            var feasibleFrontMask = MineCountBitset(maxBit: remTotalMines)
            if minF <= maxF {
                for f in minF...maxF where totalFrontMask.contains(f) {
                    feasibleFrontMask.set(f)
                }
            }
            if feasibleFrontMask.isEmpty {
                return LogicalStep(tier: 3, rule: .globalCount, safes: [], mines: [], clues: [], contradiction: true, capped: false)
            }

            var globalSafes = Set<Int>()
            var globalMines = Set<Int>()
            var globalClues = Set<Int>()

            if outsideCount > 0 {
                var canOutsideHaveMine = false
                var canOutsideHaveSafe = false
                for f in minF...maxF where feasibleFrontMask.contains(f) {
                    let outMines = remTotalMines - f
                    if outMines > 0 { canOutsideHaveMine = true }
                    if outMines < outsideCount { canOutsideHaveSafe = true }
                }
                if !canOutsideHaveMine {
                    for i in 0..<n where state[i] == 0 && !visitedU.contains(i) {
                        globalSafes.insert(i)
                    }
                } else if !canOutsideHaveSafe {
                    for i in 0..<n where state[i] == 0 && !visitedU.contains(i) {
                        globalMines.insert(i)
                    }
                }
            }

            for i in 0..<m {
                let res = compResults[i]
                let otherMask = prefix[i].convolved(with: suffix[i], maxVal: remTotalMines)
                var validCompMask = MineCountBitset(maxBit: min(res.maxCap, remTotalMines))
                let upper = min(res.maxCap, remTotalMines)
                for mk in 0...upper where res.mineMask.contains(mk) {
                    let loO = max(0, minF - mk)
                    let hiO = maxF - mk
                    if otherMask.intersectsRange(lo: loO, hi: hiO) {
                        validCompMask.set(mk)
                    }
                }

                var deducedHere = false
                for g in 0..<res.groups.count {
                    let canZero = res.canZeroMask[g].intersects(validCompMask)
                    let canOne = res.canOneMask[g].intersects(validCompMask)
                    if !canOne && canZero {
                        deducedHere = true
                        for c in res.groups[g].cells { globalSafes.insert(c) }
                    } else if !canZero && canOne {
                        deducedHere = true
                        for c in res.groups[g].cells { globalMines.insert(c) }
                    }
                }
                if deducedHere {
                    for ci in components[i].constraints {
                        globalClues.insert(activeConstraints[ci].cell)
                    }
                }
            }

            if !globalSafes.isEmpty || !globalMines.isEmpty {
                if globalClues.isEmpty {
                    for ac in activeConstraints { globalClues.insert(ac.cell) }
                }
                return LogicalStep(
                    tier: 3, rule: .globalCount,
                    safes: Array(globalSafes), mines: Array(globalMines),
                    clues: Array(globalClues), contradiction: false, capped: false
                )
            }
        }

        return nil
    }

    // MARK: - Complete Board Verification Solver

    public static func solveBoard(
        mines: [Bool],
        rows: Int,
        cols: Int,
        totalMines: Int,
        startIdx: Int,
        neighbors: [[Int]]? = nil,
        maxNodes: Int = 5000
    ) -> SolveResult {
        let n = rows * cols
        let nb = neighbors ?? buildNeighbors(rows: rows, cols: cols)
        let adj = computeAdjacency(mines: mines, neighbors: nb)
        var state = Array(repeating: UInt8(0), count: n)
        var revealedCount = 0
        var deducedMines = 0
        var maxTierUsed = 1
        var steps = 0
        var queue = Array(repeating: 0, count: n)

        func revealSafe(_ idx: Int) {
            if state[idx] != 0 { return }
            assert(!mines[idx], "SOUNDNESS BUG: solver revealed a mine at \(idx)")
            var head = 0
            var tail = 0
            state[idx] = 1
            revealedCount += 1
            queue[tail] = idx
            tail += 1
            while head < tail {
                let cur = queue[head]
                head += 1
                if adj[cur] == 0 {
                    for nxt in nb[cur] where state[nxt] == 0 {
                        assert(!mines[nxt], "SOUNDNESS BUG: flood-fill hit mine at \(nxt)")
                        state[nxt] = 1
                        revealedCount += 1
                        queue[tail] = nxt
                        tail += 1
                    }
                }
            }
        }

        func markMine(_ idx: Int) {
            if state[idx] != 0 { return }
            assert(mines[idx], "SOUNDNESS BUG: solver marked safe cell \(idx) as mine")
            state[idx] = 2
            deducedMines += 1
        }

        if mines[startIdx] {
            return SolveResult(solved: false, solvedCount: 0, revealedCount: 0, deducedMines: 0, state: state, adj: adj, frontierUnknowns: [], deepUnknowns: [], maxTierUsed: 0, steps: 0)
        }

        revealSafe(startIdx)
        while revealedCount + deducedMines < n {
            guard let step = findLogicalStep(state: state, adj: adj, neighbors: nb, totalMines: totalMines, maxNodes: maxNodes),
                  !step.contradiction,
                  (!step.safes.isEmpty || !step.mines.isEmpty) else {
                break
            }
            steps += 1
            if step.tier > maxTierUsed { maxTierUsed = step.tier }
            for m in step.mines { markMine(m) }
            for s in step.safes { revealSafe(s) }
        }

        let solvedCount = revealedCount + deducedMines
        let solved = solvedCount == n
        var frontierUnknowns: [Int] = []
        var deepUnknowns: [Int] = []
        if !solved {
            for i in 0..<n where state[i] == 0 {
                var touchesRevealed = false
                for u in nb[i] where state[u] == 1 {
                    touchesRevealed = true
                    break
                }
                if touchesRevealed { frontierUnknowns.append(i) }
                else { deepUnknowns.append(i) }
            }
        }

        return SolveResult(
            solved: solved, solvedCount: solvedCount,
            revealedCount: revealedCount, deducedMines: deducedMines,
            state: state, adj: adj,
            frontierUnknowns: frontierUnknowns, deepUnknowns: deepUnknowns,
            maxTierUsed: maxTierUsed, steps: steps
        )
    }

    // MARK: - Dynamic First-Click Guaranteed No-Guess Generator

    public static func generateNoGuessBoard(
        rows: Int,
        cols: Int,
        totalMines: Int,
        startIdx: Int,
        neighbors: [[Int]]? = nil,
        maxTimeMs: Double = 2500.0,
        maxRestarts: Int = 120
    ) -> GeneratedBoard {
        let t0 = Date().timeIntervalSinceReferenceDate
        let n = rows * cols
        let nb = neighbors ?? buildNeighbors(rows: rows, cols: cols)

        var protectedMask = Array(repeating: false, count: n)
        protectedMask[startIdx] = true
        if n - (nb[startIdx].count + 1) >= totalMines {
            for u in nb[startIdx] { protectedMask[u] = true }
        }

        var allowedCells: [Int] = []
        allowedCells.reserveCapacity(n)
        for i in 0..<n where !protectedMask[i] {
            allowedCells.append(i)
        }
        let clampedMines = max(0, min(totalMines, allowedCells.count))

        func makeRandomMines() -> [Bool] {
            var mines = Array(repeating: false, count: n)
            var pool = allowedCells
            for i in 0..<clampedMines {
                let j = Int.random(in: i..<pool.count)
                pool.swapAt(i, j)
                mines[pool[i]] = true
            }
            return mines
        }

        var bestGlobalMines = makeRandomMines()
        var bestGlobalSolved = -1
        var totalSolves = 0

        for restart in 0..<maxRestarts {
            let elapsedMs = (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
            if restart > 0 && elapsedMs > maxTimeMs { break }

            var mines = makeRandomMines()
            var res = solveBoard(mines: mines, rows: rows, cols: cols, totalMines: clampedMines, startIdx: startIdx, neighbors: nb, maxNodes: 5000)
            totalSolves += 1

            if res.solved {
                return GeneratedBoard(
                    mines: mines, adj: res.adj, verifiedNoGuess: true,
                    maxTierUsed: res.maxTierUsed, steps: res.steps,
                    solves: totalSolves,
                    elapsedMs: (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
                )
            }

            if res.solvedCount > bestGlobalSolved {
                bestGlobalSolved = res.solvedCount
                bestGlobalMines = mines
            }

            var stagnation = 0
            let maxStepsPerRestart = n >= 300 ? 75 : 50

            for iter in 0..<maxStepsPerRestart {
                if (iter & 7) == 7 && (Date().timeIntervalSinceReferenceDate - t0) * 1000.0 > maxTimeMs {
                    break
                }
                let F = res.frontierUnknowns
                let D = res.deepUnknowns
                if F.isEmpty { break }

                var fMines: [Int] = []
                var fSafes: [Int] = []
                for idx in F {
                    if mines[idx] { fMines.append(idx) } else { fSafes.append(idx) }
                }
                var dMines: [Int] = []
                var dSafes: [Int] = []
                for idx in D {
                    if mines[idx] { dMines.append(idx) } else { dSafes.append(idx) }
                }

                var a = -1
                var b = -1
                let r = Double.random(in: 0..<1)

                if !D.isEmpty && r < 0.72 {
                    let canFtoD = !fMines.isEmpty && !dSafes.isEmpty
                    let canDtoF = !dMines.isEmpty && !fSafes.isEmpty
                    if canFtoD && (!canDtoF || Bool.random()) {
                        a = fMines.randomElement()!
                        b = dSafes.randomElement()!
                    } else if canDtoF {
                        a = dMines.randomElement()!
                        b = fSafes.randomElement()!
                    }
                }

                if a == -1 && !fMines.isEmpty && !fSafes.isEmpty && (!D.isEmpty ? r < 0.90 : r < 0.35) {
                    a = fMines.randomElement()!
                    b = fSafes.randomElement()!
                }

                if a == -1 {
                    var otherMines: [Int] = []
                    var otherSafes: [Int] = []
                    for idx in allowedCells where res.state[idx] != 0 {
                        if mines[idx] { otherMines.append(idx) } else { otherSafes.append(idx) }
                    }
                    let canPullIn = !otherMines.isEmpty && !fSafes.isEmpty
                    let canPushOut = !fMines.isEmpty && !otherSafes.isEmpty
                    if canPushOut && (!canPullIn || Bool.random()) {
                        a = fMines.randomElement()!
                        b = otherSafes.randomElement()!
                    } else if canPullIn {
                        a = otherMines.randomElement()!
                        b = fSafes.randomElement()!
                    } else if !fMines.isEmpty && !fSafes.isEmpty {
                        a = fMines.randomElement()!
                        b = fSafes.randomElement()!
                    }
                }

                if a == -1 || b == -1 || a == b { break }

                mines[a] = false
                mines[b] = true
                let nextRes = solveBoard(mines: mines, rows: rows, cols: cols, totalMines: clampedMines, startIdx: startIdx, neighbors: nb, maxNodes: 5000)
                totalSolves += 1

                if nextRes.solved {
                    return GeneratedBoard(
                        mines: mines, adj: nextRes.adj, verifiedNoGuess: true,
                        maxTierUsed: nextRes.maxTierUsed, steps: nextRes.steps,
                        solves: totalSolves,
                        elapsedMs: (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
                    )
                }

                if nextRes.solvedCount > bestGlobalSolved {
                    bestGlobalSolved = nextRes.solvedCount
                    bestGlobalMines = mines
                }

                let delta = nextRes.solvedCount - res.solvedCount
                var accept = false
                if delta > 0 {
                    accept = true
                    stagnation = 0
                } else if delta == 0 && stagnation < 12 && Double.random(in: 0..<1) < 0.45 {
                    accept = true
                    stagnation += 1
                } else if stagnation >= 8 && delta >= -8 && Double.random(in: 0..<1) < 0.25 {
                    accept = true
                    stagnation += 1
                } else {
                    stagnation += 1
                }

                if accept {
                    res = nextRes
                } else {
                    mines[a] = true
                    mines[b] = false
                }

                if stagnation > 22 { break }
            }
        }

        let finalRes = solveBoard(mines: bestGlobalMines, rows: rows, cols: cols, totalMines: clampedMines, startIdx: startIdx, neighbors: nb, maxNodes: 20000)
        return GeneratedBoard(
            mines: bestGlobalMines, adj: finalRes.adj, verifiedNoGuess: finalRes.solved,
            maxTierUsed: finalRes.maxTierUsed, steps: finalRes.steps,
            solves: totalSolves,
            elapsedMs: (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
        )
    }

    // MARK: - Smart Double-Tap Deduction Around a Revealed Cell

    /// Computes what should be revealed when the player double-taps an already-revealed cell `anchor`.
    /// 1. Primary: If user's adjacent flags == adj[anchor], returns all unflagged hidden neighbors (classic chord + cascade).
    /// 2. Secondary (Logical Exclusion): If user hasn't flagged every mine around `anchor`, checks whether
    ///    any unflagged hidden neighbor of `anchor` is ALREADY 100% logically proven SAFE using ONLY `anchor`
    ///    and its immediate neighboring revealed clues + consistent flags (Tier 1 & Tier 2 local exclusion).
    /// Never cheats and never opens ambiguous tiles!
    public static func planSmartDoubleTap(
        anchor: Int,
        revealed: [Bool],
        flagged: [Bool],
        adj: [UInt8],
        neighbors: [[Int]]
    ) -> SmartDoubleTapPlan? {
        guard anchor >= 0 && anchor < revealed.count, revealed[anchor], adj[anchor] > 0 else {
            return nil
        }

        let anchorNb = neighbors[anchor]
        var flagCount = 0
        var unflaggedUnknowns: [Int] = []
        for u in anchorNb where !revealed[u] {
            if flagged[u] {
                flagCount += 1
            } else {
                unflaggedUnknowns.append(u)
            }
        }
        guard !unflaggedUnknowns.isEmpty else { return nil }

        // 1. Classic flag-satisfied chord
        if flagCount == Int(adj[anchor]) {
            return SmartDoubleTapPlan(directTargets: unflaggedUnknowns, isFlagChord: true, cascadeSeeded: true)
        }

        // 2. Local logical exclusion (Tier 1/2 around anchor's immediate revealed clues)
        // Collect revealed clue cells sharing at least one unknown neighbor with anchor.
        let unknownSet = Set(unflaggedUnknowns)
        var localClues: Set<Int> = [anchor]
        for u in unflaggedUnknowns {
            for nbOfU in neighbors[u] where revealed[nbOfU] && adj[nbOfU] > 0 {
                localClues.insert(nbOfU)
            }
        }

        // Build local active constraints using ONLY consistent user flags
        // (If any local clue has flagCount > adj, abort local exclusion cleanly.)
        var localConstraints: [ActiveConstraint] = []
        for c in localClues {
            var cFlags = 0
            var cUnks: [Int] = []
            for u in neighbors[c] where !revealed[u] {
                if flagged[u] { cFlags += 1 }
                else { cUnks.append(u) }
            }
            let rem = Int(adj[c]) - cFlags
            if rem < 0 || rem > cUnks.count {
                return nil // Flag conflict nearby; do not auto-open
            }
            if !cUnks.isEmpty {
                localConstraints.append(ActiveConstraint(cell: c, rem: rem, unknowns: cUnks))
            }
        }

        // Run local Tier 1 + Tier 2 pairwise difference checks among localConstraints
        var deducedSafes = Set<Int>()
        for i in 0..<localConstraints.count {
            let cA = localConstraints[i]
            if cA.rem == 0 {
                for u in cA.unknowns where unknownSet.contains(u) { deducedSafes.insert(u) }
            }
            for j in (i + 1)..<localConstraints.count {
                let cB = localConstraints[j]
                let aOnly = cA.unknowns.filter { !cB.unknowns.contains($0) }
                let bOnly = cB.unknowns.filter { !cA.unknowns.contains($0) }
                if aOnly.isEmpty && bOnly.isEmpty { continue }
                let diff = cA.rem - cB.rem
                if diff == aOnly.count {
                    for u in bOnly where unknownSet.contains(u) { deducedSafes.insert(u) }
                } else if -diff == bOnly.count {
                    for u in aOnly where unknownSet.contains(u) { deducedSafes.insert(u) }
                }
            }
        }

        if !deducedSafes.isEmpty {
            return SmartDoubleTapPlan(directTargets: Array(deducedSafes), isFlagChord: false, cascadeSeeded: true)
        }
        return nil
    }

    // MARK: - Explainable Logical Hint for Live Play

    public static func getLogicalHint(
        playerRevealed: [Bool],
        playerFlagged: [Bool],
        adj: [UInt8],
        neighbors: [[Int]],
        totalMines: Int
    ) -> LogicalHint? {
        let n = playerRevealed.count
        var state = Array(repeating: UInt8(0), count: n)
        for i in 0..<n where playerRevealed[i] { state[i] = 1 }

        // Direct flag overflow conflict check
        for i in 0..<n where playerRevealed[i] {
            var flagCnt = 0
            var flaggedNb: [Int] = []
            for u in neighbors[i] where playerFlagged[u] && !playerRevealed[u] {
                flagCnt += 1
                flaggedNb.append(u)
            }
            if flagCnt > Int(adj[i]) {
                return LogicalHint(
                    kind: .flagConflict,
                    title: "插旗数量冲突",
                    message: "高亮数字 \(adj[i]) 周围插了 \(flagCnt) 面旗，至少有 1 面插错了，请先长按取消多余旗帜。",
                    clues: [i], safes: [], mines: [], badFlags: flaggedNb
                )
            }
        }

        for _ in 0..<n {
            guard let step = findLogicalStep(state: state, adj: adj, neighbors: neighbors, totalMines: totalMines, maxNodes: 60000, explain: true),
                  !step.contradiction else {
                break
            }

            let misflaggedSafes = step.safes.filter { playerFlagged[$0] }
            let unflaggedMines = step.mines.filter { !playerFlagged[$0] }
            let unrevealedSafes = step.safes.filter { !playerRevealed[$0] }

            if !misflaggedSafes.isEmpty {
                return LogicalHint(
                    kind: .wrongFlag,
                    title: "发现插错的旗帜",
                    message: "\(step.rule.explanationPrefix)：绿色高亮的插旗格逻辑上必定安全，请长按取消插旗后再翻开。",
                    clues: step.clues, safes: misflaggedSafes, mines: [], badFlags: misflaggedSafes
                )
            }

            if !unrevealedSafes.isEmpty || !unflaggedMines.isEmpty {
                var parts: [String] = []
                if !unrevealedSafes.isEmpty { parts.append("绿色高亮的 \(unrevealedSafes.count) 格必定安全") }
                if !unflaggedMines.isEmpty { parts.append("红色高亮的 \(unflaggedMines.count) 格必定是雷") }
                return LogicalHint(
                    kind: .deduction,
                    title: step.rule.title,
                    message: "\(step.rule.explanationPrefix)：\(parts.joined(separator: "，"))。",
                    clues: step.clues, safes: unrevealedSafes, mines: unflaggedMines, badFlags: []
                )
            }

            var progressed = false
            for m in step.mines where state[m] == 0 {
                state[m] = 2
                progressed = true
            }
            if !progressed { break }
        }

        return nil
    }
}
