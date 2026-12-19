import SwiftUI
import AppKit

/// Measure edges on a probe image, set crop px, then run in-place crop.
struct EdgeCropConfirmSheet: View {
    @Environment(ImageSortStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var probeImage: NSImage?
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var magnifyBase: CGFloat = 1
    @State private var dragStart: CGSize = .zero
    @State private var measureLabel: String?

    private let minZoom: CGFloat = 0.5
    private let maxZoom: CGFloat = 16

    private var targets: [ImageItem] { store.convertTargetItems }
    private var probe: ImageItem? { store.edgeCropProbeItem }
    private var insets: EdgeCropInsets { store.edgeCropInsets }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                measurePane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                controlsPane
                    .frame(width: 260)
            }
            Divider()
            footer
        }
        .frame(width: 920, height: 640)
        .task(id: probe?.url) {
            await loadProbe()
            resetView()
        }
        .background(
            ScrollWheelZoomMonitor(
                zoom: $zoom,
                magnifyBase: $magnifyBase,
                minZoom: minZoom,
                maxZoom: maxZoom
            )
        )
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "crop")
                .font(.system(size: 26))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("边缘裁切")
                    .font(.title3.weight(.semibold))
                Text(
                    store.edgeCropOutputMode == .replaceOriginal
                        ? "放大边缘量取像素 → 填写上下左右 → 执行后直接替换原文件（不转换格式）"
                        : "放大边缘量取像素 → 填写上下左右 → 执行后在原目录生成新文件（不转换格式）"
                )
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text("\(targets.count) 张")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    private var measurePane: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.88)

                if let probeImage {
                    let fitted = fittedSize(for: probeImage.size, in: geo.size)
                    let display = CGSize(width: fitted.width * zoom, height: fitted.height * zoom)
                    let pixelW = max(probeImage.size.width, 1)
                    let pixelH = max(probeImage.size.height, 1)

                    ZStack {
                        Image(nsImage: probeImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: display.width, height: display.height)

                        cropGuideOverlay(
                            display: display,
                            pixelW: pixelW,
                            pixelH: pixelH
                        )
                        .frame(width: display.width, height: display.height)
                        .allowsHitTesting(false)

                        Rectangle()
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                            .frame(width: display.width, height: display.height)
                    }
                    .offset(pan)
                    .gesture(dragGesture)
                    .simultaneousGesture(magnifyGesture)
                    .onTapGesture(count: 2) {
                        if abs(zoom - 1) < 0.01 {
                            zoom = 3
                            magnifyBase = 3
                        } else {
                            resetView()
                        }
                    }
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let ix = Int((location.x / display.width * pixelW).rounded(.down))
                            let iy = Int((location.y / display.height * pixelH).rounded(.down))
                            if ix >= 0, iy >= 0, ix < Int(pixelW), iy < Int(pixelH) {
                                let fromRight = Int(pixelW) - 1 - ix
                                let fromBottom = Int(pixelH) - 1 - iy
                                measureLabel = "\(ix),\(iy)  左\(ix) 上\(iy) 右\(fromRight) 下\(fromBottom)"
                            } else {
                                measureLabel = nil
                            }
                        case .ended:
                            measureLabel = nil
                        }
                    }
                } else {
                    ProgressView()
                        .tint(.white)
                }

                VStack {
                    HStack {
                        if let probe {
                            Text(probe.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.45), in: Capsule())
                        }
                        Spacer()
                        if let measureLabel {
                            Text(measureLabel)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.55), in: Capsule())
                        }
                        Text("\(Int((zoom * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    .padding(12)
                    Spacer()
                    Text("滚轮缩放 · 拖移平移 · 双击放大/还原 · 红区为将裁掉的边缘")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.bottom, 10)
                }
            }
            .clipped()
        }
    }

    private func cropGuideOverlay(display: CGSize, pixelW: CGFloat, pixelH: CGFloat) -> some View {
        let top = CGFloat(insets.top) / pixelH * display.height
        let bottom = CGFloat(insets.bottom) / pixelH * display.height
        let left = CGFloat(insets.left) / pixelW * display.width
        let right = CGFloat(insets.right) / pixelW * display.width
        return ZStack(alignment: .topLeading) {
            // Top band
            Rectangle()
                .fill(Color.red.opacity(0.35))
                .frame(width: display.width, height: max(0, top))
            // Bottom band
            Rectangle()
                .fill(Color.red.opacity(0.35))
                .frame(width: display.width, height: max(0, bottom))
                .frame(maxHeight: .infinity, alignment: .bottom)
            // Left band
            Rectangle()
                .fill(Color.red.opacity(0.35))
                .frame(width: max(0, left), height: max(0, display.height - top - bottom))
                .offset(y: top)
            // Right band
            HStack {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(Color.red.opacity(0.35))
                    .frame(width: max(0, right), height: max(0, display.height - top - bottom))
                    .offset(y: top)
            }
        }
        .frame(width: display.width, height: display.height)
    }

    private var controlsPane: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 16) {
            Text("裁切数值")
                .font(.headline)

            Toggle("分别设置四边", isOn: $store.convertCropPerSide)

            if store.convertCropPerSide {
                sideField("上", value: $store.convertCropTop)
                sideField("右", value: $store.convertCropRight)
                sideField("下", value: $store.convertCropBottom)
                sideField("左", value: $store.convertCropLeft)
            } else {
                sideField("四周", value: store.edgeCropAllBinding)
            }

            if let probe, let probeImage {
                let outW = max(0, Int(probeImage.size.width) - insets.left - insets.right)
                let outH = max(0, Int(probeImage.size.height) - insets.top - insets.bottom)
                Text("取样图 \(Int(probeImage.size.width))×\(Int(probeImage.size.height))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("裁后约 \(outW)×\(outH)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(outW > 0 && outH > 0 ? Color.secondary : Color.red)
                Text(probe.displayName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }

            Text(
                store.edgeCropOutputMode == .replaceOriginal
                    ? "将应用到选中/当前池共 \(targets.count) 张，完成后直接替换原文件。"
                    : "将应用到选中/当前池共 \(targets.count) 张，完成后在原目录生成新文件（保留原图）。"
            )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            Button("适应窗口") {
                resetView()
            }
            .disabled(abs(zoom - 1) < 0.01 && pan == .zero)
        }
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func sideField(_ title: String, value: Binding<Int>) -> some View {
        HStack {
            Text(title)
                .frame(width: 36, alignment: .leading)
            TextField("0", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
            Text("px")
                .foregroundStyle(.secondary)
            Stepper("", value: value, in: 0...8000)
                .labelsHidden()
        }
    }

    private var footer: some View {
        HStack {
            Button("取消") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(store.edgeCropOutputMode == .replaceOriginal ? "执行裁切并替换原图" : "执行裁切并生成新文件") {
                store.executeEdgeCrop()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!store.canExecuteEdgeCrop)
            .keyboardShortcut(.defaultAction)
            .help(
                store.edgeCropInsets.isEmpty
                    ? "请先填写要裁掉的边缘像素"
                    : (store.edgeCropOutputMode == .replaceOriginal ? "裁切后直接覆盖原文件" : "裁切后在原目录生成新文件")
            )
        }
        .padding(16)
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard zoom > 1.01 else { return }
                pan = CGSize(
                    width: dragStart.width + value.translation.width,
                    height: dragStart.height + value.translation.height
                )
            }
            .onEnded { _ in
                dragStart = pan
            }
    }

    private var magnifyGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                zoom = min(maxZoom, max(minZoom, magnifyBase * value))
            }
            .onEnded { _ in
                magnifyBase = zoom
                if zoom <= 1.01 {
                    pan = .zero
                    dragStart = .zero
                }
            }
    }

    private func fittedSize(for imageSize: NSSize, in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    private func resetView() {
        zoom = 1
        pan = .zero
        magnifyBase = 1
        dragStart = .zero
        measureLabel = nil
    }

    private func loadProbe() async {
        guard let url = probe?.url else {
            probeImage = nil
            return
        }
        // Must use pixel-sized NSImage — NSImage(contentsOf:) uses points (often ½ on Retina).
        probeImage = await Task.detached(priority: .userInitiated) {
            ImageLoader.imageForPixelMeasure(at: url)
        }.value
    }
}
