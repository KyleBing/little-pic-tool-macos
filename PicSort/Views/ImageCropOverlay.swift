import SwiftUI
import AppKit

enum CropAspectPreset: String, CaseIterable, Identifiable {
    case free
    case original
    case oneToOne
    case fourThree
    case threeFour
    case sixteenNine
    case nineSixteen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: return "自由"
        case .original: return "原比例"
        case .oneToOne: return "1:1"
        case .fourThree: return "4:3"
        case .threeFour: return "3:4"
        case .sixteenNine: return "16:9"
        case .nineSixteen: return "9:16"
        }
    }

    /// Target pixel width / height, or `nil` for freeform.
    func pixelRatio(for pixelSize: CGSize) -> CGFloat? {
        switch self {
        case .free: return nil
        case .original:
            guard pixelSize.width > 0, pixelSize.height > 0 else { return nil }
            return pixelSize.width / pixelSize.height
        case .oneToOne: return 1
        case .fourThree: return 4.0 / 3.0
        case .threeFour: return 3.0 / 4.0
        case .sixteenNine: return 16.0 / 9.0
        case .nineSixteen: return 9.0 / 16.0
        }
    }

    /// Equivalent width / height ratio in normalized `[0, 1] × [0, 1]` image space.
    func normalizedRatio(for pixelSize: CGSize) -> CGFloat? {
        guard let r = pixelRatio(for: pixelSize),
              pixelSize.width > 0, pixelSize.height > 0 else {
            return nil
        }
        return r * (pixelSize.height / pixelSize.width)
    }
}

enum CropHandle: Equatable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case top
    case bottom
    case left
    case right
    case move
}

/// Interactive crop selection overlay drawn directly over a fitted image.
/// `cropRect` uses normalized `[0, 1] × [0, 1]` coordinates with origin at top-left.
struct ImageCropOverlay: View {
    let displaySize: CGSize
    let pixelSize: CGSize
    @Binding var cropRect: CGRect
    let aspectPreset: CropAspectPreset

    static let handleMargin: CGFloat = 18

    @State private var activeHandle: CropHandle?
    @State private var dragStartRect: CGRect?
    @State private var cursorHandle: CropHandle?
    @State private var cursorDragging = false
    @State private var cursorPushed = false

    private var totalSize: CGSize {
        CGSize(
            width: displaySize.width + Self.handleMargin * 2,
            height: displaySize.height + Self.handleMargin * 2
        )
    }

    private var imageRect: CGRect {
        CGRect(origin: CGPoint(x: Self.handleMargin, y: Self.handleMargin), size: displaySize)
    }

    private var selectionRect: CGRect {
        CGRect(
            x: imageRect.minX + cropRect.minX * displaySize.width,
            y: imageRect.minY + cropRect.minY * displaySize.height,
            width: cropRect.width * displaySize.width,
            height: cropRect.height * displaySize.height
        )
    }

    private var minNormalizedSize: (w: CGFloat, h: CGFloat) {
        let pxW = max(pixelSize.width, 1)
        let pxH = max(pixelSize.height, 1)
        let minW: CGFloat = pxW <= 1 ? 1 : min(0.5, max(1 / pxW, 18 / max(displaySize.width, 1)))
        let minH: CGFloat = pxH <= 1 ? 1 : min(0.5, max(1 / pxH, 18 / max(displaySize.height, 1)))
        return (minW, minH)
    }

