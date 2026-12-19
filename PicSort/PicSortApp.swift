import SwiftUI

extension Notification.Name {
    static let picSortStartSlideshow = Notification.Name("picSortStartSlideshow")
    static let picSortStartCrop = Notification.Name("picSortStartCrop")
}

@main
struct PicSortApp: App {
    @State private var store = ImageSortStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .frame(minWidth: 960, minHeight: 640)
        }
        .commands {
            PicSortCommands(store: store)
        }

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}

private struct PicSortCommands: Commands {
    let store: ImageSortStore

    var body: some Commands {
            CommandGroup(replacing: .newItem) {
                Button("打开文件夹…") {
                    store.openFolder()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("在 Finder 中显示") {
                    store.revealFolderInFinder()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(store.folderURL == nil)

                Menu("最近打开的文件夹") {
                    if store.recentFolders.isEmpty {
                        Text("无记录")
                    } else {
                        ForEach(store.recentFolders.prefix(ImageSortStore.maxRecentFolders), id: \.path) { url in
                            Button(url.lastPathComponent) {
                                store.loadFolder(url)
                            }
                            .help(url.path)
                        }
                        Divider()
                        Button("清除菜单") {
                            store.clearRecentFolders()
                        }
                    }
                }

                Button("刷新") {
                    store.refreshFolder()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.folderURL == nil)

                Button("重命名") {
                    store.beginInlineRename()
                }
                .disabled(store.focusedItem == nil && store.selectedIDs.count != 1)

                Divider()
                Button("存储分组配置") {
                    store.saveProject()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!store.canSaveOrLoadProject)
                Button("载入分组") {
                    store.loadProject()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(store.folderURL == nil || !store.projectFileExists)
            }
            CommandMenu("查看") {
                Button("重命名模式") {
                    store.appMode = .sort
                }
                .disabled(store.appMode == .sort)
                Button("转换模式") {
                    store.appMode = .convert
                }
                .disabled(store.appMode == .convert)
                Button("裁切模式") {
                    store.appMode = .edgeCrop
                }
                .disabled(store.appMode == .edgeCrop)
                Divider()
                Button("幻灯片") {
                    NotificationCenter.default.post(name: .picSortStartSlideshow, object: nil)
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(store.displayedItems.isEmpty)
            }
            CommandMenu("转换") {
                Button("转换选中或当前池") {
                    store.appMode = .convert
                    store.prepareConvert(scope: .selection)
                }
                .disabled(!store.canConvert)
                Button("转换当前池全部") {
                    store.appMode = .convert
                    store.prepareConvert(scope: .allDisplayed)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!store.canConvert || store.appMode != .convert)
            }
            CommandMenu("裁切") {
                Button("裁切当前图片") {
                    NotificationCenter.default.post(name: .picSortStartCrop, object: nil)
                }
                .disabled(store.focusedItem == nil && store.displayedItems.isEmpty)
                Divider()
                Button("执行批量边缘裁切…") {
                    store.appMode = .edgeCrop
                    store.prepareEdgeCrop(
                        scope: store.selectedIDs.isEmpty ? .allDisplayed : .selection
                    )
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!store.canEdgeCrop || store.appMode != .edgeCrop)
            }
            CommandMenu("排序") {
                ForEach(FileSortKey.allCases) { key in
                    Button("按\(key.title)") {
                        store.setFileSortKey(key)
                    }
                    .disabled(store.displayedItems.isEmpty)
                }
                Divider()
                Button("升序") {
                    store.setFileSortAscending(true)
                }
                .disabled(store.displayedItems.isEmpty || store.fileSortAscending)
                Button("降序") {
                    store.setFileSortAscending(false)
                }
                .disabled(store.displayedItems.isEmpty || !store.fileSortAscending)
                Divider()
                Button("置顶") { store.moveSelectionToTop() }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    .disabled(store.selectedIDs.isEmpty)
                Button("置底") { store.moveSelectionToBottom() }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    .disabled(store.selectedIDs.isEmpty)
                Button("上移") { store.moveSelectionUp() }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .disabled(store.selectedIDs.isEmpty)
                Button("下移") { store.moveSelectionDown() }
                    .keyboardShortcut(.downArrow, modifiers: .command)
                    .disabled(store.selectedIDs.isEmpty)
                Divider()
                Button("新建暂存组") { store.createGroup() }
                    .disabled(store.items.isEmpty)
                Button("用选中项新建分组") { store.createGroupWithSelection() }
                    .disabled(store.selectedIDs.isEmpty)
                Divider()
                Button("移到废纸篓") { store.deleteSelection() }
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(!store.canDeleteSelection)
                Divider()
                Button("重命名选中") { store.prepareExecute(scope: .selection) }
                    .disabled(store.selectedIDs.isEmpty || store.appMode != .sort)
                Button("重命名当前组") {
                    if let id = store.activeGroupID {
                        store.prepareExecute(scope: .group(id))
                    }
                }
                .disabled((store.activeGroup?.itemIDs.isEmpty ?? true) || store.appMode != .sort)
                Button("执行重命名") { store.prepareExecute(scope: .all) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!store.canExecute || store.appMode != .sort)
            }
    }
}
