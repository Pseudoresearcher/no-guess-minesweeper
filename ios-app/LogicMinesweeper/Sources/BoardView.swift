import SwiftUI
#if os(iOS)
import UIKit

// MARK: - SwiftUI Bridge for Native 120Hz Zoomable CoreGraphics Minesweeper Board

struct BoardView: UIViewRepresentable {
    @ObservedObject var game: MinesweeperGame

    func makeUIView(context: Context) -> ZoomableBoardContainerView {
        let view = ZoomableBoardContainerView(game: game)
        return view
    }

    func updateUIView(_ uiView: ZoomableBoardContainerView, context: Context) {
        uiView.syncFromGame(
            game: game,
            renderVersion: game.renderVersion,
            fitRequestToken: game.fitRequestToken
        )
    }
}

// MARK: - Zoomable Scroll Container (Edge-to-Edge Auto-Fill + Smooth Pinch-to-Zoom)

final class ZoomableBoardContainerView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private unowned let game: MinesweeperGame
    private let scrollView = UIScrollView()
    private let canvasView: BoardCanvasView

    private var lastLayoutSize: CGSize = .zero
    private var lastRows: Int = 0
    private var lastCols: Int = 0
    private var lastFitToken: Int = -1
    private var lastRenderVersion: Int = -1

    private lazy var singleTapGR: UITapGestureRecognizer = {
        let gr = UITapGestureRecognizer(target: self, action: #selector(onSingleTap(_:)))
        gr.numberOfTapsRequired = 1
        gr.delegate = self
        return gr
    }()

    private lazy var doubleTapGR: UITapGestureRecognizer = {
        let gr = UITapGestureRecognizer(target: self, action: #selector(onDoubleTap(_:)))
        gr.numberOfTapsRequired = 2
        gr.delegate = self
        return gr
    }()

    private lazy var longPressGR: UILongPressGestureRecognizer = {
        let gr = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        gr.minimumPressDuration = 0.26
        gr.allowableMovement = 11.0
        gr.delegate = self
        return gr
    }()

    init(game: MinesweeperGame) {
        self.game = game
        self.canvasView = BoardCanvasView(game: game)
        super.init(frame: .zero)

        backgroundColor = .clear
        clipsToBounds = true

        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.bounces = true
        scrollView.decelerationRate = .fast
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never
        addSubview(scrollView)

        scrollView.addSubview(canvasView)

        canvasView.addGestureRecognizer(singleTapGR)
        canvasView.addGestureRecognizer(doubleTapGR)
        canvasView.addGestureRecognizer(longPressGR)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func syncFromGame(game: MinesweeperGame, renderVersion: Int, fitRequestToken: Int) {
        let dimensionsChanged = (lastRows != game.rows || lastCols != game.cols)
        let fitRequested = (lastFitToken != fitRequestToken)

        if dimensionsChanged || fitRequested {
            lastRows = game.rows
            lastCols = game.cols
            lastFitToken = fitRequestToken
            refitBoard(animated: fitRequested && !dimensionsChanged)
        }

        if lastRenderVersion != renderVersion || dimensionsChanged {
            lastRenderVersion = renderVersion
            canvasView.setNeedsDisplay()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        if bounds.size != lastLayoutSize && bounds.width > 10 && bounds.height > 10 {
            lastLayoutSize = bounds.size
            refitBoard(animated: false)
        }
    }

    private func refitBoard(animated: Bool) {
        guard bounds.width > 10 && bounds.height > 10 else { return }
        let rows = max(1, game.rows)
        let cols = max(1, game.cols)

        let outerMargin: CGFloat = 6.0
        let framePad: CGFloat = 6.0
        let gap: CGFloat = cols >= 22 || rows >= 22 ? 1.5 : 2.0

        let availW = max(60, bounds.width - (outerMargin + framePad) * 2)
        let availH = max(60, bounds.height - (outerMargin + framePad) * 2)

        let rawCellW = (availW - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let rawCellH = (availH - gap * CGFloat(rows - 1)) / CGFloat(rows)
        let screenScale = max(1.0, traitCollection.displayScale)
        let rawFit = max(10.0, min(rawCellW, rawCellH))
        let cellSize = floor(rawFit * screenScale) / screenScale

        let boardW = framePad * 2 + CGFloat(cols) * cellSize + CGFloat(cols - 1) * gap
        let boardH = framePad * 2 + CGFloat(rows) * cellSize + CGFloat(rows - 1) * gap

        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = max(2.8, min(5.0, 52.0 / max(10.0, cellSize)))

        let applyLayout = {
            self.scrollView.zoomScale = 1.0
            self.canvasView.configureGeometry(
                rows: rows, cols: cols,
                cellSize: cellSize, gap: gap, framePad: framePad
            )
            self.canvasView.frame = CGRect(origin: .zero, size: CGSize(width: boardW, height: boardH))
            self.scrollView.contentSize = CGSize(width: boardW, height: boardH)
            self.centerContent()
            self.canvasView.contentScaleFactor = screenScale
            self.canvasView.setNeedsDisplay()
        }

        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut], animations: applyLayout)
        } else {
            applyLayout()
        }
    }

    private func centerContent() {
        let boundsSize = scrollView.bounds.size
        let contentFrame = canvasView.frame
        let insetX = max(0, (boundsSize.width - contentFrame.width) * 0.5)
        let insetY = max(0, (boundsSize.height - contentFrame.height) * 0.5)
        scrollView.contentInset = UIEdgeInsets(top: insetY, left: insetX, bottom: insetY, right: insetX)
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        canvasView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        canvasView.cancelHoldFeedback()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        canvasView.cancelHoldFeedback()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        centerContent()
        let baseScale = max(1.0, traitCollection.displayScale)
        canvasView.contentScaleFactor = baseScale * min(max(1.0, scale), 3.0)
        canvasView.setNeedsDisplay()
    }

    // MARK: - Gesture Handlers & Smart Priority (Zero-Lag Tap on Closed + Instant Double-Tap on Opened)

    @objc private func onSingleTap(_ gr: UITapGestureRecognizer) {
        canvasView.cancelHoldFeedback()
        let pt = gr.location(in: canvasView)
        guard let idx = canvasView.cellIndex(at: pt) else { return }
        game.handleShortTap(at: idx)
    }

    @objc private func onDoubleTap(_ gr: UITapGestureRecognizer) {
        canvasView.cancelHoldFeedback()
        let pt = gr.location(in: canvasView)
        guard let idx = canvasView.cellIndex(at: pt) else { return }
        game.handleDoubleTap(at: idx)
    }

    @objc private func onLongPress(_ gr: UILongPressGestureRecognizer) {
        if gr.state == .began {
            canvasView.finishHoldFeedback()
            let pt = gr.location(in: canvasView)
            guard let idx = canvasView.cellIndex(at: pt) else { return }
            game.handleLongPress(at: idx)
        } else if gr.state == .cancelled || gr.state == .failed || gr.state == .ended {
            canvasView.cancelHoldFeedback()
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let pt = gestureRecognizer.location(in: canvasView)
        guard let idx = canvasView.cellIndex(at: pt), idx < game.revealed.count else {
            return false
        }

        if gestureRecognizer === doubleTapGR {
            // Double-tap ONLY activates on already-revealed numbered cells
            return game.status == .playing && game.revealed[idx] && game.adj[idx] > 0
        }
        if gestureRecognizer === longPressGR {
            // Long-press ONLY activates on closed cells during active gameplay
            return game.status == .playing && !game.revealed[idx]
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Closed cells: singleTap fires IMMEDIATELY (0ms delay), never waiting for doubleTap!
        // Opened numbered cells: singleTap yields to doubleTap so double-tap sweeps smoothly.
        if gestureRecognizer === singleTapGR && otherGestureRecognizer === doubleTapGR {
            let pt = gestureRecognizer.location(in: canvasView)
            if let idx = canvasView.cellIndex(at: pt), idx < game.revealed.count {
                return game.revealed[idx] && game.adj[idx] > 0
            }
            return false
        }
        if gestureRecognizer === singleTapGR && otherGestureRecognizer === longPressGR {
            return true
        }
        return false
    }
}

// MARK: - CoreGraphics High-FPS Vector Board Canvas

final class BoardCanvasView: UIView {
    private unowned let game: MinesweeperGame

    private var rows: Int = 9
    private var cols: Int = 9
    private var cellSize: CGFloat = 34
    private var gap: CGFloat = 2
    private var framePad: CGFloat = 6

    private var pressedIdx: Int? = nil
    private var touchOrigin: CGPoint = .zero
    private let holdRingLayer = CAShapeLayer()

    init(game: MinesweeperGame) {
        self.game = game
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear

        holdRingLayer.fillColor = UIColor.clear.cgColor
        holdRingLayer.strokeColor = UIColor.systemRed.cgColor
        holdRingLayer.lineWidth = 2.6
        holdRingLayer.lineCap = .round
        holdRingLayer.isHidden = true
        layer.addSublayer(holdRingLayer)

        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: BoardCanvasView, _) in
                self.setNeedsDisplay()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureGeometry(rows: Int, cols: Int, cellSize: CGFloat, gap: CGFloat, framePad: CGFloat) {
        self.rows = rows
        self.cols = cols
        self.cellSize = cellSize
        self.gap = gap
        self.framePad = framePad
        cancelHoldFeedback()
    }

    func cellIndex(at point: CGPoint) -> Int? {
        let x = point.x - framePad
        let y = point.y - framePad
        if x < 0 || y < 0 { return nil }
        let stride = cellSize + gap
        let c = Int(floor(x / stride))
        let r = Int(floor(y / stride))
        guard r >= 0 && r < rows && c >= 0 && c < cols else { return nil }
        return r * cols + c
    }

    private func rectForCell(_ idx: Int) -> CGRect {
        let r = idx / cols
        let c = idx % cols
        let x = framePad + CGFloat(c) * (cellSize + gap)
        let y = framePad + CGFloat(r) * (cellSize + gap)
        return CGRect(x: x, y: y, width: cellSize, height: cellSize)
    }

    // MARK: - Subtle Tactile Press & Long-Press Progress Ring

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first, (event?.allTouches?.count ?? 1) == 1 else {
            cancelHoldFeedback()
            return
        }
        let pt = touch.location(in: self)
        touchOrigin = pt
        guard let idx = cellIndex(at: pt), idx < game.revealed.count else { return }
        if !game.revealed[idx] && (game.status == .playing || game.status == .ready) {
            pressedIdx = idx
            setNeedsDisplay(rectForCell(idx).insetBy(dx: -4, dy: -4))
            if game.status == .playing {
                startHoldRing(at: idx)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard let touch = touches.first else { return }
        let pt = touch.location(in: self)
        if hypot(pt.x - touchOrigin.x, pt.y - touchOrigin.y) > 10.0 {
            cancelHoldFeedback()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        cancelHoldFeedback()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        cancelHoldFeedback()
    }

    private func startHoldRing(at idx: Int) {
        let rect = rectForCell(idx)
        let radius = max(12, cellSize * 0.62)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let path = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: -.pi / 2,
            endAngle: 1.5 * .pi,
            clockwise: true
        )
        holdRingLayer.removeAllAnimations()
        holdRingLayer.path = path.cgPath
        holdRingLayer.strokeColor = (game.flagged[idx] ? UIColor.systemBlue : UIColor.systemRed).cgColor
        holdRingLayer.strokeEnd = 0
        holdRingLayer.isHidden = false

        let anim = CABasicAnimation(keyPath: "strokeEnd")
        anim.fromValue = 0.0
        anim.toValue = 1.0
        anim.beginTime = CACurrentMediaTime() + 0.07
        anim.duration = 0.19
        anim.fillMode = .backwards
        anim.isRemovedOnCompletion = false
        holdRingLayer.add(anim, forKey: "holdProgress")
    }

    func finishHoldFeedback() {
        cancelHoldFeedback()
    }

    func cancelHoldFeedback() {
        holdRingLayer.removeAllAnimations()
        holdRingLayer.isHidden = true
        if let prev = pressedIdx {
            pressedIdx = nil
            setNeedsDisplay(rectForCell(prev).insetBy(dx: -4, dy: -4))
        }
    }

    // MARK: - CoreGraphics Vector Rendering

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let isDark = traitCollection.userInterfaceStyle == .dark

        // Palette tokens matching Light / Dark iOS 26 aesthetic
        let boardBg = isDark
            ? UIColor(red: 0.07, green: 0.10, blue: 0.16, alpha: 1)
            : UIColor(red: 0.80, green: 0.84, blue: 0.89, alpha: 1)
        let tileClosed = isDark
            ? UIColor(red: 0.16, green: 0.21, blue: 0.30, alpha: 1)
            : UIColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1)
        let tileClosedTop = isDark
            ? UIColor(red: 0.23, green: 0.30, blue: 0.42, alpha: 1)
            : UIColor(red: 0.98, green: 0.99, blue: 1.00, alpha: 1)
        let tileClosedBottom = isDark
            ? UIColor(red: 0.09, green: 0.13, blue: 0.20, alpha: 1)
            : UIColor(red: 0.72, green: 0.77, blue: 0.84, alpha: 1)
        let tilePressed = isDark
            ? UIColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 1)
            : UIColor(red: 0.82, green: 0.86, blue: 0.91, alpha: 1)
        let tileOpen = isDark
            ? UIColor(red: 0.09, green: 0.12, blue: 0.19, alpha: 1)
            : UIColor(red: 0.97, green: 0.98, blue: 0.99, alpha: 1)
        let tileOpenBorder = isDark
            ? UIColor(red: 0.14, green: 0.19, blue: 0.28, alpha: 1)
            : UIColor(red: 0.86, green: 0.89, blue: 0.93, alpha: 1)
        let tileExploded = isDark
            ? UIColor(red: 0.65, green: 0.12, blue: 0.15, alpha: 0.55)
            : UIColor(red: 0.99, green: 0.86, blue: 0.86, alpha: 1)

        // Draw outer rounded board frame
        let framePath = UIBezierPath(roundedRect: bounds, cornerRadius: 14)
        boardBg.setFill()
        framePath.fill()

        let n = rows * cols
        guard game.revealed.count == n else { return }

        let hintClues = Set(game.currentHint?.clues ?? [])
        let hintSafes = Set(game.currentHint?.safes ?? [])
        let hintMines = Set(game.currentHint?.mines ?? [])
        let flashSet = game.flashCells
        let isLost = (game.status == .lost)

        let cornerRadius = max(3.0, cellSize * 0.18)
        let fontSize = max(9.0, cellSize * 0.56)
        let font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        let roundedFont: UIFont
        if let desc = font.fontDescriptor.withDesign(.rounded) {
            roundedFont = UIFont(descriptor: desc, size: fontSize)
        } else {
            roundedFont = font
        }

        for i in 0..<n {
            let cellRect = rectForCell(i)
            if !cellRect.intersects(rect) { continue }

            let isRev = game.revealed[i]
            let isFlag = game.flagged[i]
            let isMine = game.mines[i]
            let isExploded = (isLost && i == game.explodedIdx)
            let isWrongFlag = (isLost && isFlag && !isMine)
            let isUnflaggedMineOnLoss = (isLost && isMine && !isFlag)
            let isHintClue = hintClues.contains(i)
            let isHintSafe = hintSafes.contains(i)
            let isHintMine = hintMines.contains(i)
            let isFlashed = flashSet.contains(i)

            let path = UIBezierPath(roundedRect: cellRect, cornerRadius: cornerRadius)

            if isExploded {
                tileExploded.setFill()
                path.fill()
                UIColor.systemRed.setStroke()
                path.lineWidth = 1.6
                path.stroke()
                drawMine(in: cellRect, ctx: ctx, exploded: true, isDark: isDark)
            } else if isWrongFlag {
                (isDark ? UIColor.systemRed.withAlphaComponent(0.28) : UIColor(red: 1.0, green: 0.92, blue: 0.92, alpha: 1)).setFill()
                path.fill()
                UIColor.systemRed.setStroke()
                path.lineWidth = 1.4
                path.stroke()
                drawWrongFlag(in: cellRect, ctx: ctx)
            } else if isUnflaggedMineOnLoss {
                tileOpen.setFill()
                path.fill()
                tileOpenBorder.setStroke()
                path.lineWidth = 0.8
                path.stroke()
                drawMine(in: cellRect, ctx: ctx, exploded: false, isDark: isDark)
            } else if isRev {
                if isHintClue {
                    (isDark ? UIColor.systemOrange.withAlphaComponent(0.24) : UIColor(red: 1.0, green: 0.97, blue: 0.88, alpha: 1)).setFill()
                } else {
                    tileOpen.setFill()
                }
                path.fill()

                if isHintClue {
                    UIColor.systemOrange.setStroke()
                    path.lineWidth = 1.8
                } else {
                    tileOpenBorder.setStroke()
                    path.lineWidth = 0.75
                }
                path.stroke()

                let val = Int(game.adj[i])
                if val > 0 {
                    drawNumber(val, in: cellRect, font: roundedFont, isDark: isDark)
                }
            } else {
                // Closed tile
                let isPressed = (pressedIdx == i)
                if isHintSafe {
                    (isDark ? UIColor.systemGreen.withAlphaComponent(0.38) : UIColor(red: 0.86, green: 0.99, blue: 0.90, alpha: 1)).setFill()
                    path.fill()
                } else if isHintMine {
                    (isDark ? UIColor.systemRed.withAlphaComponent(0.40) : UIColor(red: 0.99, green: 0.89, blue: 0.89, alpha: 1)).setFill()
                    path.fill()
                } else if isFlashed {
                    UIColor.systemBlue.withAlphaComponent(isDark ? 0.35 : 0.22).setFill()
                    path.fill()
                } else {
                    (isPressed ? tilePressed : tileClosed).setFill()
                    path.fill()

                    // Subtle tactile bevel (top highlight + bottom shade)
                    if !isPressed && cellSize >= 14 {
                        ctx.saveGState()
                        path.addClip()
                        let bevelH = max(1.2, cellSize * 0.065)
                        tileClosedTop.setFill()
                        ctx.fill(CGRect(x: cellRect.minX, y: cellRect.minY, width: cellRect.width, height: bevelH))
                        tileClosedBottom.setFill()
                        ctx.fill(CGRect(x: cellRect.minX, y: cellRect.maxY - bevelH, width: cellRect.width, height: bevelH))
                        ctx.restoreGState()
                    }
                }

                if isHintSafe {
                    UIColor.systemGreen.setStroke()
                    path.lineWidth = 2.0
                    path.stroke()
                } else if isHintMine {
                    UIColor.systemRed.setStroke()
                    path.lineWidth = 2.0
                    path.stroke()
                } else if isFlashed {
                    UIColor.systemBlue.setStroke()
                    path.lineWidth = 1.6
                    path.stroke()
                }

                if isFlag {
                    drawFlag(in: cellRect, ctx: ctx, isDark: isDark)
                }
            }
        }
    }

    private func numberColor(_ n: Int, isDark: Bool) -> UIColor {
        if isDark {
            switch n {
            case 1: return UIColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 1)
            case 2: return UIColor(red: 0.29, green: 0.87, blue: 0.50, alpha: 1)
            case 3: return UIColor(red: 0.97, green: 0.44, blue: 0.44, alpha: 1)
            case 4: return UIColor(red: 0.65, green: 0.55, blue: 0.98, alpha: 1)
            case 5: return UIColor(red: 0.98, green: 0.57, blue: 0.24, alpha: 1)
            case 6: return UIColor(red: 0.18, green: 0.83, blue: 0.75, alpha: 1)
            case 7: return UIColor(red: 0.89, green: 0.91, blue: 0.94, alpha: 1)
            default: return UIColor(red: 0.58, green: 0.64, blue: 0.72, alpha: 1)
            }
        } else {
            switch n {
            case 1: return UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1)
            case 2: return UIColor(red: 0.08, green: 0.50, blue: 0.24, alpha: 1)
            case 3: return UIColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1)
            case 4: return UIColor(red: 0.26, green: 0.22, blue: 0.79, alpha: 1)
            case 5: return UIColor(red: 0.60, green: 0.11, blue: 0.11, alpha: 1)
            case 6: return UIColor(red: 0.06, green: 0.46, blue: 0.43, alpha: 1)
            case 7: return UIColor(red: 0.12, green: 0.16, blue: 0.23, alpha: 1)
            default: return UIColor(red: 0.39, green: 0.45, blue: 0.55, alpha: 1)
            }
        }
    }

    private func drawNumber(_ val: Int, in rect: CGRect, font: UIFont, isDark: Bool) {
        let str = "\(val)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: numberColor(val, isDark: isDark)
        ]
        let size = str.size(withAttributes: attrs)
        let pt = CGPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5)
        str.draw(at: pt, withAttributes: attrs)
    }

    private func drawFlag(in rect: CGRect, ctx: CGContext, isDark: Bool) {
        let s = rect.width
        let ox = rect.minX
        let oy = rect.minY
        let mastColor = isDark ? UIColor(white: 0.85, alpha: 1) : UIColor(red: 0.28, green: 0.33, blue: 0.41, alpha: 1)

        ctx.saveGState()
        // Mast & base
        mastColor.setStroke()
        ctx.setLineWidth(max(1.3, s * 0.08))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: ox + s * 0.34, y: oy + s * 0.20))
        ctx.addLine(to: CGPoint(x: ox + s * 0.34, y: oy + s * 0.80))
        ctx.move(to: CGPoint(x: ox + s * 0.24, y: oy + s * 0.80))
        ctx.addLine(to: CGPoint(x: ox + s * 0.52, y: oy + s * 0.80))
        ctx.strokePath()

        // Vermilion pennant
        UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1).setFill()
        ctx.beginPath()
        ctx.move(to: CGPoint(x: ox + s * 0.37, y: oy + s * 0.21))
        ctx.addLine(to: CGPoint(x: ox + s * 0.79, y: oy + s * 0.36))
        ctx.addLine(to: CGPoint(x: ox + s * 0.37, y: oy + s * 0.54))
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawWrongFlag(in rect: CGRect, ctx: CGContext) {
        let s = rect.width
        let ox = rect.minX
        let oy = rect.minY
        ctx.saveGState()
        UIColor.systemRed.setStroke()
        ctx.setLineWidth(max(1.5, s * 0.095))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: ox + s * 0.25, y: oy + s * 0.25))
        ctx.addLine(to: CGPoint(x: ox + s * 0.75, y: oy + s * 0.75))
        ctx.move(to: CGPoint(x: ox + s * 0.75, y: oy + s * 0.25))
        ctx.addLine(to: CGPoint(x: ox + s * 0.25, y: oy + s * 0.75))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawMine(in rect: CGRect, ctx: CGContext, exploded: Bool, isDark: Bool) {
        let s = rect.width
        let cx = rect.midX
        let cy = rect.midY
        let bodyR = s * 0.21
        let spikeR = s * 0.33
        let color = exploded ? UIColor.systemRed : (isDark ? UIColor(white: 0.92, alpha: 1) : UIColor(red: 0.12, green: 0.16, blue: 0.23, alpha: 1))

        ctx.saveGState()
        color.setStroke()
        ctx.setLineWidth(max(1.3, s * 0.08))
        ctx.setLineCap(.round)
        for k in 0..<4 {
            let ang = CGFloat(k) * .pi / 4.0
            let dx = cos(ang) * spikeR
            let dy = sin(ang) * spikeR
            ctx.move(to: CGPoint(x: cx - dx, y: cy - dy))
            ctx.addLine(to: CGPoint(x: cx + dx, y: cy + dy))
        }
        ctx.strokePath()

        color.setFill()
        ctx.fillEllipse(in: CGRect(x: cx - bodyR, y: cy - bodyR, width: bodyR * 2, height: bodyR * 2))

        let glintR = max(1.0, s * 0.055)
        (exploded ? UIColor(red: 1.0, green: 0.94, blue: 0.54, alpha: 1) : UIColor.white.withAlphaComponent(0.85)).setFill()
        ctx.fillEllipse(in: CGRect(x: cx - bodyR * 0.55, y: cy - bodyR * 0.55, width: glintR * 2, height: glintR * 2))
        ctx.restoreGState()
    }
}
#endif
