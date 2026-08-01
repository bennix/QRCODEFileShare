package fudan.minis.opticalfiletransfer.receiver

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import fudan.minis.opticalfiletransfer.protocol.HandshakePayload
import fudan.minis.opticalfiletransfer.protocol.HandshakeRole
import fudan.minis.opticalfiletransfer.storage.ReceivedFileStore
import fudan.minis.opticalfiletransfer.transport.ble.BleReceiver
import fudan.minis.opticalfiletransfer.transport.lan.LanFileClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

data class ReceiveUiState(
    val isScanning: Boolean = false,
    val isConnecting: Boolean = false,
    val isComplete: Boolean = false,
    val sessionCode: String? = null,
    val status: String = "扫描发送端连接二维码",
    val phase: String = "空闲",
    val progress: Double = 0.0,
    val fileName: String? = null,
    val savedFile: File? = null,
    val savedByteCount: Int = 0,
    val receivedFileCount: Int = 0,
    val error: String? = null,
    val rejectReason: String? = null
)

class ReceiveViewModel(application: Application) : AndroidViewModel(application) {
    private val _state = MutableStateFlow(
        ReceiveUiState(receivedFileCount = ReceivedFileStore.count(application))
    )
    val state: StateFlow<ReceiveUiState> = _state.asStateFlow()

    private val completed = AtomicBoolean(false)
    private var lanJob: Job? = null
    private val bleReceiver = BleReceiver(
        context = application,
        onLog = { message -> _state.update { it.copy(status = message) } },
        onProgress = { progress ->
            _state.update {
                it.copy(progress = maxOf(it.progress, progress), phase = "低功耗蓝牙接收中")
            }
        },
        onFinished = { file -> complete(file.fileName, file.fileData, "低功耗蓝牙") },
        onError = { message ->
            if (!completed.get()) {
                _state.update { it.copy(status = "$message；继续等待局域网", error = message) }
            }
        }
    )

    fun startScanning() {
        stopTransports()
        completed.set(false)
        _state.update {
            it.copy(
                isScanning = true,
                isConnecting = false,
                isComplete = false,
                sessionCode = null,
                phase = "扫描中",
                progress = 0.0,
                fileName = null,
                savedFile = null,
                savedByteCount = 0,
                status = "请将发送端二维码放入取景框",
                error = null,
                rejectReason = null
            )
        }
    }

    fun stopScanning() {
        _state.update {
            it.copy(isScanning = false, phase = if (it.isComplete) "完成" else "空闲", status = "已停止扫描")
        }
    }

    fun onQrCode(text: String) {
        if (!_state.value.isScanning || _state.value.isConnecting) return
        val payload = HandshakePayload.parse(text)
        if (payload == null) {
            _state.update { it.copy(rejectReason = "不是 OFT 握手二维码") }
            return
        }
        if (payload.role != HandshakeRole.SENDER) {
            _state.update { it.copy(rejectReason = "请扫描发送端二维码") }
            return
        }
        _state.update {
            it.copy(
                isScanning = false,
                isConnecting = true,
                sessionCode = payload.sessionCode,
                phase = "多通道连接中",
                status = "已扫到 ${payload.sessionCode}，正在连接…",
                rejectReason = null,
                error = null
            )
        }
        completed.set(false)
        bleReceiver.connect(payload.sessionCode)
        if (payload.hostIPv4 != null && payload.hostPort != null) {
            lanJob = viewModelScope.launch(Dispatchers.IO) {
                try {
                    val file = LanFileClient { progress ->
                        _state.update {
                            it.copy(progress = maxOf(it.progress, progress), phase = "局域网接收中")
                        }
                    }.receive(payload.hostIPv4, payload.hostPort, payload.sessionCode)
                    complete(file.fileName, file.fileData, "局域网")
                } catch (error: Exception) {
                    if (!completed.get()) {
                        _state.update {
                            it.copy(status = "局域网不可用，继续蓝牙连接…", error = null)
                        }
                    }
                }
            }
        }
    }

    fun reset() {
        stopTransports()
        completed.set(false)
        _state.value = ReceiveUiState(
            status = "已重置，可重新扫码",
            receivedFileCount = ReceivedFileStore.count(getApplication())
        )
    }

    fun deleteAll() {
        val count = ReceivedFileStore.deleteAll(getApplication())
        _state.update {
            it.copy(
                isComplete = false,
                savedFile = null,
                fileName = null,
                savedByteCount = 0,
                progress = 0.0,
                receivedFileCount = 0,
                phase = "空闲",
                status = if (count == 0) "没有可删除的文件" else "已删除全部 $count 个文件"
            )
        }
    }

    private fun complete(fileName: String, data: ByteArray, channel: String) {
        if (!completed.compareAndSet(false, true)) return
        val file = ReceivedFileStore.save(getApplication(), fileName, data)
        stopTransports()
        _state.update {
            it.copy(
                isScanning = false,
                isConnecting = false,
                isComplete = true,
                phase = "完成",
                progress = 1.0,
                fileName = file.name,
                savedFile = file,
                savedByteCount = data.size,
                receivedFileCount = ReceivedFileStore.count(getApplication()),
                status = "已通过${channel}保存 ${file.name}",
                error = null
            )
        }
    }

    private fun stopTransports() {
        lanJob?.cancel()
        lanJob = null
        bleReceiver.stop()
    }

    override fun onCleared() {
        stopTransports()
        super.onCleared()
    }
}
