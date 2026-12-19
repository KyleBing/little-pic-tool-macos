import SwiftUI

struct SettingsView: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section("缩略图") {
                Stepper("每行数量：\(store.thumbnailColumnsPerRow)", value: $store.thumbnailColumnsPerRow, in: 2...12)
                Picker("显示比例", selection: $store.thumbnailAspect) {
                    ForEach(ThumbnailAspect.allCases) { aspect in
                        Text(aspect.title).tag(aspect)
                    }
                }
                Picker("填充方式", selection: $store.thumbnailFitMode) {
                    ForEach(ThumbnailFitMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text("裁切填满会裁掉多余边缘；完整显示会留边，图片始终在框内。")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            Section("幻灯片") {
                HStack {
                    Text("播放间隔")
                    Spacer()
                    Text(intervalLabel)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { store.slideshowInterval },
                        set: { store.slideshowInterval = (min(max($0, 0.1), 30) * 10).rounded() / 10 }
                    ),
                    in: 0.1...30
                )
                HStack {
                    Text("0.1 秒")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("30 秒")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text("工具栏「幻灯片」或 ⇧⌘P 全屏播放。空格播放/暂停，↑↓←→ 切图，Esc 退出。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("未分组默认命名") {
                TextField("前缀", text: $store.namePrefix)
                Picker("样式", selection: $store.renamePattern) {
                    ForEach(RenamePattern.allCases) { pattern in
                        Text(pattern.title).tag(pattern)
                    }
                }
                Stepper("补零位数：\(store.padWidth)", value: $store.padWidth, in: 1...8)
                Stepper("起始序号：\(store.startIndex)", value: $store.startIndex, in: 0...99999)
                Text("新建暂存组会复制当前未分组命名；每个组可再单独修改。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("说明") {
                Text("排序阶段只调整内存中的顺序，不会改动磁盘文件。点击「执行重命名」后才会按最终顺序写入新文件名。")
                    .foregroundStyle(.secondary)
                Text("多选：⌘ 点击切换，⇧ 点击范围选择。列表与缩略图均可拖动排序。")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 480)
        .padding()
        .onChange(of: store.renamePattern) { _, _ in store.refreshPlannedNames() }
        .onChange(of: store.namePrefix) { _, _ in store.refreshPlannedNames() }
        .onChange(of: store.startIndex) { _, _ in store.refreshPlannedNames() }
        .onChange(of: store.padWidth) { _, _ in store.refreshPlannedNames() }
    }

    private var intervalLabel: String {
        let value = store.slideshowInterval
        if value == floor(value) {
            return "\(Int(value)) 秒"
        }
        return String(format: "%.1f 秒", value)
    }
}
