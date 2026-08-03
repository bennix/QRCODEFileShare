import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ReceiveView: View {
    @State private var controller = ReceiveController()
    @State private var showExporter = false
    @State private var previewURL: URL?
    @State private var showDeleteAllConfirm = false

    var body: some View {
        Group {
#if os(iOS)
            mobileBody
#else
            desktopBody
#endif
        }
        .fileExporter(
            isPresented: $showExporter,
            document: controller.savedFileURL.map { ExportedFile(url: $0) },
            contentType: .data,
            defaultFilename: controller.fileName ?? "received.bin"
        ) { result in
            switch result {
            case .success(let url):
                controller.markExported(to: url)
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
        .quickLookPreview($previewURL)
        .confirmationDialog(
            "删除全部接收文件？",
            isPresented: $showDeleteAllConfirm,
            titleVisibility: .visible
        ) {
            Button("删除全部 \(controller.receivedFileCount) 个文件", role: .destructive) {
                previewURL = nil
                controller.deleteAllReceivedFiles()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空 Documents/Received 目录中的所有已接收文件，此操作不可撤销。")
        }
        .onAppear {
            controller.refreshReceivedCount()
        }
        .task { await controller.refreshLocalSSID() }
        .onDisappear {
            controller.stop()
        }
    }

#if os(iOS)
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
                    Text("SSID 完全一致时走局域网；不一致或无法读取时走蓝牙。连接后可移开二维码。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 30)
            }
        }
        .environment(\.colorScheme, .light)
    }

    private var mobileHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                mobileTitle
                Spacer(minLength: 8)
                mobileStatusBadge
            }
            VStack(alignment: .leading, spacing: 10) {
                mobileTitle
                mobileStatusBadge
            }
        }
    }

    private var mobileTitle: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("接收文件")
                .font(.largeTitle.bold())
                .tracking(-0.8)
                .foregroundStyle(TransferPalette.ink)
            Text("扫描连接码，自动选择通道")
                .font(.subheadline)
                .foregroundStyle(TransferPalette.muted)
        }
    }

    private var mobileStatusBadge: some View {
        TransferStatusBadge(title: mobileBadgeTitle, tone: mobileBadgeTone)
    }

    private var mobileBadgeTitle: String {
        if controller.isComplete { return "已完成" }
        if controller.isScanning { return "扫描中" }
        return controller.phaseText
    }

    private var mobileBadgeTone: TransferBadgeTone {
        if controller.isComplete { return .success }
        if controller.errorMessage != nil { return .failure }
        if controller.isScanning || controller.sessionCode != nil { return .active }
        return .neutral
    }

    private var mobileStatus: some View {
        TransferStatusCard(
            eyebrow: "连接状态",
            title: controller.isComplete ? "文件接收完成" : controller.phaseText,
            message: controller.statusText,
            metadata: [
                controller.sessionCode.map { "会话  \($0)" },
                "本机 SSID  \(controller.localSSID ?? "未读取")",
                controller.remoteSSID.map { "对端 SSID  \($0)" },
                "SSID 核验  \(controller.ssidMatchText)",
                "已保存  \(controller.receivedFileCount) 个文件"
            ].compactMap { $0 },
            error: controller.errorMessage ?? controller.lastRejectReason
        )
    }

    private var mobileCameraCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black)
            CameraPreviewView(session: controller.scanner.session)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            LinearGradient(
                colors: [.clear, .black.opacity(0.28)],
                startPoint: .center,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)

            if controller.isScanning {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(
                            TransferPalette.blue,
                            style: StrokeStyle(lineWidth: 3, dash: [20, 9])
                        )
                        .frame(width: 188, height: 188)
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(.white.opacity(0.82))
                }
                .shadow(color: TransferPalette.blue.opacity(0.5), radius: 14)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: controller.isComplete
                        ? "checkmark.circle.fill"
                        : "antenna.radiowaves.left.and.right")
                        .font(.system(size: 38))
                        .foregroundStyle(controller.isComplete
                            ? TransferPalette.success
                            : TransferPalette.blue)
                    Text(controller.didShowCameraIdleLabel)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                }
                .padding(18)
                .background(
                    .black.opacity(0.58),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .padding()
            }
        }
        .frame(height: 310)
        .shadow(color: TransferPalette.blue.opacity(0.10), radius: 22, y: 10)
    }

    private var mobileSavedCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("文件已保存", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(TransferPalette.success)
            Text(controller.fileName ?? "接收文件")
                .font(.title3.weight(.bold))
                .foregroundStyle(TransferPalette.ink)
                .lineLimit(2)
            if let path = controller.savedPathText {
                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Text(TransferByteFormatter.string(from: controller.savedByteCount))
                .font(.caption)
                .foregroundStyle(.secondary)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    mobilePreviewButton
                    mobileExportButton
                    mobileShareButton
                }
                VStack(spacing: 8) {
                    mobilePreviewButton
                    mobileExportButton
                    mobileShareButton
                }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transferCard()
    }

    private var mobilePreviewButton: some View {
        Button {
            previewSavedFile()
        } label: {
            Label("查看", systemImage: "eye")
                .frame(maxWidth: .infinity)
        }
    }

    private var mobileExportButton: some View {
        Button {
            showExporter = true
        } label: {
            Label("另存", systemImage: "square.and.arrow.down")
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var mobileShareButton: some View {
        if let url = controller.savedFileURL {
            ShareLink(item: url) {
                Label("分享", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var mobileControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                mobilePrimaryButton
                mobileResetButton
            }
            VStack(spacing: 10) {
                mobilePrimaryButton
                mobileResetButton
            }
        }
        .font(.headline)
    }

    private var mobilePrimaryButton: some View {
        Button {
            if controller.isScanning {
                controller.stop()
            } else if controller.sessionCode == nil || controller.isComplete {
                controller.rescan()
            }
        } label: {
            Label(
                mobilePrimaryTitle,
                systemImage: controller.isScanning ? "stop.fill" : "qrcode.viewfinder"
            )
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(controller.isScanning ? .red : TransferPalette.blue)
        .disabled(isConnecting)
    }

    private var mobileResetButton: some View {
        Button {
            controller.reset()
        } label: {
            Label("重置", systemImage: "arrow.counterclockwise")
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
        }
        .buttonStyle(.bordered)
    }

    private var mobilePrimaryTitle: String {
        if controller.isScanning { return "停止扫描" }
        if isConnecting { return "正在连接" }
        if controller.sessionCode == nil { return "扫描连接码" }
        return "再扫一次"
    }

    private var isConnecting: Bool {
        controller.sessionCode != nil && !controller.isComplete && !controller.isScanning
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

    private func previewSavedFile() {
        guard let url = controller.savedFileURL else { return }
        previewURL = nil
        DispatchQueue.main.async { previewURL = url }
    }
#endif

    private var desktopBody: some View {
        VStack(spacing: 16) {
            desktopHeader
            desktopCameraStage
            desktopProgressBlock
            if controller.isComplete {
                desktopSavePanel
            }
            desktopControls
            desktopFootnote
        }
        .padding()
    }

    private var desktopHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("接收文件")
                .font(.title2.weight(.semibold))
            Text(controller.statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let error = controller.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            HStack {
                Text("状态：\(controller.phaseText)")
                if let code = controller.sessionCode {
                    Text("会话：\(code)").monospaced()
                }
                Spacer(minLength: 8)
                Text("已存 \(controller.receivedFileCount) 个")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text("本机 SSID：\(controller.localSSID ?? "未读取")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("对端 SSID：\(controller.remoteSSID ?? "等待扫码")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("SSID 核验：\(controller.ssidMatchText)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(controller.ssidMatchText.hasPrefix("一致") ? .green : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var desktopCameraStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.85))
#if os(iOS) || os(macOS)
            CameraPreviewView(session: controller.scanner.session)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
#endif
            if !controller.isScanning {
                Text(controller.didShowCameraIdleLabel)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 280)
    }

    private var desktopProgressBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: controller.transferProgress)
            Text(String(format: "传输进度 %.0f%%", controller.transferProgress * 100))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let reason = controller.lastRejectReason {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var desktopSavePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("文件已保存", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)
            if let path = controller.savedPathText {
                Text(path).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Text("大小 \(controller.savedByteCount) 字节")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button {
                    guard let url = controller.savedFileURL else { return }
                    previewURL = nil
                    DispatchQueue.main.async { previewURL = url }
                } label: {
                    Label("查看文件", systemImage: "eye.fill")
                }
                Button { showExporter = true } label: {
                    Label("另存为…", systemImage: "square.and.arrow.down")
                }
#if os(macOS)
                Button { controller.revealSavedFile() } label: {
                    Label("Finder", systemImage: "folder")
                }
                Button { controller.openSavedFile() } label: {
                    Label("打开", systemImage: "arrow.up.forward.app")
                }
#elseif os(iOS)
                if let url = controller.savedFileURL {
                    ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                }
#endif
            }
            .buttonStyle(.bordered)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var desktopControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if controller.isScanning {
                    Button(role: .destructive) { controller.stop() } label: {
                        Label("停止扫描", systemImage: "stop.fill")
                    }
                } else if controller.isComplete || controller.sessionCode != nil {
                    Button { controller.rescan() } label: {
                        Label("再扫一次", systemImage: "qrcode.viewfinder")
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button { controller.start() } label: {
                        Label("扫描握手码", systemImage: "qrcode.viewfinder")
                    }
                    .keyboardShortcut(.defaultAction)
                }

                Button { controller.reset() } label: {
                    Label("重置", systemImage: "arrow.counterclockwise")
                }
            }
            .buttonStyle(.borderedProminent)

            Button(role: .destructive) {
                showDeleteAllConfirm = true
            } label: {
                Label("删除全部接收文件", systemImage: "trash.fill")
            }
            .buttonStyle(.bordered)
            .disabled(controller.receivedFileCount == 0)
        }
    }

    private var desktopFootnote: some View {
        Text("二维码包含 IP、完整 SSID 和蓝牙会话。SSID 完全一致时走局域网；不一致或无法读取时走蓝牙。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension ReceiveController {
    var didShowCameraIdleLabel: String {
        if sessionCode != nil { return "已拿到握手码，正在连接（含低功耗蓝牙）…" }
        return "摄像头未启动"
    }
}

private struct ExportedFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let url: URL
    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadCorruptFile) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        .init(regularFileWithContents: try Data(contentsOf: url))
    }
}