    var body: some View {
        let sel = selectionRect
        let img = imageRect
        let isDragging = activeHandle != nil

        ZStack(alignment: .topLeading) {
            // Dimmed region outside the crop selection (clipped to the image bounds).
            Canvas { context, _ in
                var mask = Path()
                mask.addRect(img)
                mask.addRect(sel)
                context.fill(mask, with: .color(.black.opacity(0.58)), style: FillStyle(eoFill: true))

                // Rule-of-thirds grid
                if sel.width > 48 && sel.height > 48 {
                    var grid = Path()
                    for i in 1...2 {
                        let frac = CGFloat(i) / 3
                        let x = sel.minX + sel.width * frac
                        let y = sel.minY + sel.height * frac
                        grid.move(to: CGPoint(x: x, y: sel.minY))
                        grid.addLine(to: CGPoint(x: x, y: sel.maxY))
                        grid.move(to: CGPoint(x: sel.minX, y: y))
                        grid.addLine(to: CGPoint(x: sel.maxX, y: y))
                    }
                    context.stroke(
                        grid,
                        with: .color(.white.opacity(isDragging ? 0.55 : 0.28)),
                        lineWidth: 0.75
                    )
                }

                // Crisp border with subtle dark halo so it stays visible on pure white images.
                let border = Path(sel)
                context.stroke(border, with: .color(.black.opacity(0.45)), lineWidth: 2.5)
                context.stroke(border, with: .color(.white), lineWidth: 1.5)
            }
            .allowsHitTesting(false)

            // Corner & edge drag handles
            handlesView(for: sel)
                .allowsHitTesting(false)
        }
        .frame(width: totalSize.width, height: totalSize.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    guard displaySize.width > 0, displaySize.height > 0 else { return }
                    if activeHandle == nil {
                        guard let hit = hitTest(value.startLocation, in: selectionRect) else { return }
                        activeHandle = hit
                        dragStartRect = cropRect
                        updateCursor(for: hit)
                    }
                    guard let handle = activeHandle, let start = dragStartRect else { return }
                    let dx = value.translation.width / displaySize.width
                    let dy = value.translation.height / displaySize.height
                    let minSize = minNormalizedSize
                    let normRatio = aspectPreset.normalizedRatio(for: pixelSize)
                    cropRect = Self.updatedCropRect(
                        start: start,
                        handle: handle,
                        dx: dx,
                        dy: dy,
                        minNormW: minSize.w,
                        minNormH: minSize.h,
                        normRatio: normRatio
                    )
                }
                .onEnded { value in
                    activeHandle = nil
                    dragStartRect = nil
                    updateCursor(for: hitTest(value.location, in: selectionRect))
                }
        )
        .onContinuousHover { phase in
            guard activeHandle == nil else { return }
            switch phase {
            case .active(let location):
                updateCursor(for: hitTest(location, in: selectionRect))
            case .ended:
                updateCursor(for: nil)
            }
        }
        .onDisappear {
            resetCursor()
        }
    }

    @ViewBuilder
    private func handlesView(for sel: CGRect) -> some View {
        let cornerLen = max(6, min(16, sel.width / 3, sel.height / 3))
        let thickness: CGFloat = 3
        let edgeLenX = max(8, min(22, sel.width - cornerLen * 2 - 8))
        let edgeLenY = max(8, min(22, sel.height - cornerLen * 2 - 8))
        let showEdgeBarsX = sel.width > cornerLen * 2 + 16
        let showEdgeBarsY = sel.height > cornerLen * 2 + 16

        Canvas { context, _ in
            context.addFilter(.shadow(color: .black.opacity(0.65), radius: 2, x: 0, y: 0))

            var path = Path()
            let t = thickness / 2

            // Top-left
            path.move(to: CGPoint(x: sel.minX - t, y: sel.minY + cornerLen))
            path.addLine(to: CGPoint(x: sel.minX - t, y: sel.minY - t))
            path.addLine(to: CGPoint(x: sel.minX + cornerLen, y: sel.minY - t))

            // Top-right
            path.move(to: CGPoint(x: sel.maxX - cornerLen, y: sel.minY - t))
            path.addLine(to: CGPoint(x: sel.maxX + t, y: sel.minY - t))
            path.addLine(to: CGPoint(x: sel.maxX + t, y: sel.minY + cornerLen))

            // Bottom-left
            path.move(to: CGPoint(x: sel.minX - t, y: sel.maxY - cornerLen))
            path.addLine(to: CGPoint(x: sel.minX - t, y: sel.maxY + t))
            path.addLine(to: CGPoint(x: sel.minX + cornerLen, y: sel.maxY + t))

            // Bottom-right
            path.move(to: CGPoint(x: sel.maxX - cornerLen, y: sel.maxY + t))
            path.addLine(to: CGPoint(x: sel.maxX + t, y: sel.maxY + t))
            path.addLine(to: CGPoint(x: sel.maxX + t, y: sel.maxY - cornerLen))

            // Edge midpoint bars
            if showEdgeBarsX {
                path.move(to: CGPoint(x: sel.midX - edgeLenX / 2, y: sel.minY - t))
                path.addLine(to: CGPoint(x: sel.midX + edgeLenX / 2, y: sel.minY - t))

                path.move(to: CGPoint(x: sel.midX - edgeLenX / 2, y: sel.maxY + t))
                path.addLine(to: CGPoint(x: sel.midX + edgeLenX / 2, y: sel.maxY + t))
            }
            if showEdgeBarsY {
                path.move(to: CGPoint(x: sel.minX - t, y: sel.midY - edgeLenY / 2))
                path.addLine(to: CGPoint(x: sel.minX - t, y: sel.midY + edgeLenY / 2))

                path.move(to: CGPoint(x: sel.maxX + t, y: sel.midY - edgeLenY / 2))
                path.addLine(to: CGPoint(x: sel.maxX + t, y: sel.midY + edgeLenY / 2))
            }

            context.stroke(
                path,
                with: .color(.white),
                style: StrokeStyle(lineWidth: thickness, lineCap: .round, lineJoin: .round)
            )
        }
    }

    // MARK: - Hit testing & cursor

    private func hitTest(_ point: CGPoint, in sel: CGRect) -> CropHandle? {
        let cornerRadius: CGFloat = 14
        let corners: [(CropHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: sel.minX, y: sel.minY)),
            (.topRight, CGPoint(x: sel.maxX, y: sel.minY)),
            (.bottomLeft, CGPoint(x: sel.minX, y: sel.maxY)),
            (.bottomRight, CGPoint(x: sel.maxX, y: sel.maxY))
        ]
        var bestCorner: (CropHandle, CGFloat)?
        for (handle, pt) in corners {
            let dist = hypot(point.x - pt.x, point.y - pt.y)
            if dist <= cornerRadius {
                if let current = bestCorner {
                    if dist < current.1 { bestCorner = (handle, dist) }
                } else {
                    bestCorner = (handle, dist)
                }
            }
        }
        if let bestCorner { return bestCorner.0 }

        let edgeTol: CGFloat = 12
        let nearTop = abs(point.y - sel.minY) <= edgeTol && point.x >= sel.minX && point.x <= sel.maxX
        let nearBottom = abs(point.y - sel.maxY) <= edgeTol && point.x >= sel.minX && point.x <= sel.maxX
        let nearLeft = abs(point.x - sel.minX) <= edgeTol && point.y >= sel.minY && point.y <= sel.maxY
        let nearRight = abs(point.x - sel.maxX) <= edgeTol && point.y >= sel.minY && point.y <= sel.maxY

        if nearTop && nearBottom {
            return abs(point.y - sel.minY) <= abs(point.y - sel.maxY) ? .top : .bottom
        }
        if nearLeft && nearRight {
            return abs(point.x - sel.minX) <= abs(point.x - sel.maxX) ? .left : .right
        }
        if nearTop { return .top }
        if nearBottom { return .bottom }
        if nearLeft { return .left }
        if nearRight { return .right }

        if sel.contains(point) { return .move }
        return nil
    }

    private func updateCursor(for handle: CropHandle?) {
        let isDraggingMove = activeHandle == .move
        guard handle != cursorHandle || isDraggingMove != cursorDragging else { return }
        cursorHandle = handle
        cursorDragging = isDraggingMove
        if let handle {
            let cursor = cursorForHandle(handle)
            if cursorPushed {
                NSCursor.pop()
            }
            cursor.push()
            cursorPushed = true
        } else {
            resetCursor()
        }
    }

    private func resetCursor() {
        cursorHandle = nil
        cursorDragging = false
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    private func cursorForHandle(_ handle: CropHandle) -> NSCursor {
        switch handle {
        case .top, .bottom:
            return .resizeUpDown
        case .left, .right:
            return .resizeLeftRight
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return .crosshair
        case .move:
            return activeHandle == .move ? .closedHand : .openHand
        }
    }

    // MARK: - Pure crop geometry

    /// Fit the largest rect matching `preset` inside `[0, 1] × [0, 1]`, centered near `current`.
    static func fittedRect(
        for preset: CropAspectPreset,
        around current: CGRect,
        pixelSize: CGSize
    ) -> CGRect {
        guard let normRatio = preset.normalizedRatio(for: pixelSize), normRatio > 0 else {
            return current
        }
        let w: CGFloat
        let h: CGFloat
        if normRatio >= 1 {
            w = 1
            h = 1 / normRatio
        } else {
            h = 1
            w = normRatio
        }
        let x = min(max(0, current.midX - w / 2), 1 - w)
        let y = min(max(0, current.midY - h / 2), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func updatedCropRect(
        start: CGRect,
        handle: CropHandle,
        dx: CGFloat,
        dy: CGFloat,
        minNormW: CGFloat,
        minNormH: CGFloat,
        normRatio: CGFloat?
    ) -> CGRect {
        if handle == .move {
            let x = min(max(0, start.minX + dx), 1 - start.width)
            let y = min(max(0, start.minY + dy), 1 - start.height)
            return CGRect(x: x, y: y, width: start.width, height: start.height)
        }

        guard let ratio = normRatio, ratio > 0 else {
            return updatedFreeformRect(
                start: start,
                handle: handle,
                dx: dx,
                dy: dy,
                minW: minNormW,
                minH: minNormH
            )
        }

        return updatedAspectRect(
            start: start,
            handle: handle,
            dx: dx,
            dy: dy,
            minW: minNormW,
            minH: minNormH,
            ratio: ratio
        )
    }

    private static func updatedFreeformRect(
        start: CGRect,
        handle: CropHandle,
        dx: CGFloat,
        dy: CGFloat,
        minW: CGFloat,
        minH: CGFloat
    ) -> CGRect {
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY

        switch handle {
        case .left:
            minX = min(max(0, start.minX + dx), maxX - minW)
        case .right:
            maxX = max(min(1, start.maxX + dx), minX + minW)
        case .top:
            minY = min(max(0, start.minY + dy), maxY - minH)
        case .bottom:
            maxY = max(min(1, start.maxY + dy), minY + minH)
        case .topLeft:
            minX = min(max(0, start.minX + dx), maxX - minW)
            minY = min(max(0, start.minY + dy), maxY - minH)
        case .topRight:
            maxX = max(min(1, start.maxX + dx), minX + minW)
            minY = min(max(0, start.minY + dy), maxY - minH)
        case .bottomLeft:
            minX = min(max(0, start.minX + dx), maxX - minW)
            maxY = max(min(1, start.maxY + dy), minY + minH)
        case .bottomRight:
            maxX = max(min(1, start.maxX + dx), minX + minW)
            maxY = max(min(1, start.maxY + dy), minY + minH)
        case .move:
            break
        }
        return CGRect(x: minX, y: minY, width: max(minW, maxX - minX), height: max(minH, maxY - minY))
    }

    private static func updatedAspectRect(
        start: CGRect,
        handle: CropHandle,
        dx: CGFloat,
        dy: CGFloat,
        minW: CGFloat,
        minH: CGFloat,
        ratio: CGFloat
    ) -> CGRect {
        func clampSize(proposedW: CGFloat, maxW: CGFloat, maxH: CGFloat) -> (CGFloat, CGFloat) {
            let effMaxW = min(maxW, maxH * ratio)
            let effMinW = min(effMaxW, max(minW, minH * ratio))
            let w = min(max(proposedW, effMinW), effMaxW)
            let h = w / ratio
            return (w, h)
        }

        switch handle {
        case .topLeft:
            let anchorX = start.maxX
            let anchorY = start.maxY
            let rawW = max(0, anchorX - (start.minX + dx))
            let rawH = max(0, anchorY - (start.minY + dy))
            let proposedW = max(rawW, rawH * ratio)
            let (w, h) = clampSize(proposedW: proposedW, maxW: anchorX, maxH: anchorY)
            return CGRect(x: anchorX - w, y: anchorY - h, width: w, height: h)

        case .topRight:
            let anchorX = start.minX
            let anchorY = start.maxY
            let rawW = max(0, (start.maxX + dx) - anchorX)
            let rawH = max(0, anchorY - (start.minY + dy))
            let proposedW = max(rawW, rawH * ratio)
            let (w, h) = clampSize(proposedW: proposedW, maxW: 1 - anchorX, maxH: anchorY)
            return CGRect(x: anchorX, y: anchorY - h, width: w, height: h)

        case .bottomLeft:
            let anchorX = start.maxX
            let anchorY = start.minY
            let rawW = max(0, anchorX - (start.minX + dx))
            let rawH = max(0, (start.maxY + dy) - anchorY)
            let proposedW = max(rawW, rawH * ratio)
            let (w, h) = clampSize(proposedW: proposedW, maxW: anchorX, maxH: 1 - anchorY)
            return CGRect(x: anchorX - w, y: anchorY, width: w, height: h)

        case .bottomRight:
            let anchorX = start.minX
            let anchorY = start.minY
            let rawW = max(0, (start.maxX + dx) - anchorX)
            let rawH = max(0, (start.maxY + dy) - anchorY)
            let proposedW = max(rawW, rawH * ratio)
            let (w, h) = clampSize(proposedW: proposedW, maxW: 1 - anchorX, maxH: 1 - anchorY)
            return CGRect(x: anchorX, y: anchorY, width: w, height: h)

        case .right:
            let left = start.minX
            let (w, h) = clampSize(proposedW: start.width + dx, maxW: 1 - left, maxH: 1)
            let y = min(max(0, start.midY - h / 2), 1 - h)
            return CGRect(x: left, y: y, width: w, height: h)

        case .left:
            let right = start.maxX
            let (w, h) = clampSize(proposedW: start.width - dx, maxW: right, maxH: 1)
            let y = min(max(0, start.midY - h / 2), 1 - h)
            return CGRect(x: right - w, y: y, width: w, height: h)

        case .bottom:
            let top = start.minY
            let proposedW = (start.height + dy) * ratio
            let (w, h) = clampSize(proposedW: proposedW, maxW: 1, maxH: 1 - top)
            let x = min(max(0, start.midX - w / 2), 1 - w)
            return CGRect(x: x, y: top, width: w, height: h)

        case .top:
            let bottom = start.maxY
            let proposedW = (start.height - dy) * ratio
            let (w, h) = clampSize(proposedW: proposedW, maxW: 1, maxH: bottom)
            let x = min(max(0, start.midX - w / 2), 1 - w)
            return CGRect(x: x, y: bottom - h, width: w, height: h)

        case .move:
            return start
        }
    }
}
