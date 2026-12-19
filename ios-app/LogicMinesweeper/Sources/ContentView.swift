import SwiftUI

struct ContentView: View {
    @StateObject private var game = MinesweeperGame()
    @State private var showConfigSheet = false

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height

            ZStack {
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()

                if isLandscape {
                    landscapeLayout(isLandscape: true)
                } else {
                    portraitLayout(isLandscape: false)
                }
            }
            .onChange(of: isLandscape) { _, newValue in
                game.adaptOrientationIfReady(isLandscape: newValue)
            }
            .onAppear {
                game.adaptOrientationIfReady(isLandscape: isLandscape)
            }
            .sheet(isPresented: $showConfigSheet) {
                GameSettingsSheet(game: game, isLandscape: isLandscape)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .preferredColorScheme(game.theme.colorScheme)
    }

    // MARK: - Portrait Full-Screen Layout

    private func portraitLayout(isLandscape: Bool) -> some View {
        VStack(spacing: 6) {
            // Compact top HUD bar
            HStack(spacing: 8) {
                Button {
                    showConfigSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(presetShortTitle)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                // Mine counter
                hudStatPill(icon: "flag.fill", iconColor: .red, value: formattedMines)

                // Center reset face
                resetButton

                // Timer
                hudStatPill(icon: "clock", iconColor: .secondary, value: formattedTime)

                Spacer(minLength: 4)

                // Hint button
                Button {
                    game.requestHint()
                } label: {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(game.status == .playing ? Color.orange : Color.secondary.opacity(0.45))
                        .frame(width: 34, height: 34)
                        .background(.regularMaterial, in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                }
                .disabled(game.status != .playing)
                .buttonStyle(.plain)
                .accessibilityLabel("推理提示")
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)

            // Progress hairline
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [.blue, .green], startPoint: .leading, endPoint: .trailing))
                        .frame(width: barGeo.size.width * game.progress)
                        .animation(.easeOut(duration: 0.2), value: game.progress)
                }
            }
            .frame(height: 3.5)
            .padding(.horizontal, 12)

            // Edge-to-edge full-screen Board Canvas
            #if os(iOS)
            BoardView(game: game)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif

