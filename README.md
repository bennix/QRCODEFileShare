# QRCODEFileShare / 光传文件

通过二维码建立会话，在 iOS、macOS 与 Android 之间使用局域网或低功耗蓝牙直传文件。文件不经过云端服务器。

QR-code-assisted direct file transfer for iOS, macOS, and Android over local network or Bluetooth Low Energy. Files never pass through a cloud server.

## 中文

### 功能

- iOS、macOS、Android 双向发送与接收
- 二维码会话握手（OFT1 / OFT2）
- 同一局域网优先使用 TCP 高速传输
- 无 Wi‑Fi 时使用 BLE 可靠停等分片传输
- SHA-256 完整性校验
- 支持取消、重试、连续传输与删除全部接收文件
- Android 使用 CameraX、ML Kit、Jetpack Compose
- Apple 平台使用 SwiftUI、Vision / AVFoundation、Network、CoreBluetooth

### 项目结构

```text
OpticalFileTransfer/          iOS 与 macOS Xcode 工程
OpticalFileTransferAndroid/   Android Kotlin/Compose 工程
docs/                         设计与开发文档
```

### 构建 Apple 版本

要求：macOS、Xcode 16 或更高版本，以及可用的 Apple 开发签名。

1. 打开 `OpticalFileTransfer/OpticalFileTransfer.xcodeproj`
2. 选择 `OpticalFileTransfer` Scheme
3. 选择 iPhone、iPad 或 My Mac 作为目标
4. 配置自己的 Team 与 Bundle Identifier 后运行

命令行构建 macOS：

```bash
xcodebuild \
  -project OpticalFileTransfer/OpticalFileTransfer.xcodeproj \
  -scheme OpticalFileTransfer \
  -destination 'platform=macOS' \
  build
```

### 构建 Android 版本

要求：JDK 17、Android SDK 35。

```bash
cd OpticalFileTransferAndroid
./gradlew testDebugUnitTest lintDebug assembleDebug
```

APK 输出：

```text
OpticalFileTransferAndroid/app/build/outputs/apk/debug/app-debug.apk
```

安装到 USB 调试设备：

```bash
adb install -r OpticalFileTransferAndroid/app/build/outputs/apk/debug/app-debug.apk
```

### 使用方法

1. 发送端选择文件并点击“开始发送”
2. 接收端扫描发送端二维码
3. 应用自动并行尝试 LAN 与 BLE，首先建立有效传输的通道胜出
4. 接收端完成 SHA-256 校验后保存文件

### 协议概览

- `OFT1`：BLE 会话二维码
- `OFT2`：带 IPv4 与 TCP 端口的会话二维码
- `OFTC`：会话确认
- `OFTS`：文件名、长度、SHA-256 与文件内容
- `OFTB`：BLE 有序分片
- `OFTA`：BLE 分片确认

所有多字节整数均使用大端序。

### Release 构建说明

当前 Release 附件用于测试：

- IPA 使用 Apple Development 描述文件签名，仅可安装到描述文件允许的设备
- DMG 使用开发签名，未进行 Apple 公证
- APK 使用 Android debug 签名

生产分发前应替换为正式签名，并对 macOS 应用完成 Developer ID 签名与公证。

## English

### Features

- Bidirectional transfer across iOS, macOS, and Android
- QR session handshake using OFT1 / OFT2
- Fast TCP transfer when devices share a local network
- Reliable stop-and-wait BLE chunks when Wi‑Fi is unavailable
- SHA-256 integrity verification
- Cancel, retry, repeated transfers, and received-file cleanup
- CameraX, ML Kit, and Jetpack Compose on Android
- SwiftUI, Vision / AVFoundation, Network, and CoreBluetooth on Apple platforms

### Repository layout

```text
OpticalFileTransfer/          iOS and macOS Xcode project
OpticalFileTransferAndroid/   Android Kotlin/Compose project
docs/                         Design and development notes
```

### Build for Apple platforms

Requirements: macOS, Xcode 16 or later, and a valid Apple development signing identity.

1. Open `OpticalFileTransfer/OpticalFileTransfer.xcodeproj`
2. Select the `OpticalFileTransfer` scheme
3. Choose an iPhone, iPad, or My Mac destination
4. Configure your Team and Bundle Identifier, then run

macOS command-line build:

```bash
xcodebuild \
  -project OpticalFileTransfer/OpticalFileTransfer.xcodeproj \
  -scheme OpticalFileTransfer \
  -destination 'platform=macOS' \
  build
```

### Build for Android

Requirements: JDK 17 and Android SDK 35.

```bash
cd OpticalFileTransferAndroid
./gradlew testDebugUnitTest lintDebug assembleDebug
```

Install the generated APK:

```bash
adb install -r OpticalFileTransferAndroid/app/build/outputs/apk/debug/app-debug.apk
```

### Usage

1. Select a file on the sender and tap Start
2. Scan the sender's QR code on the receiver
3. LAN and BLE are attempted in parallel; the first valid transport wins
4. The receiver verifies SHA-256 before saving the file

### Protocol summary

- `OFT1`: BLE session QR payload
- `OFT2`: session QR payload containing IPv4 and TCP port
- `OFTC`: session confirmation
- `OFTS`: filename, size, SHA-256, and file bytes
- `OFTB`: ordered BLE data chunk
- `OFTA`: BLE chunk acknowledgement

All multi-byte integers use big-endian byte order.

### Release artifacts

The current release artifacts are intended for testing:

- IPA: Apple Development signed and limited to provisioned devices
- DMG: development signed and not notarized
- APK: Android debug signed

Use production signing and notarization before public distribution.
