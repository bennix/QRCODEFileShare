package fudan.minis.opticalfiletransfer.transport.ble

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import fudan.minis.opticalfiletransfer.protocol.BleChunk
import fudan.minis.opticalfiletransfer.protocol.DecodedFileEnvelope
import java.util.Locale

@SuppressLint("MissingPermission")
class BleReceiver(
    context: Context,
    private val onLog: (String) -> Unit,
    private val onProgress: (Double) -> Unit,
    private val onFinished: (DecodedFileEnvelope) -> Unit,
    private val onError: (String) -> Unit
) {
    private val appContext = context.applicationContext
    private val manager = context.getSystemService(BluetoothManager::class.java)
    private val adapter get() = manager.adapter
    private val handler = Handler(Looper.getMainLooper())
    private val reassembler = BleFileReassembler()
    private val scanFilters = listOf(
        ScanFilter.Builder().setServiceUuid(ParcelUuid(BleIds.service)).build()
    )
    private val scanSettings = ScanSettings.Builder()
        .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
        .build()

    private var sessionCode = ""
    private var scanner = adapter.bluetoothLeScanner
    private var gatt: BluetoothGatt? = null
    private var sessionCharacteristic: BluetoothGattCharacteristic? = null
    private var controlCharacteristic: BluetoothGattCharacteristic? = null
    private var sessionMatched = false
    private var indicationsReady = false
    private var helloSent = false
    private var terminal = false
    private var receivedChunks = 0u
    private var retryCount = 0
    private var servicesConfigured = false

    private val timeout = Runnable {
        fail("蓝牙未找到发送端，请确认发送端保持前台并正在广播")
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            if (terminal || gatt != null) return
            scanner.stopScan(this)
            onLog("发现蓝牙发送端，正在连接…")
            gatt = result.device.connectGatt(
                appContext,
                false,
                gattCallback,
                BluetoothDevice.TRANSPORT_LE
            )
        }

        override fun onScanFailed(errorCode: Int) {
            fail("蓝牙扫描失败：$errorCode")
        }
    }

    private val gattCallback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                retryConnection(gatt, "蓝牙连接失败：$status，正在重试…")
                return
            }
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                onLog("蓝牙已连接，发现服务…")
                if (!gatt.discoverServices()) {
                    fail("无法开始发现蓝牙服务")
                }
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED && !terminal) {
                retryConnection(gatt, "蓝牙连接已断开，正在重试…")
            }
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                fail("蓝牙服务发现失败：$status")
                return
            }
            servicesConfigured = false
            if (!gatt.requestMtu(185)) configureGatt(gatt)
        }

        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) {
            configureGatt(gatt)
        }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicRead(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int
        ) {
            handleCharacteristicRead(characteristic, characteristic.value, status)
        }

        override fun onCharacteristicRead(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
            status: Int
        ) {
            handleCharacteristicRead(characteristic, value, status)
        }

        override fun onDescriptorWrite(
            gatt: BluetoothGatt,
            descriptor: BluetoothGattDescriptor,
            status: Int
        ) {
            if (descriptor.uuid == BleIds.clientConfiguration && status == BluetoothGatt.GATT_SUCCESS) {
                indicationsReady = true
                sessionCharacteristic?.let(gatt::readCharacteristic)
            }
        }

        override fun onCharacteristicWrite(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int
        ) {
            if (characteristic.uuid == BleIds.control && helloSent && receivedChunks == 0u) {
                if (status == BluetoothGatt.GATT_SUCCESS) {
                    onLog("蓝牙握手已确认，等待文件分片…")
                } else {
                    fail("蓝牙握手写入失败：$status")
                }
            }
        }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic
        ) {
            handleChanged(gatt, characteristic, characteristic.value)
        }

        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray
        ) {
            handleChanged(gatt, characteristic, value)
        }
    }

    fun connect(sessionCode: String) {
        stop()
        if (!adapter.isEnabled) {
            onError("请打开蓝牙")
            return
        }
        this.sessionCode = sessionCode.uppercase(Locale.US)
        scanner = adapter.bluetoothLeScanner
        terminal = false
        retryCount = 0
        servicesConfigured = false
        reassembler.reset()
        onLog("蓝牙扫描中（目标 OFT${this.sessionCode}）…")
        scanner.startScan(scanFilters, scanSettings, scanCallback)
        handler.postDelayed(timeout, 35_000)
    }

    fun stop() {
        handler.removeCallbacks(timeout)
        runCatching { scanner.stopScan(scanCallback) }
        runCatching { gatt?.disconnect() }
        runCatching { gatt?.close() }
        gatt = null
        sessionCharacteristic = null
        controlCharacteristic = null
        sessionMatched = false
        indicationsReady = false
        helloSent = false
        terminal = true
        receivedChunks = 0u
        retryCount = 0
        servicesConfigured = false
        reassembler.reset()
    }

    private fun handleCharacteristicRead(
        characteristic: BluetoothGattCharacteristic,
        value: ByteArray,
        status: Int
    ) {
        if (characteristic.uuid != BleIds.session || status != BluetoothGatt.GATT_SUCCESS) return
        val remote = value.toString(Charsets.UTF_8).trim().uppercase(Locale.US)
        if (remote != sessionCode) {
            fail("蓝牙会话不匹配，请重新扫码")
            return
        }
        sessionMatched = true
        handler.removeCallbacks(timeout)
        gatt?.let(::sendHelloIfReady)
    }

    private fun sendHelloIfReady(gatt: BluetoothGatt) {
        if (!sessionMatched || !indicationsReady || helloSent) return
        val control = controlCharacteristic ?: return
        helloSent = true
        onLog("蓝牙会话匹配，开始接收…")
        val result = writeCharacteristic(
            gatt,
            control,
            "OFTC$sessionCode\n".toByteArray(Charsets.UTF_8),
            BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        )
        if (result != 0) fail("蓝牙握手请求失败：$result")
    }

    private fun handleChanged(
        gatt: BluetoothGatt,
        characteristic: BluetoothGattCharacteristic,
        value: ByteArray
    ) {
        if (terminal || characteristic.uuid != BleIds.data || value.isEmpty()) return
        try {
            val chunk = BleChunk.decode(value)
            val result = reassembler.accept(chunk)
            result.ackSequence?.let { sequence ->
                controlCharacteristic?.let { control ->
                    writeCharacteristic(
                        gatt,
                        control,
                        BleChunk.makeAck(sequence),
                        BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                    )
                }
            }
            if (chunk.sequence == receivedChunks) {
                receivedChunks += 1u
                onProgress((receivedChunks.toDouble() / (receivedChunks.toDouble() + 8.0)).coerceAtMost(0.95))
            }
            result.completedFile?.let { file ->
                if (!file.isShaValid) {
                    fail("蓝牙传输 SHA256 校验失败")
                    return
                }
                terminal = true
                onProgress(1.0)
                onFinished(file)
            }
        } catch (error: Exception) {
            fail(error.message ?: "蓝牙分片无效")
        }
    }

    private fun fail(message: String) {
        if (terminal) return
        terminal = true
        handler.removeCallbacks(timeout)
        runCatching { scanner.stopScan(scanCallback) }
        onError(message)
    }

    private fun retryConnection(failedGatt: BluetoothGatt, message: String) {
        runCatching { failedGatt.close() }
        if (gatt === failedGatt) gatt = null
        sessionCharacteristic = null
        controlCharacteristic = null
        sessionMatched = false
        indicationsReady = false
        helloSent = false
        servicesConfigured = false
        if (terminal) return
        if (retryCount >= 2) {
            fail(message.substringBefore("，正在重试"))
            return
        }
        retryCount += 1
        onLog(message)
        handler.removeCallbacks(timeout)
        handler.postDelayed(timeout, 25_000)
        scanner.startScan(scanFilters, scanSettings, scanCallback)
    }

    private fun configureGatt(gatt: BluetoothGatt) {
        if (servicesConfigured || terminal) return
        servicesConfigured = true
        val service = gatt.getService(BleIds.service) ?: run {
            fail("发送端缺少 OFT 蓝牙服务")
            return
        }
        val session = service.getCharacteristic(BleIds.session)
        sessionCharacteristic = session
        controlCharacteristic = service.getCharacteristic(BleIds.control)
        val data = service.getCharacteristic(BleIds.data)
        if (session == null || controlCharacteristic == null || data == null) {
            fail("发送端蓝牙特征不完整")
            return
        }
        gatt.setCharacteristicNotification(data, true)
        val descriptor = data.getDescriptor(BleIds.clientConfiguration)
        if (descriptor == null) {
            fail("发送端不支持蓝牙指示")
            return
        }
        writeDescriptor(gatt, descriptor, BleInterop.preferredCccdValue(data.properties))
    }

    private fun writeDescriptor(
        gatt: BluetoothGatt,
        descriptor: BluetoothGattDescriptor,
        value: ByteArray
    ) {
        if (Build.VERSION.SDK_INT >= 33) {
            gatt.writeDescriptor(descriptor, value)
        } else {
            @Suppress("DEPRECATION")
            descriptor.value = value
            @Suppress("DEPRECATION")
            gatt.writeDescriptor(descriptor)
        }
    }

    private fun writeCharacteristic(
        gatt: BluetoothGatt,
        characteristic: BluetoothGattCharacteristic,
        value: ByteArray,
        writeType: Int
    ): Int {
        return if (Build.VERSION.SDK_INT >= 33) {
            gatt.writeCharacteristic(characteristic, value, writeType)
        } else {
            @Suppress("DEPRECATION")
            characteristic.writeType = writeType
            @Suppress("DEPRECATION")
            characteristic.value = value
            @Suppress("DEPRECATION")
            if (gatt.writeCharacteristic(characteristic)) 0 else -1
        }
    }
}