            // Compact bottom status / hint / action bar
            statusBanner(compact: false)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
        }
    }

    // MARK: - Landscape Full-Screen Layout (Side HUD Rail + Full-Height Board)

    private func landscapeLayout(isLandscape: Bool) -> some View {
        HStack(spacing: 8) {
            // Left vertical control rail
            VStack(spacing: 10) {
                Button {
                    showConfigSheet = true
                } label: {
                    VStack(spacing: 2) {
                        Text(presetShortTitle)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                        Text("\(game.totalMines) 雷")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    hudStatPill(icon: "flag.fill", iconColor: .red, value: formattedMines)
                    hudStatPill(icon: "clock", iconColor: .secondary, value: formattedTime)
                }

                resetButton

                HStack(spacing: 8) {
                    Button {
                        game.requestHint()
                    } label: {
                        Label("提示", systemImage: "lightbulb.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(game.status == .playing ? Color.orange : Color.secondary.opacity(0.45))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .disabled(game.status != .playing)
                    .buttonStyle(.plain)

                    Button {
                        game.requestFitToScreen()
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 36, height: 34)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("铺满屏幕")
                }

                // Compact progress indicator
                VStack(spacing: 3) {
                    ProgressView(value: game.progress)
                        .tint(.blue)
                    Text("进度 \(Int((game.progress * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.top, 2)

                Spacer(minLength: 0)

                // Quick gesture reminder
                Text("短按翻开\n长按插旗\n双击连片开")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }
            .frame(width: 132)
            .padding(.vertical, 6)
            .padding(.leading, 6)

            // Full-height board + floating overlay banner when hint/endgame active
            ZStack(alignment: .bottom) {
                #if os(iOS)
                BoardView(game: game)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                #endif

                if game.currentHint != nil || game.status == .won || game.status == .lost {
                    statusBanner(compact: true)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.trailing, 4)
        }
        .animation(.easeOut(duration: 0.2), value: game.currentHint != nil)
        .animation(.easeOut(duration: 0.2), value: game.status)
    }

    // MARK: - Subviews

    private var presetShortTitle: String {
        switch game.presetId {
        case "beginner": return "初级 9×9"
        case "intermediate": return "中级 16×16"
        case "expert": return "高级 16×30"
        case "expert_portrait": return "高级 30×16"
        default: return "\(game.rows)×\(game.cols)"
        }
    }

    private var formattedMines: String {
        let r = game.remainingMines
        return r < 0 ? String(format: "-%02d", abs(r)) : String(format: "%02d", r)
    }

    private var formattedTime: String {
        String(format: "%03d", min(999, game.seconds))
    }

    private func hudStatPill(icon: String, iconColor: Color, value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(iconColor)
            Text(value)
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 1))
    }

    private var resetButton: some View {
        Button {
            game.restartCurrent()
        } label: {
            Image(systemName: resetSymbolName)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(resetSymbolColor)
                .frame(width: 38, height: 34)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("重新开局")
    }

    private var resetSymbolName: String {
        switch game.status {
        case .ready, .playing: return "face.smiling"
        case .won: return "checkmark.seal.fill"
        case .lost: return "xmark.octagon.fill"
        }
    }

    private var resetSymbolColor: Color {
        switch game.status {
        case .ready, .playing: return .blue
        case .won: return .green
        case .lost: return .red
        }
    }

    private func statusBanner(compact: Bool) -> some View {
        let tint: Color = {
            switch game.statusTone {
            case .info: return .blue
            case .verified: return .green
            case .hint: return .orange
            case .danger: return .red
            }
        }()

        return HStack(spacing: 8) {
            Text(game.statusBadge)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tint.opacity(0.18), in: Capsule())
                .foregroundStyle(tint)
                .fixedSize()

            Text(game.statusMessage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(compact ? 2 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Context actions
            if let hint = game.currentHint {
                if hint.kind == .deduction || hint.kind == .wrongFlag {
                    Button(hint.kind == .wrongFlag ? "消错旗" : "执行") {
                        game.applyCurrentHint()
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(tint, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                }
                Button {
                    game.dismissHint()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
            } else if game.status == .lost && game.canUndoMistake {
                Button("回退看推理") {
                    game.undoLastMistakeAndShowHint()
                }
                .font(.system(size: 11.5, weight: .bold))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.red, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
            } else if game.status == .won {
                Button("再来一局") {
                    game.restartCurrent()
                }
                .font(.system(size: 11.5, weight: .bold))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.green, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
            } else {
                Button {
                    game.requestFitToScreen()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重置缩放铺满屏幕")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(tint.opacity(0.32), lineWidth: 1)
        )
    }
}

// MARK: - Difficulty, Custom Grid & Preferences Sheet

struct GameSettingsSheet: View {
    @ObservedObject var game: MinesweeperGame
    let isLandscape: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var customRows: Int = 12
    @State private var customCols: Int = 12
    @State private var customMines: Int = 20
    @State private var densityMode: DensityMode = .classic

    private let quickSquares = [8, 10, 12, 15, 20, 24, 30]

    var body: some View {
        NavigationStack {
            Form {
                // Classic Presets
                Section("经典难度（100% 无猜保证）") {
                    presetRow(title: "初级", subtitle: "9 × 9 · 10 雷 (12.3%)", preset: .beginner)
                    presetRow(title: "中级", subtitle: "16 × 16 · 40 雷 (15.6%)", preset: .intermediate)
                    presetRow(
                        title: isLandscape ? "高级（横屏）" : "高级（竖屏自适应）",
                        subtitle: isLandscape ? "16 × 30 · 99 雷 (20.6%)" : "30 × 16 · 99 雷 (20.6%)",
                        preset: isLandscape ? .expert : .expertPortrait
                    )
                }

                // Custom N x M Grid
                Section("自定义范围 (N × M)") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickSquares, id: \.self) { sq in
                                Button("\(sq)×\(sq)") {
                                    customRows = sq
                                    customCols = sq
                                    if densityMode == .manual { densityMode = .classic }
                                    recalcCustomMines()
                                }
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    (customRows == sq && customCols == sq) ? Color.blue.opacity(0.18) : Color.secondary.opacity(0.12),
                                    in: Capsule()
                                )
                                .foregroundStyle((customRows == sq && customCols == sq) ? .blue : .primary)
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Stepper(value: $customRows, in: 6...30) {
                        HStack {
                            Text("行数（高）")
                            Spacer()
                            Text("\(customRows)").fontWeight(.bold).monospacedDigit()
                        }
                    }
                    .onChange(of: customRows) { _, _ in
                        if densityMode != .manual { recalcCustomMines() }
                        else { clampCustomMines() }
                    }

                    Stepper(value: $customCols, in: 6...30) {
                        HStack {
                            Text("列数（宽）")
                            Spacer()
                            Text("\(customCols)").fontWeight(.bold).monospacedDigit()
                        }
                    }
                    .onChange(of: customCols) { _, _ in
                        if densityMode != .manual { recalcCustomMines() }
                        else { clampCustomMines() }
                    }

                    Picker("雷数比例", selection: $densityMode) {
                        ForEach(DensityMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .onChange(of: densityMode) { _, mode in
                        if mode != .manual { recalcCustomMines() }
                    }

                    let maxM = MinesweeperEngine.maxRecommendedMines(rows: customRows, cols: customCols)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("地雷数量")
                            Spacer()
                            let pct = Double(customMines) / Double(customRows * customCols) * 100.0
                            Text("\(customMines) 雷（\(String(format: "%.1f%%", pct))）")
                                .fontWeight(.bold)
                                .monospacedDigit()
                        }
                        Slider(
                            value: Binding(
                                get: { Double(customMines) },
                                set: {
                                    customMines = max(1, min(maxM, Int($0.rounded())))
                                    densityMode = .manual
                                }
                            ),
                            in: 1...Double(max(2, maxM)),
                            step: 1
                        )
                    }

                    Button {
                        game.startNewGame(rows: customRows, cols: customCols, mines: customMines, presetId: "custom")
                        dismiss()
                    } label: {
                        Text("使用 \(customRows)×\(customCols)（\(customMines) 雷）开局")
                            .font(.system(size: 15, weight: .bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                // Preferences
                Section("体验与外观") {
                    Picker("外观主题", selection: $game.theme) {
                        ForEach(AppTheme.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }
                    Toggle("触感反馈 (Haptics)", isOn: $game.hapticsEnabled)
                }

                // Gesture Guide
                Section("iPhone 触控手势") {
                    Label("短按未翻开格：直接翻开（已插旗格防误触保护）", systemImage: "hand.tap")
                    Label("长按未翻开格（0.26秒）：标记 / 取消插旗", systemImage: "flag.fill")
                    Label("双击已翻开数字：连片翻开已确定安全的整块区域", systemImage: "hand.tap.fill")
                    Label("双指捏合 / 拖动：大盘面无级缩放与平移", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .font(.footnote)

                // Best Times
                Section("本地最佳纪录（零提示通关）") {
                    recordRow("初级 9×9", key: "beginner")
                    recordRow("中级 16×16", key: "intermediate")
                    recordRow("高级（横屏）16×30", key: "expert")
                    recordRow("高级（竖屏）30×16", key: "expert_portrait")
                }
            }
            .navigationTitle("盘面规格与设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                customRows = game.rows
                customCols = game.cols
                customMines = game.totalMines
            }
        }
    }

    private func presetRow(title: String, subtitle: String, preset: BoardPreset) -> some View {
        let isSelected = (game.presetId == preset.id) ||
            ((preset.id == "expert" || preset.id == "expert_portrait") &&
             (game.presetId == "expert" || game.presetId == "expert_portrait"))
        return Button {
            game.selectPreset(preset, isLandscape: isLandscape)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.blue)
                }
            }
        }
    }

    private func recordRow(_ label: String, key: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            if let sec = game.bestRecords[key] {
                Text("\(sec) 秒").fontWeight(.bold).monospacedDigit()
            } else {
                Text("--").foregroundStyle(.secondary)
            }
        }
    }

    private func recalcCustomMines() {
        customMines = MinesweeperEngine.recommendedMines(rows: customRows, cols: customCols, densityMode: densityMode)
    }

    private func clampCustomMines() {
        let maxM = MinesweeperEngine.maxRecommendedMines(rows: customRows, cols: customCols)
        customMines = max(1, min(maxM, customMines))
    }
}
