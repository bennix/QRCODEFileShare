package fudan.minis.opticalfiletransfer.sender

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import android.provider.OpenableColumns
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import fudan.minis.opticalfiletransfer.protocol.HandshakePayload
import fudan.minis.opticalfiletransfer.protocol.HandshakeRole
import fudan.minis.opticalfiletransfer.transport.ble.BleSender
import fudan.minis.opticalfiletransfer.transport.lan.LanFileServer
import fudan.minis.opticalfiletransfer.util.LocalNetwork
import fudan.minis.opticalfiletransfer.util.QrCodeGenerator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class SendUiState(
    val fileName: String? = null,
    val fileSize: Int = 0,
    val isLoading: Boolean = false,
    val isHosting: Boolean = false,
    val sessionCode: String = "",
    val status: String = "选择文件后显示连接二维码",
    val channel: String = "",
    val endpoint: String = "",
    val localSSID: String? = null,
    val remoteSSID: String? = null,
    val ssidMatchText: String = "等待核验",
    val progress: Double = 0.0,
    val qrBitmap: Bitmap? = null,
    val error: String? = null
)

class SendViewModel(application: Application) : AndroidViewModel(application) {
    private val _state = MutableStateFlow(
        SendUiState(localSSID = LocalNetwork.currentSSID(application))
    )
    val state: StateFlow<SendUiState> = _state.asStateFlow()

    private var fileData: ByteArray? = null
    private var lanServer: LanFileServer? = null
    private var bleStartJob: Job? = null
    private val bleSender = BleSender(
        context = application,
        onLog = { message -> _state.update { it.copy(status = message) } },
        onProgress = { progress ->
            _state.update { it.copy(progress = maxOf(it.progress, progress), channel = "低功耗蓝牙") }
        },
        onFinished = { finish("低功耗蓝牙") },
        onError = { message ->
            _state.update { it.copy(status = "$message；局域网仍可使用") }
        }
    )

    fun selectFile(uri: Uri) {
        stop()
        _state.update { it.copy(isLoading = true, error = null, status = "读取文件…") }
        viewModelScope.launch(Dispatchers.IO) {
            try {
                val resolver = getApplication<Application>().contentResolver
                val bytes = resolver.openInputStream(uri)?.use { it.readBytes() }
                    ?: error("无法读取文件")
                val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { cursor ->
                        if (cursor.moveToFirst()) cursor.getString(0) else null
                    }
                    ?: "selected.bin"
                fileData = bytes
                val session = HandshakePayload.makeSessionCode()
                _state.update {
                    it.copy(
                        fileName = name,
                        fileSize = bytes.size,
                        isLoading = false,
                        sessionCode = session,
                        status = "已选择 $name，点击开始发送"
                    )
                }
            } catch (error: Exception) {
                _state.update {
                    it.copy(isLoading = false, error = error.message ?: "文件读取失败")
                }
            }
        }
    }

    fun start() {
        val bytes = fileData ?: run {
            _state.update { it.copy(error = "请先选择文件") }
            return
        }
        val fileName = _state.value.fileName ?: return
        stopTransports()
        val localSSID = LocalNetwork.currentSSID(getApplication())
        val session = _state.value.sessionCode.ifEmpty { HandshakePayload.makeSessionCode() }
        _state.update {
            it.copy(
                isHosting = true,
                sessionCode = session,
                progress = 0.0,
                error = null,
                localSSID = localSSID,
                remoteSSID = null,
                ssidMatchText = "等待接收端核验",
                status = "正在启动 Wi-Fi 优先连接…"
            )
        }

        val server = LanFileServer(
            sessionCode = session,
            fileName = fileName,
            fileData = bytes,
            expectedSSID = localSSID,
            onProgress = { progress ->
                _state.update { it.copy(progress = maxOf(it.progress, progress), channel = "局域网") }
            },
            onFinished = { finish("局域网") },
            onSSIDVerified = { ssid ->
                _state.update {
                    it.copy(remoteSSID = ssid, ssidMatchText = "一致 · 使用局域网")
                }
            }
        )
        lanServer = server
        try {
            val port = server.start()
            val ip = LocalNetwork.primaryIPv4(getApplication())
            val payload = HandshakePayload(
                sessionCode = session,
                role = HandshakeRole.SENDER,
                syncCounter = 0,
                hostIPv4 = ip,
                hostPort = if (ip == null) null else port,
                ssid = localSSID,
                supportsBLE = true
            )
            val wire = payload.wireString()
            _state.update {
                it.copy(
                    endpoint = if (ip == null) "" else "$ip:$port",
                    channel = if (ip == null || localSSID == null) "低功耗蓝牙" else "Wi-Fi 优先 · 蓝牙备用",
                    qrBitmap = QrCodeGenerator.create(wire),
                    status = if (ip != null && localSSID != null) {
                        "二维码已包含 IP、SSID 与蓝牙信息；SSID 一致时优先局域网"
                    } else {
                        "无法读取完整 Wi-Fi 信息，使用蓝牙备用"
                    }
                )
            }
            if (ip != null && localSSID != null) {
                bleStartJob = viewModelScope.launch {
                    delay(6_000)
                    if (_state.value.isHosting) {
                        bleSender.start(session, fileName, bytes)
                        _state.update {
                            it.copy(status = "Wi-Fi 等待窗口结束，蓝牙备用已开启")
                        }
                    }
                }
            } else {
                bleSender.start(session, fileName, bytes)
            }
        } catch (error: Exception) {
            val payload = HandshakePayload(
                session, HandshakeRole.SENDER, 0, null, null,
                supportsBLE = true, ssid = localSSID
            )
            _state.update {
                it.copy(
                    channel = "低功耗蓝牙",
                    qrBitmap = QrCodeGenerator.create(payload.wireString()),
                    status = "局域网不可用，等待蓝牙连接"
                )
            }
            bleSender.start(session, fileName, bytes)
        }
    }

    fun stop() {
        stopTransports()
        _state.update {
            it.copy(
                isHosting = false,
                progress = 0.0,
                channel = "",
                endpoint = "",
                remoteSSID = null,
                ssidMatchText = "等待核验",
                qrBitmap = null,
                status = if (it.fileName == null) "选择文件后显示连接二维码" else "已停止，可重新开始"
            )
        }
    }

    private fun finish(channel: String) {
        _state.update {
            it.copy(
                progress = 1.0,
                isHosting = false,
                channel = channel,
                status = "已通过${channel}发送完成"
            )
        }
        stopTransports()
    }

    private fun stopTransports() {
        bleStartJob?.cancel()
        bleStartJob = null
        lanServer?.stop()
        lanServer = null
        bleSender.stop()
    }

    override fun onCleared() {
        stopTransports()
        super.onCleared()
    }
}
