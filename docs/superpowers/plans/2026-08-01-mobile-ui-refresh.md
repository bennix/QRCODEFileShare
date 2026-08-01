# Mobile UI Refresh Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 将 iPhone 发送页和接收页改造成已确认的「清澈系统感」，不改变传输行为且不影响 macOS。

**Architecture:** 新增一个纯展示样式文件，集中管理手机端颜色、卡片、徽章、进度和按钮。`SendView` 与 `ReceiveView` 在 iOS 使用新的滚动卡片布局，在 macOS 保留当前结构；控制器及传输层接口不改。

**Tech Stack:** SwiftUI、SF Symbols、现有 Observation 控制器、Xcode iOS/macOS targets

---

## File Map

- Create: `OpticalFileTransfer/OpticalFileTransfer/Shared/MobileTransferStyle.swift`
  - 手机端颜色令牌、卡片修饰器、状态徽章、状态卡、进度卡与格式化工具。
- Modify: `OpticalFileTransfer/OpticalFileTransfer/Sender/SendView.swift`
  - iOS 发送页新布局；现有文件选择与发送行为原样接入。
- Modify: `OpticalFileTransfer/OpticalFileTransfer/Receiver/ReceiveView.swift`
  - iOS 接收页新布局；保留预览、导出、分享、重扫、重置、删除全部。
- Test: `OpticalFileTransfer/OpticalFileTransferTests/OpticalFileTransferTests.swift`
  - 增加文件大小格式化的确定性测试。

### Task 1: 建立手机端视觉组件

**Files:**
- Create: `OpticalFileTransfer/OpticalFileTransfer/Shared/MobileTransferStyle.swift`
- Test: `OpticalFileTransfer/OpticalFileTransferTests/OpticalFileTransferTests.swift`

- [ ] **Step 1: 写失败测试**

在测试文件增加：

```swift
@Test func transferByteFormatting() {
    #expect(TransferByteFormatter.string(from: 0) == "0 B")
    #expect(TransferByteFormatter.string(from: 1_024) == "1 KB")
    #expect(TransferByteFormatter.string(from: 1_572_864) == "1.5 MB")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run:

```bash
cd OpticalFileTransfer
xcodebuild -scheme OpticalFileTransfer \
  -destination 'platform=macOS' \
  -derivedDataPath ../.derivedData \
  test
```

Expected: 编译失败，提示找不到 `TransferByteFormatter`。

- [ ] **Step 3: 创建展示组件**

创建 `MobileTransferStyle.swift`，包含以下完整接口：

```swift
import SwiftUI

enum TransferPalette {
    static let canvas = Color(red: 245 / 255, green: 247 / 255, blue: 251 / 255)
    static let ink = Color(red: 23 / 255, green: 32 / 255, blue: 51 / 255)
    static let blue = Color(red: 23 / 255, green: 105 / 255, blue: 209 / 255)
    static let blueSoft = Color(red: 232 / 255, green: 241 / 255, blue: 255 / 255)
    static let success = Color(red: 8 / 255, green: 122 / 255, blue: 89 / 255)
    static let successSoft = Color(red: 223 / 255, green: 247 / 255, blue: 238 / 255)
}

enum TransferByteFormatter {
    static func string(from bytes: Int) -> String {
        guard bytes > 0 else { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

enum TransferBadgeTone {
    case neutral, active, success, failure

    var foreground: Color {
        switch self {
        case .neutral: .secondary
        case .active: TransferPalette.blue
        case .success: TransferPalette.success
        case .failure: .red
        }
    }

    var background: Color {
        switch self {
        case .neutral: Color.secondary.opacity(0.10)
        case .active: TransferPalette.blueSoft
        case .success: TransferPalette.successSoft
        case .failure: Color.red.opacity(0.10)
        }
    }
}

struct TransferStatusBadge: View {
    let title: String
    let tone: TransferBadgeTone

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tone.foreground)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tone.foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tone.background, in: Capsule())
    }
}

