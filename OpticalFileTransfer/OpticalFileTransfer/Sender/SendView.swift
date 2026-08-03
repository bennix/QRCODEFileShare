import SwiftUI
import UniformTypeIdentifiers

struct SendView: View {
    @State private var controller = SendController()
    @State private var showImporter = false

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
        .task { await controller.refreshLocalSSID() }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            controller.load(fileURL: url)
        case .failure(let error):
            controller.errorMessage = error.localizedDescription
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
            Text("发送文件")
                .font(.largeTitle.bold())
                .tracking(-0.8)
                .foregroundStyle(TransferPalette.ink)
            Text("选择文件，出示连接码")
                .font(.subheadline)
                .foregroundStyle(TransferPalette.muted)
        }
    }

    private var mobileStatusBadge: some View {
        TransferStatusBadge(
            title: controller.phaseText,
            tone: controller.transferProgress >= 1
                ? .success
                : (controller.isHosting ? .active : .neutral)
        )
    }

    private var mobileStatus: some View {
        TransferStatusCard(
            eyebrow: "传输状态",
            title: controller.selectedFileName ?? "等待选择文件",
            message: controller.statusText,
            metadata: [
                controller.sessionCode.isEmpty ? nil : "会话  \(controller.sessionCode)",
                controller.channelText.isEmpty ? nil : "通道  \(controller.channelText)",
                controller.endpointText.isEmpty ? nil : "地址  \(controller.endpointText)",
                "本机 SSID  \(controller.localSSID ?? "未读取")",
                controller.remoteSSID.map { "对端 SSID  \($0)" },
                "SSID 核验  \(controller.ssidMatchText)"
            ].compactMap { $0 },
            error: controller.errorMessage
        )
    }

    private var mobileQRCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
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
                        .foregroundStyle(TransferPalette.ink)
                    Text(controller.isHosting ? "正在准备 Wi-Fi 优先连接…" : "先选择文件，再点击开始发送")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.black.opacity(0.05), lineWidth: 1)
        }
        .shadow(color: TransferPalette.blue.opacity(0.09), radius: 22, y: 10)
    }

    private var mobileControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                mobileSelectionButton
                mobileTransferButton
            }
            VStack(spacing: 10) {
                mobileTransferButton
                mobileSelectionButton
            }
        }
        .font(.headline)
    }

    private var mobileSelectionButton: some View {
        Button {
            showImporter = true
        } label: {
            Label("选择文件", systemImage: "doc.badge.plus")
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
        }
        .buttonStyle(.bordered)
        .disabled(controller.isHosting)
    }

    @ViewBuilder
    private var mobileTransferButton: some View {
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
#endif

    private var desktopBody: some View {
        VStack(spacing: 16) {
            desktopHeader
            desktopQRStage
            desktopProgress
            desktopControls
            desktopFootnote
        }
        .padding()
    }

    private var desktopHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("发送文件")
                .font(.title2.weight(.semibold))
            Text(controller.statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let error = controller.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            HStack {
                Text("状态：\(controller.phaseText)")
                if !controller.sessionCode.isEmpty {
                    Text("会话：\(controller.sessionCode)")
                        .monospaced()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if !controller.channelText.isEmpty {
                Text("通道：\(controller.channelText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !controller.endpointText.isEmpty {
                Text("局域网：\(controller.endpointText)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Text("本机 SSID：\(controller.localSSID ?? "未读取（将使用蓝牙）")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("对端 SSID：\(controller.remoteSSID ?? "等待对端连接")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("SSID 核验：\(controller.ssidMatchText)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(controller.ssidMatchText.hasPrefix("一致") ? .green : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var desktopQRStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white)
            if let image = controller.currentQRImage {
                image
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(28)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 48))
                        .foregroundStyle(.tertiary)
                    Text(controller.isHosting ? "正在准备 Wi-Fi 优先连接…" : "点击开始后显示握手二维码")
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 420)
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }

    private var desktopProgress: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let name = controller.selectedFileName {
                Text("\(name) · \(controller.fileByteCount) 字节")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: controller.transferProgress)
            Text(String(format: "传输进度 %.0f%%", controller.transferProgress * 100))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private var desktopControls: some View {
        HStack(spacing: 12) {
            Button {
                showImporter = true
            } label: {
                Label("选择文件", systemImage: "doc.badge.plus")
            }

            if controller.isHosting {
                Button(role: .destructive) {
                    controller.stop()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                }
            } else {
                Button {
                    controller.start()
                } label: {
                    Label("开始握手发送", systemImage: "qrcode.viewfinder")
                }
                .disabled(controller.selectedFileName == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .buttonStyle(.borderedProminent)
    }

    private var desktopFootnote: some View {
        Text("二维码包含 IP、完整 SSID 和蓝牙会话。SSID 完全一致时走局域网；不一致或无法读取时走蓝牙。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
