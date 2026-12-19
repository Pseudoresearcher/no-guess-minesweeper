import Foundation
import SwiftUI
#if os(iOS)
import UIKit
import AudioToolbox
#endif

// MARK: - Haptics & Theme Helpers

public enum AppTheme: String, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public enum GameStatus: Equatable {
    case ready
    case playing
    case won
    case lost
}

@MainActor
final class HapticsManager {
    static let shared = HapticsManager()
    var enabled: Bool = true

    #if os(iOS)
    private let lightGen = UIImpactFeedbackGenerator(style: .light)
    private let mediumGen = UIImpactFeedbackGenerator(style: .medium)
    private let rigidGen = UIImpactFeedbackGenerator(style: .rigid)
    private let softGen = UIImpactFeedbackGenerator(style: .soft)
    private let notifyGen = UINotificationFeedbackGenerator()
    #endif

    func prepare() {
        #if os(iOS)
        guard enabled else { return }
        lightGen.prepare()
        mediumGen.prepare()
        #endif
    }

    func dig() {
        #if os(iOS)
        guard enabled else { return }
        lightGen.impactOccurred(intensity: 0.72)
        #endif
    }

    func cascade() {
        #if os(iOS)
        guard enabled else { return }
        mediumGen.impactOccurred(intensity: 0.85)
        #endif
    }

    func flag(placed: Bool) {
        #if os(iOS)
        guard enabled else { return }
        if placed {
            mediumGen.impactOccurred(intensity: 0.95)
        } else {
            softGen.impactOccurred(intensity: 0.75)
        }
        #endif
    }

    func blocked() {
        #if os(iOS)
        guard enabled else { return }
        rigidGen.impactOccurred(intensity: 0.55)
        #endif
    }

    func win() {
        #if os(iOS)
        guard enabled else { return }
        notifyGen.notificationOccurred(.success)
        #endif
    }

    func boom() {
        #if os(iOS)
        guard enabled else { return }
        notifyGen.notificationOccurred(.error)
        #endif
    }

    func hint() {
        #if os(iOS)
        guard enabled else { return }
        notifyGen.notificationOccurred(.warning)
        #endif
    }
}

// MARK: - Game Snapshot (for Undo Mistake Proof)

private struct SafeSnapshot {
    let revealed: [Bool]
    let flagged: [Bool]
    let revealedCount: Int
    let flagCount: Int
}

// MARK: - Main Game Controller

@MainActor
public final class MinesweeperGame: ObservableObject {
    // Configuration
    @Published public var presetId: String = "beginner"
    @Published public var rows: Int = 9
    @Published public var cols: Int = 9
    @Published public var totalMines: Int = 10