struct TransferCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.black.opacity(0.045), lineWidth: 1)
            }
            .shadow(color: Color(red: 39 / 255, green: 73 / 255, blue: 125 / 255).opacity(0.08),
                    radius: 18, y: 8)
    }
}

extension View {
    func transferCard() -> some View {
        modifier(TransferCardModifier())
    }
}

struct TransferStatusCard: View {
    let eyebrow: String
    let title: String
    let message: String
    let metadata: [String]
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow.uppercased())
                .font(.caption2.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(TransferPalette.ink)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(metadata, id: \.self) { value in
                Text(value)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transferCard()
    }
}

struct TransferProgressCard: View {
    let title: String
    let detail: String?
    let progress: Double

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(TransferPalette.blue)
            }
            ProgressView(value: progress)
                .tint(TransferPalette.blue)
                .scaleEffect(x: 1, y: 1.6)
        }
        .transferCard()
    }
}
```

- [ ] **Step 4: 运行测试确认通过**

运行 Step 2 命令。

Expected: `TransferByteFormatter` 测试通过；若系统格式化在当前区域产生不同空格，测试使用 `replacingOccurrences(of: "\u{00a0}", with: " ")` 后比较。

### Task 2: 重做 iOS 发送页

**Files:**
- Modify: `OpticalFileTransfer/OpticalFileTransfer/Sender/SendView.swift`

- [ ] **Step 1: 保留 macOS 现有主体并增加平台分支**

将 `body` 改成：

```swift
var body: some View {
    Group {
#if os(iOS)
        mobileBody
#else
        desktopBody
#endif
    }
    .fileImporter(
        isPresented: $showImporter,
        allowedContentTypes: [.data, .item, .content],
        allowsMultipleSelection: false,
        onCompletion: handleImport
    )
    .onDisappear { controller.stop() }
}
```

将现有 `VStack` 移入 `desktopBody`，并把文件导入结果抽为：

```swift
private func handleImport(_ result: Result<[URL], Error>) {
    switch result {
    case .success(let urls):
        guard let url = urls.first else { return }
        controller.load(fileURL: url)
    case .failure(let error):
        controller.errorMessage = error.localizedDescription
    }
}
```

- [ ] **Step 2: 添加 iOS 滚动布局**

新增：

```swift
private var mobileBody: some View {
    ZStack {
        TransferPalette.canvas.ignoresSafeArea()
        ScrollView {
            VStack(spacing: 16) {
                mobileHeader
                mobileStatus
                mobileQRCard
                TransferProgressCard(
                    title: "发送进度",
                    detail: controller.selectedFileName.map {
                        "\($0) · \(TransferByteFormatter.string(from: controller.fileByteCount))"
                    },
                    progress: controller.transferProgress
                )
                mobileControls
                Text("二维码只用于建立连接；连上后移开二维码不会中断传输。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 30)
        }
    }
}
```

- [ ] **Step 3: 添加发送页头部、状态卡和二维码卡**

```swift
private var mobileHeader: some View {
    HStack {
        VStack(alignment: .leading, spacing: 3) {
            Text("发送文件")
                .font(.largeTitle.bold())
                .foregroundStyle(TransferPalette.ink)
            Text("选择文件，出示连接码")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        Spacer()
        TransferStatusBadge(
            title: controller.phaseText,
            tone: controller.transferProgress >= 1 ? .success :
                (controller.isHosting ? .active : .neutral)
        )
    }
}

private var mobileStatus: some View {
    TransferStatusCard(
        eyebrow: "传输状态",
        title: controller.selectedFileName ?? "等待选择文件",
        message: controller.statusText,
        metadata: [
            controller.sessionCode.isEmpty ? nil : "会话  \(controller.sessionCode)",
            controller.channelText.isEmpty ? nil : "通道  \(controller.channelText)",
            controller.endpointText.isEmpty ? nil : "地址  \(controller.endpointText)"
        ].compactMap { $0 },
        error: controller.errorMessage
    )
}

private var mobileQRCard: some View {
    ZStack {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color.white)
        if let image = controller.currentQRImage {
            image
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(30)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "qrcode")
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(TransferPalette.blue)
                Text("连接码将在这里显示")
                    .font(.subheadline.weight(.semibold))
                Text("先选择要发送的文件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
    .aspectRatio(1, contentMode: .fit)
    .overlay {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(Color.black.opacity(0.05), lineWidth: 1)
    }
    .shadow(color: TransferPalette.blue.opacity(0.09), radius: 22, y: 10)
}
```

- [ ] **Step 4: 添加清晰的主次操作**

```swift
private var mobileControls: some View {
    HStack(spacing: 12) {
        Button {
            showImporter = true
        } label: {
            Label("选择文件", systemImage: "doc.badge.plus")
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
        }
        .buttonStyle(.bordered)

        if controller.isHosting {
            Button(role: .destructive) {
                controller.stop()
            } label: {
                Label("停止", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
        } else {
            Button {
                controller.start()
            } label: {
                Label("开始发送", systemImage: "paperplane.fill")
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(TransferPalette.blue)
            .disabled(controller.selectedFileName == nil)
        }
    }
}
```

- [ ] **Step 5: 编译 iOS**

Run:

```bash
cd OpticalFileTransfer
xcodebuild -scheme OpticalFileTransfer \
  -destination 'generic/platform=iOS' \
  -derivedDataPath ../.derivedData \
  build CODE_SIGNING_ALLOWED=NO
```

Expected: `BUILD SUCCEEDED`。

### Task 3: 重做 iOS 接收页

**Files:**
- Modify: `OpticalFileTransfer/OpticalFileTransfer/Receiver/ReceiveView.swift`

- [ ] **Step 1: 使用与发送页一致的平台分支**

保留 `.fileExporter`、`.quickLookPreview`、`.confirmationDialog`、`.onAppear`、`.onDisappear` 修饰器；将现有主体移入 `desktopBody`，iOS 主体使用 `mobileBody`。

- [ ] **Step 2: 添加 iOS 页面骨架**

```swift
private var mobileBody: some View {
    ZStack {
        TransferPalette.canvas.ignoresSafeArea()
        ScrollView {
            VStack(spacing: 16) {
                mobileHeader
                mobileStatus
                mobileCameraCard
                TransferProgressCard(
                    title: "接收进度",
                    detail: controller.fileName,
                    progress: controller.transferProgress
                )
                if controller.isComplete {
                    mobileSavedCard
                }
                mobileControls
                mobileDeleteAction
                Text("有同一 Wi‑Fi 时走局域网；无网时使用蓝牙。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 30)
        }
    }
}
```

- [ ] **Step 3: 添加接收页头部与状态卡**

```swift
private var mobileHeader: some View {
    HStack {
        VStack(alignment: .leading, spacing: 3) {
            Text("接收文件")
                .font(.largeTitle.bold())
                .foregroundStyle(TransferPalette.ink)
            Text("扫描连接码，自动选择通道")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        Spacer()
        TransferStatusBadge(
            title: controller.isComplete ? "已完成" :
                (controller.isScanning ? "扫描中" : controller.phaseText),
            tone: controller.isComplete ? .success :
                (controller.errorMessage == nil ? .active : .failure)
        )
    }
}

private var mobileStatus: some View {
    TransferStatusCard(
        eyebrow: "连接状态",
        title: controller.isComplete ? "文件接收完成" : controller.phaseText,
        message: controller.statusText,
        metadata: [
            controller.sessionCode.map { "会话  \($0)" },
            "已保存  \(controller.receivedFileCount) 个文件"
        ].compactMap { $0 },
        error: controller.errorMessage
    )
}
```

- [ ] **Step 4: 添加摄像头主卡与扫描框**

```swift
private var mobileCameraCard: some View {
    ZStack {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color.black)
        CameraPreviewView(session: controller.scanner.session)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .stroke(Color.white.opacity(0.18), lineWidth: 1)
        if controller.isScanning {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(TransferPalette.blue, style: StrokeStyle(lineWidth: 3, dash: [18, 8]))
                .frame(width: 190, height: 190)
                .shadow(color: TransferPalette.blue.opacity(0.45), radius: 12)
        } else {
            VStack(spacing: 10) {
                Image(systemName: controller.isComplete ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                    .font(.system(size: 38))
                Text(controller.didShowCameraIdleLabel)
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 18))
        }
    }
    .frame(height: 310)
    .shadow(color: TransferPalette.blue.opacity(0.10), radius: 22, y: 10)
}
```

- [ ] **Step 5: 添加完成卡及操作区**

```swift
private var mobileSavedCard: some View {
    VStack(alignment: .leading, spacing: 14) {
        Label("文件已保存", systemImage: "checkmark.seal.fill")
            .font(.headline)
            .foregroundStyle(TransferPalette.success)
        Text(controller.fileName ?? "接收文件")
            .font(.title3.weight(.bold))
        if let path = controller.savedPathText {
            Text(path)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        Text(TransferByteFormatter.string(from: controller.savedByteCount))
            .font(.caption)
            .foregroundStyle(.secondary)
        HStack {
            Button("查看") {
                guard let url = controller.savedFileURL else { return }
                previewURL = nil
                DispatchQueue.main.async { previewURL = url }
            }
            Button("另存为") { showExporter = true }
            if let url = controller.savedFileURL {
                ShareLink(item: url) { Text("分享") }
            }
        }
        .buttonStyle(.bordered)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .transferCard()
}

private var mobileControls: some View {
    HStack(spacing: 12) {
        Button {
            controller.isScanning ? controller.stop() : controller.rescan()
        } label: {
            Label(
                controller.isScanning ? "停止扫描" :
                    (controller.sessionCode == nil ? "扫描连接码" : "再扫一次"),
                systemImage: controller.isScanning ? "stop.fill" : "qrcode.viewfinder"
            )
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(controller.isScanning ? .red : TransferPalette.blue)

        Button { controller.reset() } label: {
            Image(systemName: "arrow.counterclockwise")
                .frame(width: 50, height: 50)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("重置")
    }
}

private var mobileDeleteAction: some View {
    Button(role: .destructive) {
        showDeleteAllConfirm = true
    } label: {
        Label("删除全部接收文件", systemImage: "trash")
            .font(.subheadline)
    }
    .disabled(controller.receivedFileCount == 0)
}
```

- [ ] **Step 6: 编译 iOS**

运行 Task 2 Step 5 命令。

Expected: `BUILD SUCCEEDED`。

### Task 4: 回归验证

**Files:**
- Verify only; no source changes unless a regression is found.

- [ ] **Step 1: 运行 macOS 测试**

```bash
cd OpticalFileTransfer
xcodebuild -scheme OpticalFileTransfer \
  -destination 'platform=macOS' \
  -derivedDataPath ../.derivedData \
  test
```

Expected: `TEST SUCCEEDED`，桌面端发送/接收视图仍可启动。

- [ ] **Step 2: 检查 iPhone 小屏布局**

在 Xcode Preview 或真机验证：

- iPhone SE 尺寸下所有操作可通过滚动访问。
- 标题、会话码和长文件名不挤压主按钮。
- 动态字体调至“更大”时状态卡可增高，文字不重叠。
- 摄像头预览、二维码和进度卡保持完整圆角。

- [ ] **Step 3: 检查行为回归**

逐项确认：

- 发送端仍能选择文件、开始、停止。
- 接收端仍能扫描、停止、重扫、重置。
- 完成后仍能查看、另存和分享。
- “删除全部接收文件”仍有确认对话框。
- 错误信息显示在红色状态区域，不被截断。

## Self-Review Result

- Spec coverage: 发送页、接收页、iOS 自适应、错误/完成状态、macOS 不受影响均有对应任务。
- Placeholder scan: 无 TBD、TODO 或未定义接口。
- Type consistency: 共享组件名称与两个页面引用一致；控制器使用的属性和方法均来自现有代码。
- Commits: 按工作区规则，除非用户明确要求，否则实施时不创建提交。
