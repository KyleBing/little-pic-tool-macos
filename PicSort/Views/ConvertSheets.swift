import SwiftUI

/// Pre-convert confirmation with readable summary.
struct ConvertConfirmSheet: View {
    @EnvironmentObject private var store: ImageSortStore
    @Environment(\.dismiss) private var dismiss

    private var targets: [ImageItem] { store.convertTargetItems }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summaryCards
                    sampleList
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: 440, height: 460)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("确认转换")
                    .font(.title3.weight(.semibold))
                Text("即将处理 \(targets.count) 张图片")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
    }

    private var summaryCards: some View {
        VStack(spacing: 10) {
            ConvertInfoRow(title: "目标格式", value: store.convertFormat.title)
            if let quality = store.convertQualitySummary {
                ConvertInfoRow(title: "质量", value: quality)
            }
            ConvertInfoRow(title: "输出尺寸", value: store.convertResizeSummary)
            ConvertInfoRow(title: "源文件体积", value: ByteFormat.string(store.pendingConvertSourceBytes))
            ConvertInfoRow(title: "输出位置", value: store.convertDestination.title)
            Text(store.convertDestinationDescription)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private var sampleList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("文件预览")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(targets.prefix(8)) { item in
                HStack(spacing: 8) {
                    Text(item.displayName)
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("\(item.originalName).\(store.convertFormat.fileExtension)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.caption)
            }
            if targets.count > 8 {
                Text("…另有 \(targets.count - 8) 张")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Text("同名不会覆盖，冲突时自动加 _1、_2…")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
    }

    private var footer: some View {
        HStack {
            Button("取消") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Spacer()
            Button("开始转换") {
                dismiss()
                store.executeConvert()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }
}

/// Post-convert / post-crop result with size delta and delete-originals action.
struct ConvertResultSheet: View {
    @EnvironmentObject private var store: ImageSortStore
    @Environment(\.dismiss) private var dismiss

    private var result: ConvertJobResult {
        store.lastConvertResult ?? ConvertJobResult()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statsRow
                    sizeBlock
                    if !result.records.isEmpty {
                        recordList
                    }
                    if !result.errors.isEmpty {
                        errorList
                    }
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: 460, height: 500)
        .alert("删除原文件", isPresented: $store.showDeleteConvertedSourcesConfirm) {
            Button("取消", role: .cancel) {}
            Button("移到废纸篓", role: .destructive) {
                store.deleteConvertedSources()
            }
        } message: {
            Text("将把本次成功转换的 \(result.records.count) 个原文件移到废纸篓，转换后的新文件会保留。")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: result.failed > 0 && result.converted == 0
                  ? "xmark.circle.fill"
                  : "checkmark.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(result.failed > 0 && result.converted == 0 ? .red : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.lastJobKind.doneTitle)
                    .font(.title3.weight(.semibold))
                Text(
                    store.lastJobKind == .edgeCrop
                        ? "已按设定裁切并替换原文件"
                        : (result.outputDirectoryPath.isEmpty ? " " : result.outputDirectoryPath)
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
    }

    private var statsRow: some View {
        HStack(spacing: 10) {
            ConvertStatChip(title: "成功", value: "\(result.converted)", tint: .green)
            ConvertStatChip(title: "跳过", value: "\(result.skipped)", tint: .secondary)
            ConvertStatChip(title: "失败", value: "\(result.failed)", tint: result.failed > 0 ? .red : .secondary)
        }
    }

    private var sizeBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("体积变化")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            if result.converted == 0 {
                Text("没有生成新文件")
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("转换前")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(ByteFormat.string(result.beforeBytes))
                            .font(.title3.monospacedDigit().weight(.semibold))
                    }
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("转换后")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(ByteFormat.string(result.afterBytes))
                            .font(.title3.monospacedDigit().weight(.semibold))
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("变化")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(deltaLabel)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(deltaColor)
                    }
                }

                ConvertSizeBar(before: result.beforeBytes, after: result.afterBytes)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private var deltaLabel: String {
        let saved = result.savedBytes
        if saved == 0 { return "持平" }
        let pct = abs(result.sizeChangeRatio) * 100
        let pctText = String(format: "%.0f%%", pct)
        if saved > 0 {
            return "−\(ByteFormat.string(saved)) (\(pctText))"
        }
        return "+\(ByteFormat.string(-saved)) (\(pctText))"
    }

    private var deltaColor: Color {
        if result.savedBytes > 0 { return .green }
        if result.savedBytes < 0 { return .orange }
        return .secondary
    }

    private var recordList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已转换文件")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(result.records.prefix(10)) { record in
                HStack(spacing: 8) {
                    Text(record.sourceName)
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(record.destinationName)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(recordDelta(record))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(record.savedPositive ? .green : (record.beforeBytes == record.afterBytes ? .secondary : .orange))
                }
                .font(.caption)
            }
            if result.records.count > 10 {
                Text("…另有 \(result.records.count - 10) 项")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func recordDelta(_ record: ConvertedFileRecord) -> String {
        let delta = record.beforeBytes - record.afterBytes
        if delta == 0 { return "持平" }
        return delta > 0 ? "−\(ByteFormat.string(delta))" : "+\(ByteFormat.string(-delta))"
    }

    private var errorList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("失败详情")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
            ForEach(Array(result.errors.prefix(6).enumerated()), id: \.offset) { _, message in
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            if store.canDeleteConvertedSources {
                Button(role: .destructive) {
                    store.prepareDeleteConvertedSources()
                } label: {
                    Label("删除原文件", systemImage: "trash")
                }
                .help("将本次成功转换的原文件移到废纸篓")
            }
            Spacer()
            Button("完成") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }
}

private extension ConvertedFileRecord {
    var savedPositive: Bool { beforeBytes > afterBytes }
}

private struct ConvertInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .fontWeight(.medium)
                .multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}

private struct ConvertStatChip: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title2.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ConvertSizeBar: View {
    let before: Int64
    let after: Int64

    var body: some View {
        GeometryReader { geo in
            let maxBytes = max(before, after, 1)
            let beforeWidth = max(4, geo.size.width * CGFloat(before) / CGFloat(maxBytes))
            let afterWidth = max(4, geo.size.width * CGFloat(after) / CGFloat(maxBytes))
            VStack(alignment: .leading, spacing: 6) {
                Capsule()
                    .fill(Color.secondary.opacity(0.35))
                    .frame(width: beforeWidth, height: 8)
                Capsule()
                    .fill(after <= before ? Color.green.opacity(0.85) : Color.orange.opacity(0.85))
                    .frame(width: afterWidth, height: 8)
            }
        }
        .frame(height: 22)
    }
}
