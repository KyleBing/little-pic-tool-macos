
<img src="./PicSort/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="120"/>

# PicSort

macOS 图片排序重命名、格式转换与边缘裁切工具。打开文件夹后可在「排序」「转换」「裁切」三种模式间切换。


<img width="2032" height="1082" alt="Screenshot 2026-12-23 at 11 39 13" src="https://github.com/user-attachments/assets/464d1d71-d8eb-4fd2-94dd-146aac3fbfd7" />
<img width="2032" height="1082" alt="Screenshot 2026-12-23 at 11 39 26" src="https://github.com/user-attachments/assets/4289dca9-2456-4554-94ec-a72c939b6fe9" />
<img width="2032" height="1082" alt="Screenshot 2026-12-23 at 11 39 47" src="https://github.com/user-attachments/assets/bb7d7292-2db0-4e2f-89d7-879cc3d5f769" />


## 功能

### 共用
- 打开文件夹，加载常见图片格式（jpg / png / heic / webp 等）
- **列表模式** / **缩略图模式**
- 多选：`⌘` 点选切换，`⇧` 范围选择
- **空格预览**（内容区内查看，滚轮缩放 / 拖移平移；不全屏）
- **幻灯片**（全屏播放，可自定义间隔；播放时隐藏工具栏）

### 排序模式
- 拖动排序（列表与缩略图均支持）
- 暂存分组、按组命名
- 命名规则：查找替换（可开正则）、前缀、后缀（可分别勾选是否启用）；样式为序号 / 补零序号 / 原文件名
- 查找或正则会即时预览新文件名。正则查找支持 `()`、`[]` 等；替换为支持 `$1`、`$2`、`${1}`
- 非正则时，前缀、后缀和「替换为」可用 `{name}` 表示原文件名
- 排序或改命名规则后，点「执行重命名」才写入磁盘（两阶段重命名，避免冲突）

### 转换模式
- 目标格式：PNG / JPEG / HEIC / TIFF / GIF / WebP
- JPEG / HEIC / WebP 可调质量
- 输出尺寸：原尺寸 / 百分比 / 最大宽高（等比缩小，不放大）
- 输出位置：当前文件夹 / 子文件夹 `converted/` / 自选文件夹
- 保留原文件名只改扩展名；冲突时自动加 `_1`、`_2`…，不覆盖原文件

### 裁切模式
- 点「执行裁切」打开量取窗口：放大取样图边缘，填写上/右/下/左 px
- 确认后批量裁切并**直接替换原图**（不转换格式）

## 运行

```bash
cd /Users/kyle/Developer/pic-sort
xcodegen generate
open PicSort.xcodeproj
```

在 Xcode 中选择 **PicSort** scheme，按 `⌘R` 运行。

或命令行构建：

```bash
xcodebuild -scheme PicSort -configuration Debug build
```

## 快捷键

| 操作 | 快捷键 |
|------|--------|
| 打开文件夹 | ⌘O |
| 全选 | ⌘A |
| 空格预览大图 | Space（内容区；滚轮缩放，拖移平移，Esc / Space 关闭，↑↓←→ 切换） |
| 幻灯片 | ⇧⌘P（全屏；空格播放/暂停，↑↓←→ 切图，Esc 退出） |
| 上移 / 下移 | ⌘↑ / ⌘↓（排序模式） |
| 置顶 / 置底 | ⌥⌘↑ / ⌥⌘↓（排序模式） |
| 执行重命名 | ⌘↩（排序模式） |
| 转换当前池全部 | ⌘↩（转换模式） |
