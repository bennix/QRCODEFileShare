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
    val progress: Double = 0.0,
    val qrBitmap: Bitmap? = null,
    val error: String? = null
)

class SendViewModel(application: Application) : AndroidViewModel(application) {
    private val _state = MutableStateFlow(SendUiState())
    val state: StateFlow<SendUiState> = _state.asStateFlow()

    private var fileData: ByteArray? = null
    private var lanServer: LanFileServer? = null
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
        val session = _state.value.sessionCode.ifEmpty { HandshakePayload.makeSessionCode() }
        _state.update {
            it.copy(
                isHosting = true,
                sessionCode = session,
                progress = 0.0,
                error = null,
                status = "正在启动局域网与蓝牙…"
            )
        }

        val server = LanFileServer(
            sessionCode = session,
            fileName = fileName,
            fileData = bytes,
            onProgress = { progress ->
                _state.update { it.copy(progress = maxOf(it.progress, progress), channel = "局域网") }
            },
            onFinished = { finish("局域网") }
        )
        lanServer = server
        try {
            val port = server.start()
            val ip = LocalNetwork.primaryIPv4()
            val payload = HandshakePayload(
                sessionCode = session,
                role = HandshakeRole.SENDER,
                syncCounter = 0,
                hostIPv4 = ip,
                hostPort = if (ip == null) null else port
            )
            val wire = payload.wireString()
            _state.update {
                it.copy(
                    endpoint = if (ip == null) "" else "$ip:$port",
                    channel = if (ip == null) "低功耗蓝牙" else "局域网 + 低功耗蓝牙",
                    qrBitmap = QrCodeGenerator.create(wire),
                    status = "出示二维码，等待接收端连接"
                )
            }
        } catch (error: Exception) {
            val payload = HandshakePayload(session, HandshakeRole.SENDER, 0, null, null)
            _state.update {
                it.copy(
                    channel = "低功耗蓝牙",
                    qrBitmap = QrCodeGenerator.create(payload.wireString()),
                    status = "局域网不可用，等待蓝牙连接"
                )
            }
        }
        bleSender.start(session, fileName, bytes)
    }

    fun stop() {
        stopTransports()
        _state.update {
            it.copy(
                isHosting = false,
                progress = 0.0,
                channel = "",
                endpoint = "",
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
        lanServer?.stop()
        lanServer = null
        bleSender.stop()
    }

    override fun onCleared() {
        stopTransports()
        super.onCleared()
    }
}
