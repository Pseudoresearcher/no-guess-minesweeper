import Foundation

func runStressTests() {
    print("=== Swift 6 Native No-Guess Minesweeper Engine Verification ===\n")

    let suites: [(String, Int, Int, Int, Int)] = [
        ("Beginner 9x9 (10)", 9, 9, 10, 50),
        ("Intermediate 16x16 (40)", 16, 16, 40, 40),
        ("Expert 16x30 (99)", 16, 30, 99, 30),
        ("Portrait Expert 30x16 (99)", 30, 16, 99, 30),
        ("Large 30x30 (186)", 30, 30, 186, 10),
    ]

    for (name, rows, cols, mines, trials) in suites {
        let nb = MinesweeperEngine.buildNeighbors(rows: rows, cols: cols)
        let n = rows * cols
        var verified = 0
        var times: [Double] = []

        for t in 0..<trials {
            let startIdx: Int
            if t == 0 { startIdx = 0 }
            else if t == 1 { startIdx = cols - 1 }
            else if t == 2 { startIdx = n / 2 }
            else { startIdx = Int.random(in: 0..<n) }

            let gen = MinesweeperEngine.generateNoGuessBoard(rows: rows, cols: cols, totalMines: mines, startIdx: startIdx, neighbors: nb)
            times.append(gen.elapsedMs)

            let mineSum = gen.mines.filter { $0 }.count
            precondition(mineSum == mines, "Mine count mismatch: \(mineSum) vs \(mines)")
            precondition(!gen.mines[startIdx], "Start cell is mine!")
            precondition(gen.adj[startIdx] == 0, "Start cell not zero!")

            let audit = MinesweeperEngine.solveBoard(mines: gen.mines, rows: rows, cols: cols, totalMines: mines, startIdx: startIdx, neighbors: nb, maxNodes: 30000)
            if audit.solved { verified += 1 }
        }

        times.sort()
        let avg = times.reduce(0, +) / Double(times.count)
        let mx = times.last ?? 0
        print(String(format: "PASS | %-26s | Verified: %d/%d (%.1f%%) | avg=%.2fms max=%.2fms",
                     (name as NSString).utf8String!, verified, trials, Double(verified) / Double(trials) * 100.0, avg, mx))
        precondition(verified == trials, "Not 100% verified on \(name)!")
    }

    // Verify Smart Double-Tap Logic (1-1 edge exclusion + flag chord + ambiguous rejection)
    // 2x4 grid:
    // Row 0 (unknown): [0(safe/mine), 1(mine/safe), 2(SAFE!), 3(unknown)]
    // Row 1 (revealed): [4(val=1),     5(val=1),     6(unknown), 7(unknown)]
    // Mine at cell 0 only -> cell 4 sees {0,1} -> adj=1; cell 5 sees {0,1,2} -> adj=1 (if 6 is revealed safe!)
    // Let's construct exact 2x4 board: mines at [0] only, reveal row 1 [4, 5, 6, 7]
    do {
        let rows = 2, cols = 4
        let nb = MinesweeperEngine.buildNeighbors(rows: rows, cols: cols)
        let mines = [true, false, false, false, false, false, false, false]
        let adj = MinesweeperEngine.computeAdjacency(mines: mines, neighbors: nb)
        // adj: row 1 is [1, 1, 0, 0] -> wait: cell 4 touches {0,1,5}, cell 5 touches {0,1,2,4,6}
        let revealed = [false, false, false, false, true, true, true, true]
        let flagged = Array(repeating: false, count: 8)

        // Double-tap cell 5 (val=1, unflagged unknowns {0,1,2}; cell 4 has val=1 on {0,1} -> cell 2 MUST be SAFE!)
        let plan = MinesweeperEngine.planSmartDoubleTap(anchor: 5, revealed: revealed, flagged: flagged, adj: adj, neighbors: nb)
        precondition(plan != nil && plan!.directTargets == [2] && !plan!.isFlagChord,
                     "Expected 1-1 exclusion to deduce cell 2 safe, got \(String(describing: plan))")

        // Double-tap cell 4 (val=1, unknowns {0,1}) -> ambiguous! Must return nil!
        let ambig = MinesweeperEngine.planSmartDoubleTap(anchor: 4, revealed: revealed, flagged: flagged, adj: adj, neighbors: nb)
        precondition(ambig == nil, "Ambiguous cell 4 must NOT auto-open!")

        // Now flag cell 0 and double-tap cell 4 -> flag chord must open cell 1!
        var flagged2 = flagged
        flagged2[0] = true
        let chord = MinesweeperEngine.planSmartDoubleTap(anchor: 4, revealed: revealed, flagged: flagged2, adj: adj, neighbors: nb)
        precondition(chord != nil && chord!.directTargets == [1] && chord!.isFlagChord,
                     "Expected flag chord on cell 4 to open cell 1!")

        print("\nPASS | Smart Double-Tap tests passed (flag chord + 1-1 logical exclusion + ambiguous rejection)!")
    }

    print("\nALL SWIFT ENGINE TESTS PASSED!")
}

@main
struct EngineStressTestMain {
    static func main() {
        runStressTests()
    }
}