    // Preferences
    @Published public var theme: AppTheme = .system {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "ms_ios_theme") }
    }
    @Published public var hapticsEnabled: Bool = true {
        didSet {
            HapticsManager.shared.enabled = hapticsEnabled
            UserDefaults.standard.set(hapticsEnabled, forKey: "ms_ios_haptics")
        }
    }

    // Live Game State
    @Published public private(set) var status: GameStatus = .ready
    @Published public private(set) var mines: [Bool] = []
    @Published public private(set) var adj: [UInt8] = []
    @Published public private(set) var revealed: [Bool] = []
    @Published public private(set) var flagged: [Bool] = []
    @Published public private(set) var revealedCount: Int = 0
    @Published public private(set) var flagCount: Int = 0
    @Published public private(set) var explodedIdx: Int = -1
    @Published public private(set) var seconds: Int = 0
    @Published public private(set) var usedAssist: Bool = false

    // Board visual version counter (drives instant Canvas redraws cleanly)
    @Published public private(set) var renderVersion: Int = 0
    @Published public private(set) var fitRequestToken: Int = 0

    // Feedback, Hints & Highlights
    @Published public private(set) var currentHint: LogicalHint? = nil
    @Published public private(set) var flashCells: Set<Int> = []
    @Published public private(set) var statusBadge: String = "首击必安全"
    @Published public private(set) var statusMessage: String = "短按翻开 · 长按插旗 · 双击已翻开数字连片展开"
    @Published public private(set) var statusTone: StatusTone = .info
    @Published public private(set) var verifiedNoGuess: Bool = true
    @Published public private(set) var canUndoMistake: Bool = false
    @Published public private(set) var bestRecords: [String: Int] = [:]

    public enum StatusTone {
        case info, verified, hint, danger
    }

    public private(set) var neighbors: [[Int]] = []
    private var lastGenInfo: GeneratedBoard? = nil
    private var lastSafeSnapshot: SafeSnapshot? = nil
    private var timer: Timer? = nil
    private var flashClearTask: Task<Void, Never>? = nil

    public var totalCells: Int { rows * cols }
    public var remainingMines: Int { totalMines - flagCount }
    public var progress: Double {
        let safeTotal = max(1, totalCells - totalMines)
        return min(1.0, Double(revealedCount) / Double(safeTotal))
    }

    public init() {
        if let rawTheme = UserDefaults.standard.string(forKey: "ms_ios_theme"),
           let t = AppTheme(rawValue: rawTheme) {
            self.theme = t
        }
        if UserDefaults.standard.object(forKey: "ms_ios_haptics") != nil {
            self.hapticsEnabled = UserDefaults.standard.bool(forKey: "ms_ios_haptics")
        }
        HapticsManager.shared.enabled = self.hapticsEnabled
        if let dict = UserDefaults.standard.dictionary(forKey: "ms_ios_records") as? [String: Int] {
            self.bestRecords = dict
        }
        startNewGame(rows: 9, cols: 9, mines: 10, presetId: "beginner")
    }

    deinit {
        timer?.invalidate()
    }

    // MARK: - Lifecycle & Orientation Adaptation

    public func selectPreset(_ preset: BoardPreset, isLandscape: Bool) {
        if preset.id == "expert" || preset.id == "expert_portrait" {
            // Auto-orient Expert board to match iPhone orientation!
            if isLandscape {
                startNewGame(rows: 16, cols: 30, mines: 99, presetId: "expert")
            } else {
                startNewGame(rows: 30, cols: 16, mines: 99, presetId: "expert_portrait")
            }
        } else {
            startNewGame(rows: preset.rows, cols: preset.cols, mines: preset.mines, presetId: preset.id)
        }
    }

    /// Before first click, automatically rotate rectangular boards (e.g., 16x30 <-> 30x16)
    /// when the user rotates their iPhone so it always fills the screen cleanly.
    public func adaptOrientationIfReady(isLandscape: Bool) {
        guard status == .ready, rows != cols else { return }
        let boardIsWide = cols > rows
        if isLandscape != boardIsWide {
            let newPresetId: String
            if presetId == "expert" && !isLandscape {
                newPresetId = "expert_portrait"
            } else if presetId == "expert_portrait" && isLandscape {
                newPresetId = "expert"
            } else {
                newPresetId = presetId
            }
            startNewGame(rows: cols, cols: rows, mines: totalMines, presetId: newPresetId)
        }
    }

    public func startNewGame(rows: Int, cols: Int, mines: Int, presetId: String) {
        stopTimer()
        flashClearTask?.cancel()
        self.presetId = presetId
        self.rows = max(6, min(30, rows))
        self.cols = max(6, min(30, cols))
        let maxSafe = MinesweeperEngine.maxRecommendedMines(rows: self.rows, cols: self.cols)
        self.totalMines = max(1, min(maxSafe, mines))

        let n = self.rows * self.cols
        self.neighbors = MinesweeperEngine.buildNeighbors(rows: self.rows, cols: self.cols)
        self.status = .ready
        self.mines = Array(repeating: false, count: n)
        self.adj = Array(repeating: 0, count: n)
        self.revealed = Array(repeating: false, count: n)
        self.flagged = Array(repeating: false, count: n)
        self.revealedCount = 0
        self.flagCount = 0
        self.explodedIdx = -1
        self.seconds = 0
        self.usedAssist = false
        self.currentHint = nil
        self.flashCells = []
        self.lastGenInfo = nil
        self.lastSafeSnapshot = nil
        self.canUndoMistake = false
        self.verifiedNoGuess = true

        let pct = String(format: "%.1f%%", Double(self.totalMines) / Double(n) * 100.0)
        self.statusBadge = "首击必安全"
        self.statusTone = .info
        self.statusMessage = "\(self.rows)×\(self.cols)（\(self.totalMines)雷 · \(pct)）· 短按翻开 · 长按插旗 · 双击数字连片展开"

        HapticsManager.shared.prepare()
        bumpRender(resetZoom: true)
    }

    public func restartCurrent() {
        startNewGame(rows: rows, cols: cols, mines: totalMines, presetId: presetId)
    }

    public func requestFitToScreen() {
        fitRequestToken &+= 1
    }

    // MARK: - Touch Gesture Actions (iPhone Ergonomics)

    /// Short Tap on any cell:
    /// - If game is ready: dynamically generate guaranteed No-Guess board & open safe zone!
    /// - If closed & unflagged: reveal immediately.
    /// - If closed & flagged: safe-protected (gentle nudge; long-press to unflag).
    /// - If already revealed: subtly highlight unresolved neighbors without accidental detonation.
    public func handleShortTap(at idx: Int) {
        guard idx >= 0 && idx < totalCells else { return }
        guard status == .ready || status == .playing else { return }

        if status == .ready {
            initializeBoardOnFirstClick(startIdx: idx)
            return
        }

        if revealed[idx] {
            // Single-tap on a revealed number gently highlights its unflagged hidden neighbors
            // (Double-tap performs the region expansion!)
            let unks = neighbors[idx].filter { !revealed[$0] && !flagged[$0] }
            if !unks.isEmpty {
                triggerFlash(Set(unks), durationMs: 220)
            }
            return
        }

        if flagged[idx] {
            // Protect flagged tiles from accidental short taps!
            HapticsManager.shared.blocked()
            triggerFlash([idx], durationMs: 260)
            return
        }

        saveSnapshot()
        clearHint()

        if mines[idx] {
            triggerDefeat(explodedIdx: idx)
            return
        }

        let opened = floodReveal(from: idx)
        if opened > 3 { HapticsManager.shared.cascade() }
        else { HapticsManager.shared.dig() }
        bumpRender()
        checkWinCondition()
    }

    /// Long Press (~260ms) on a closed cell: toggle Flag immediately with crisp haptic feedback!
    public func handleLongPress(at idx: Int) {
        guard idx >= 0 && idx < totalCells else { return }
        guard status == .playing, !revealed[idx] else { return }

        clearHint()
        if flagged[idx] {
            flagged[idx] = false
            flagCount -= 1
            HapticsManager.shared.flag(placed: false)
        } else {
            flagged[idx] = true
            flagCount += 1
            HapticsManager.shared.flag(placed: true)
        }
        bumpRender()
    }

    /// Double Tap on an already-revealed cell:
    /// Smart Region Sweep — opens determined safe neighbors (via user's flags OR immediate logical exclusion)
    /// and cascades across the entire connected flag-satisfied pocket!
    public func handleDoubleTap(at idx: Int) {
        guard idx >= 0 && idx < totalCells else { return }
        guard status == .playing, revealed[idx], adj[idx] > 0 else { return }

        guard let plan = MinesweeperEngine.planSmartDoubleTap(
            anchor: idx,
            revealed: revealed,
            flagged: flagged,
            adj: adj,
            neighbors: neighbors
        ) else {
            // Not yet determined — refuse to guess, give clear tactile & visual feedback!
            let unresolved = neighbors[idx].filter { !revealed[$0] && !flagged[$0] }
            if !unresolved.isEmpty {
                HapticsManager.shared.blocked()
                triggerFlash(Set(unresolved), durationMs: 360)
            }
            return
        }

        saveSnapshot()
        clearHint()

        var newlyOpened: [Int] = []
        var hitMine = -1

        // 1. Apply direct targets on the tapped cell
        for target in plan.directTargets {
            if revealed[target] || flagged[target] { continue }
            if mines[target] {
                hitMine = target
                break
            }
            let openedList = floodRevealCollecting(from: target)
            newlyOpened.append(contentsOf: openedList)
        }

        if hitMine != -1 {
            triggerDefeat(explodedIdx: hitMine)
            return
        }

        // 2. Connected Determined-Region Cascade Sweep:
        // Propagate cleanly across adjacent revealed cells in this pocket whose flags already satisfy adj[v]
        // (with a safety guard so auto-chaining into non-tapped cells never detonates an unrelated misflag).
        if plan.cascadeSeeded && !newlyOpened.isEmpty {
            var checkQueue: [Int] = []
            var inQueue = Set<Int>()

            func enqueueCandidate(_ cell: Int) {
                if revealed[cell] && adj[cell] > 0 && inQueue.insert(cell).inserted {
                    checkQueue.append(cell)
                }
            }

            enqueueCandidate(idx)
            for openedCell in newlyOpened {
                enqueueCandidate(openedCell)
                for nb in neighbors[openedCell] {
                    enqueueCandidate(nb)
                }
            }

            var head = 0
            while head < checkQueue.count {
                let v = checkQueue[head]
                head += 1

                var vFlags = 0
                var allFlagsTrueMines = true
                var vUnks: [Int] = []
                for u in neighbors[v] where !revealed[u] {
                    if flagged[u] {
                        vFlags += 1
                        if !mines[u] { allFlagsTrueMines = false }
                    } else {
                        vUnks.append(u)
                    }
                }

                if vFlags == Int(adj[v]) && !vUnks.isEmpty && allFlagsTrueMines {
                    for u in vUnks where !revealed[u] && !flagged[u] && !mines[u] {
                        let extra = floodRevealCollecting(from: u)
                        newlyOpened.append(contentsOf: extra)
                        for ex in extra {
                            enqueueCandidate(ex)
                            for nb in neighbors[ex] { enqueueCandidate(nb) }
                        }
                    }
                }
            }
        }

        if !newlyOpened.isEmpty {
            HapticsManager.shared.cascade()
            restorePlayingStatus()
            bumpRender()
            checkWinCondition()
        }
    }

    // MARK: - Board Generation, Flood Fill & Win/Loss

    private func initializeBoardOnFirstClick(startIdx: Int) {
        let gen = MinesweeperEngine.generateNoGuessBoard(
            rows: rows, cols: cols, totalMines: totalMines, startIdx: startIdx, neighbors: neighbors
        )
        self.mines = gen.mines
        self.adj = gen.adj
        self.lastGenInfo = gen
        self.verifiedNoGuess = gen.verifiedNoGuess
        self.status = .playing

        startTimer()
        let opened = floodReveal(from: startIdx)
        HapticsManager.shared.cascade()

        let tierText: String
        switch gen.maxTierUsed {
        case 1: tierText = "L1 单格"
        case 2: tierText = "L2 差分"
        default: tierText = "L3 组合/余雷"
        }
        let ms = String(format: "%.1f", max(0.1, gen.elapsedMs))

        if gen.verifiedNoGuess {
            statusBadge = "100% 无猜"
            statusTone = .verified
            statusMessage = "首击展开 \(opened) 格 · 验证耗时 \(ms)ms（最高 \(tierText)）· 双击数字可连片展开"
        } else {
            statusBadge = "动态布雷"
            statusTone = .info
            statusMessage = "自定义高密度盘面已生成（耗时 \(ms)ms）"
        }

        bumpRender()
        checkWinCondition()
    }

    @discardableResult
    private func floodReveal(from startIdx: Int) -> Int {
        floodRevealCollecting(from: startIdx).count
    }

    private func floodRevealCollecting(from startIdx: Int) -> [Int] {
        guard !revealed[startIdx], !flagged[startIdx], !mines[startIdx] else { return [] }
        var q = [startIdx]
        var opened: [Int] = [startIdx]
        revealed[startIdx] = true
        revealedCount += 1

        var head = 0
        while head < q.count {
            let cur = q[head]
            head += 1
            if adj[cur] == 0 {
                for nxt in neighbors[cur] where !revealed[nxt] && !flagged[nxt] && !mines[nxt] {
                    revealed[nxt] = true
                    revealedCount += 1
                    q.append(nxt)
                    opened.append(nxt)
                }
            }
        }
        return opened
    }

    private func checkWinCondition() {
        let safeTotal = totalCells - totalMines
        guard revealedCount >= safeTotal else { return }

        status = .won
        stopTimer()
        clearHint()
        HapticsManager.shared.win()

        for i in 0..<totalCells where mines[i] && !flagged[i] {
            flagged[i] = true
            flagCount += 1
        }

        var recordNote = ""
        if !usedAssist && presetId != "custom" {
            let prev = bestRecords[presetId]
            if prev == nil || seconds < prev! {
                bestRecords[presetId] = seconds
                UserDefaults.standard.set(bestRecords, forKey: "ms_ios_records")
                recordNote = " · 刷新最佳纪录！"
            }
        }

        statusBadge = "完美通关"
        statusTone = .verified
        statusMessage = "用时 \(seconds) 秒清空全部 \(safeTotal) 格\(usedAssist ? "（含提示/回退）" : "（零提示纯推）")\(recordNote)"
        bumpRender()
    }

    private func triggerDefeat(explodedIdx: Int) {
        status = .lost
        self.explodedIdx = explodedIdx
        stopTimer()
        clearHint()
        canUndoMistake = (lastSafeSnapshot != nil)
        HapticsManager.shared.boom()

        statusBadge = "踩到地雷"
        statusTone = .danger
        statusMessage = "可点「回退看推理」验证刚才确实存在 100% 确定逻辑解，或点笑脸重开。"
        bumpRender()
    }

    private func saveSnapshot() {
        lastSafeSnapshot = SafeSnapshot(
            revealed: revealed,
            flagged: flagged,
            revealedCount: revealedCount,
            flagCount: flagCount
        )
        canUndoMistake = true
    }

    public func undoLastMistakeAndShowHint() {
        guard let snap = lastSafeSnapshot else { return }
        revealed = snap.revealed
        flagged = snap.flagged
        revealedCount = snap.revealedCount
        flagCount = snap.flagCount
        explodedIdx = -1
        status = .playing
        usedAssist = true
        canUndoMistake = false
        startTimer()
        requestHint()
        bumpRender()
    }

    // MARK: - Logical Hints

    public func requestHint() {
        guard status == .playing else { return }
        guard let hint = MinesweeperEngine.getLogicalHint(
            playerRevealed: revealed,
            playerFlagged: flagged,
            adj: adj,
            neighbors: neighbors,
            totalMines: totalMines
        ) else { return }

        usedAssist = true
        currentHint = hint
        statusBadge = hint.title
        statusTone = hint.kind == .deduction ? .hint : .danger
        statusMessage = hint.message
        HapticsManager.shared.hint()
        bumpRender()
    }

    public func applyCurrentHint() {
        guard status == .playing, let hint = currentHint else { return }
        clearHint()

        if hint.kind == .wrongFlag {
            for f in hint.badFlags where flagged[f] {
                flagged[f] = false
                flagCount -= 1
            }
            HapticsManager.shared.flag(placed: false)
            restorePlayingStatus()
            bumpRender()
            return
        }

        for m in hint.mines where !flagged[m] && !revealed[m] {
            flagged[m] = true
            flagCount += 1
        }
        var opened = 0
        for s in hint.safes where !revealed[s] && !flagged[s] {
            opened += floodReveal(from: s)
        }
        if opened > 0 { HapticsManager.shared.cascade() }
        else { HapticsManager.shared.flag(placed: true) }
        restorePlayingStatus()
        bumpRender()
        checkWinCondition()
    }

    public func dismissHint() {
        clearHint()
        restorePlayingStatus()
        bumpRender()
    }

    private func clearHint() {
        currentHint = nil
    }

    private func restorePlayingStatus() {
        guard status == .playing else { return }
        if let gen = lastGenInfo, gen.verifiedNoGuess {
            statusBadge = "100% 无猜"
            statusTone = .verified
            statusMessage = "\(rows)×\(cols)（\(totalMines)雷）· 短按翻开 · 长按插旗 · 双击已翻开数字连片展开"
        }
    }

    // MARK: - Timer & Visual Flash

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.status == .playing else { return }
                if self.seconds < 999 { self.seconds += 1 }
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func triggerFlash(_ cells: Set<Int>, durationMs: UInt64) {
        flashClearTask?.cancel()
        flashCells = cells
        bumpRender()
        flashClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: durationMs * 1_000_000)
            guard !Task.isCancelled else { return }
            self?.flashCells = []
            self?.bumpRender()
        }
    }

    private func bumpRender(resetZoom: Bool = false) {
        renderVersion &+= 1
        if resetZoom { fitRequestToken &+= 1 }
    }
}
