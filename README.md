# QRCODEFileShare / 光传文件

通过二维码建立会话，在 iOS、macOS 与 Android 之间使用局域网或低功耗蓝牙直传文件。文件不经过云端服务器。

QR-code-assisted direct file transfer for iOS, macOS, and Android over local network or Bluetooth Low Energy. Files never pass through a cloud server.

## 官方下载 / Official downloads

| 平台 / Platform | 推荐下载 / Recommended download | 说明 / Notes |
| --- | --- | --- |
| macOS | [Mac App Store（Apple 官方）](https://apps.apple.com/app/id6796928453) | 已通过 Apple 审核；商店安装版本由 Apple 签名与分发。 |
| iOS / iPadOS | [App Store 官方页面](https://apps.apple.com/app/id6796928453) | iOS 1.02 已提交 Apple 审核；通过后将在同一官方页面提供。 |
| Android | [GitHub 最新 Release APK](https://github.com/bennix/QRCODEFileShare/releases/latest/download/OpticalFileTransfer-Android-v1.02.0.apk) | 尚未发布到 Google Play；请仅从本仓库 Release 下载。 |

开发与测试附件（DMG、IPA、APK）见 [GitHub Releases](https://github.com/bennix/QRCODEFileShare/releases/latest)。IPA 不是 App Store 的替代安装渠道，仅适用于其描述文件中已登记的测试设备。

## 中文

### 功能

- iOS、macOS、Android 双向发送与接收
- 二维码会话握手（OFT1 / OFT2 / OFT3 / OFT4）
- 双方完整 SSID 完全一致时优先使用 TCP 局域网高速传输
- SSID 不一致或无法读取时使用 BLE 可靠停等分片传输
- SHA-256 完整性校验
- 支持取消、重试、连续传输与删除全部接收文件
- Android 使用 CameraX、ML Kit、Jetpack Compose
- Apple 平台使用 SwiftUI、Vision / AVFoundation、Network、CoreBluetooth

### 1.02（构建 4）改动

- 握手二维码升级为 OFT4，包含发送端 IPv4、TCP 端口、完整 SSID 与 BLE 能力信息
- 双方完整 SSID 完全一致时严格优先使用 Wi-Fi 局域网；不一致、无法读取或局域网失败时再回退 BLE
- LAN 连接增加双向 SSID 校验，阻止二维码被不同 Wi-Fi 下的设备误用
- iOS、macOS 与 Android 的发送和接收界面均显示本机 SSID、对端 SSID 与核验结果
- 修复第二次扫码可能卡住的问题，完整清理相机、LAN 与 BLE 的上一次会话资源
- 增加同一 Wi-Fi 不同子网时的点对点发现与连接回退
- 修复 Android 在 OnePlus 等设备上读取 Wi-Fi 状态时的启动闪退
- 扩充 OFT4、Unicode SSID、路由策略、重复连接及 LAN SSID 校验测试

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
3. 双方核验二维码中的完整 SSID；完全一致时使用 LAN，否则使用 BLE
4. 接收端完成 SHA-256 校验后保存文件

### 协议概览

- `OFT1`：BLE 会话二维码
- `OFT2`：带 IPv4 与 TCP 端口的旧版会话二维码
- `OFT3`：包含 IPv4、TCP 端口、SSID 指纹、BLE 能力与 BLE 会话的二维码
- `OFT4`：包含 IPv4、TCP 端口、完整 SSID、BLE 能力与 BLE 会话的二维码
- `OFTC`：会话确认
- `OFTS`：文件名、长度、SHA-256 与文件内容
- `OFTB`：BLE 有序分片
- `OFTA`：BLE 分片确认

所有多字节整数均使用大端序。

### Release 构建说明

Release 附件用于开发与测试；面向普通用户请优先使用上方 Apple 官方商店版本：

- IPA 使用 Apple Development 描述文件签名，仅可安装到描述文件允许的设备
- DMG 使用开发签名，未进行 Apple 公证
- APK 使用 Android debug 签名

生产分发前应替换为正式签名，并对 macOS 应用完成 Developer ID 签名与公证。

## English

### Features

- Bidirectional transfer across iOS, macOS, and Android
- QR session handshake using OFT1 / OFT2 / OFT3 / OFT4
- Fast TCP LAN transfer only when both full SSID values match exactly
- Reliable stop-and-wait BLE chunks when SSIDs differ or cannot be read
- SHA-256 integrity verification
- Cancel, retry, repeated transfers, and received-file cleanup
- CameraX, ML Kit, and Jetpack Compose on Android
- SwiftUI, Vision / AVFoundation, Network, and CoreBluetooth on Apple platforms

### Changes in 1.02 (build 4)

- Upgraded handshake QR payloads to OFT4 with sender IPv4, TCP port, full SSID, and BLE capability metadata
- Strictly prefer Wi-Fi LAN only when both full SSIDs match; fall back to BLE on mismatch, unavailable SSID, or LAN failure
- Added bidirectional SSID validation to the LAN handshake
- Display local SSID, peer SSID, and verification status on iOS, macOS, and Android
- Fixed repeated scanning by fully tearing down stale camera, LAN, and BLE session resources
- Added peer-to-peer discovery fallback when one Wi-Fi spans different subnets
- Fixed an Android startup crash while reading Wi-Fi state on OnePlus and similar devices
- Expanded tests for OFT4, Unicode SSIDs, route selection, repeated connections, and LAN SSID verification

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
3. Both sides verify the full SSID carried in the QR; an exact match uses LAN, otherwise BLE
4. The receiver verifies SHA-256 before saving the file

### Protocol summary

- `OFT1`: BLE session QR payload
- `OFT2`: legacy session QR payload containing IPv4 and TCP port
- `OFT3`: QR payload containing IPv4, TCP port, SSID fingerprint, BLE capability, and BLE session
- `OFT4`: QR payload containing IPv4, TCP port, full SSID, BLE capability, and BLE session
- `OFTC`: session confirmation
- `OFTS`: filename, size, SHA-256, and file bytes
- `OFTB`: ordered BLE data chunk
- `OFTA`: BLE chunk acknowledgement

All multi-byte integers use big-endian byte order.

### Release artifacts

Release assets are intended for development and testing. Regular users should prefer the Apple-official store build linked above:

- IPA: Apple Development signed and limited to provisioned devices
- DMG: development signed and not notarized
- APK: Android debug signed

Use production signing and notarization before public distribution.

## Official distribution territory and assumption of risk

**Worldwide distribution excluding the European Economic Area (EEA).** The maintainer offers this non-commercial community release outside the EEA. The maintainer distributes this release free of charge, does not display advertisements in it, and does not collect or monetize users’ personal data in connection with its distribution. The EEA comprises the Member States of the European Union, Iceland, Liechtenstein and Norway. The maintainer does not offer official installers, system images, pre-built binaries, binary updates or support to persons located in the EEA. If you are located in the EEA, please do not download these materials from the maintainer’s official distribution channels.

**Source code and future releases.** The license accompanying each version governs that version. For any future version expressly released under separate terms excluding the EEA, persons located in the EEA must not download, clone or compile the covered source code to the extent provided by those terms and permitted by applicable law. This notice preserves rights already granted, including rights under applicable open-source and third-party licenses.

**Disclaimer and user responsibility.** To the fullest extent permitted by applicable law, the software and associated materials are provided “as is,” without warranty of any kind. Users assume the risks of their own acquisition, compilation, installation and use, and are responsible for complying with laws applicable to their conduct. Back up important data, isolate experimental workflows and verify automated output. To the fullest extent permitted by law, the maintainer disclaims liability for loss of data, damage to systems or other loss arising from such use. Mandatory statutory rights and liability that cannot lawfully be excluded remain unaffected.
