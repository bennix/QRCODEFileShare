package fudan.minis.opticalfiletransfer.transport.ble

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothGattService
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import fudan.minis.opticalfiletransfer.protocol.BleChunk
import fudan.minis.opticalfiletransfer.protocol.FileEnvelope
import java.util.Locale

@SuppressLint("MissingPermission")
class BleSender(
    context: Context,
    private val onLog: (String) -> Unit,
    private val onProgress: (Double) -> Unit,
    private val onFinished: () -> Unit,
    private val onError: (String) -> Unit
) {
    private val appContext = context.applicationContext
    private val manager = context.getSystemService(BluetoothManager::class.java)
    private val adapter: BluetoothAdapter? get() = manager?.adapter
    private val handler = Handler(Looper.getMainLooper())

    private var gattServer: BluetoothGattServer? = null
    private var dataCharacteristic: BluetoothGattCharacteristic? = null
    private var connectedDevice: BluetoothDevice? = null
    private var sessionCode = ""
    private var payload = ByteArray(0)
    private var mtu = 23
    private var subscribed = false
    private var helloAccepted = false
    private var offset = 0
    private var sequence = 0u
    private var currentChunk: ByteArray? = null
    private var currentPayloadSize = 0
    private var awaitingAck = false

    private val ackTimeout = Runnable {
        if (awaitingAck) {
            onLog("蓝牙 ACK 超时，重传分片 $sequence")
            transmitCurrentChunk()
        }
    }

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings?) {
            onLog("蓝牙广播中 OFT$sessionCode")
        }

        override fun onStartFailure(errorCode: Int) {
            onError("蓝牙广播启动失败：$errorCode")
        }
    }

    private val serverCallback = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService?) {
            if (status == BluetoothGatt.GATT_SUCCESS) startAdvertising()
            else onError("蓝牙服务注册失败：$status")
        }

        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                connectedDevice = device
                onLog("蓝牙设备已连接，等待会话握手…")
            } else if (connectedDevice?.address == device.address) {
                connectedDevice = null
                subscribed = false
                helloAccepted = false
                awaitingAck = false
                handler.removeCallbacks(ackTimeout)
            }
        }

        override fun onMtuChanged(device: BluetoothDevice, mtu: Int) {
            this@BleSender.mtu = mtu
        }

        override fun onNotificationSent(device: BluetoothDevice, status: Int) {
            if (sequence == 0u) {
                onLog("蓝牙首片链路确认：$status")
            }
        }

        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic
        ) {
            val value = if (characteristic.uuid == BleIds.session) {
                sessionCode.toByteArray(Charsets.UTF_8)
            } else {
                ByteArray(0)
            }
            gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray
        ) {
            if (descriptor.uuid == BleIds.clientConfiguration) {
                subscribed = value.contentEquals(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE) ||
                    value.contentEquals(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
                onLog(
                    "蓝牙订阅：${
                        if (value.contentEquals(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE)) {
                            "indicate"
                        } else {
                            "notify"
                        }
                    }"
                )
            }
            if (responseNeeded) {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
            }
            beginIfReady()
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray
        ) {
            if (characteristic.uuid == BleIds.control) {
                val hello = value.toString(Charsets.UTF_8).trim().uppercase(Locale.US)
                if (hello.startsWith("OFTC$sessionCode")) {
                    helloAccepted = true
                    if (responseNeeded) {
                        gattServer?.sendResponse(
                            device,
                            requestId,
                            BluetoothGatt.GATT_SUCCESS,
                            offset,
                            value
                        )
                    }
                    beginIfReady()
                    return
                }
                val ack = BleChunk.parseAck(value)
                if (ack != null) handleAck(ack)
            }
            if (responseNeeded) {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
            }
        }
    }

    fun start(sessionCode: String, fileName: String, fileData: ByteArray) {
        stop()
        val bluetoothAdapter = adapter
        if (bluetoothAdapter == null || !bluetoothAdapter.isEnabled) {
            onError("请打开蓝牙")
            return
        }
        if (!bluetoothAdapter.isMultipleAdvertisementSupported) {
            onError("此手机不支持 BLE 广播，仍可使用局域网")
            return
        }
        this.sessionCode = sessionCode.uppercase(Locale.US)
        payload = FileEnvelope.encode(fileName, fileData)
        val server = manager.openGattServer(appContext, serverCallback)
        if (server == null) {
            onError("无法启动蓝牙 GATT 服务")
            return
        }
        gattServer = server

        val service = BluetoothGattService(BleIds.service, BluetoothGattService.SERVICE_TYPE_PRIMARY)
        val session = BluetoothGattCharacteristic(
            BleIds.session,
            BluetoothGattCharacteristic.PROPERTY_READ,
            BluetoothGattCharacteristic.PERMISSION_READ
        )
        val control = BluetoothGattCharacteristic(
            BleIds.control,
            BluetoothGattCharacteristic.PROPERTY_WRITE or
                BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE,
            BluetoothGattCharacteristic.PERMISSION_WRITE
        )
        val data = BluetoothGattCharacteristic(
            BleIds.data,
            BluetoothGattCharacteristic.PROPERTY_INDICATE,
            BluetoothGattCharacteristic.PERMISSION_READ
        )
        data.addDescriptor(
            BluetoothGattDescriptor(
                BleIds.clientConfiguration,
                BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
            )
        )
        service.addCharacteristic(session)
        service.addCharacteristic(control)
        service.addCharacteristic(data)
        dataCharacteristic = data
        server.addService(service)
    }

    fun stop() {
        handler.removeCallbacks(ackTimeout)
        runCatching { adapter?.bluetoothLeAdvertiser?.stopAdvertising(advertiseCallback) }
        runCatching { gattServer?.close() }
        gattServer = null
        dataCharacteristic = null
        connectedDevice = null
        subscribed = false
        helloAccepted = false
        awaitingAck = false
        currentChunk = null
        offset = 0
        sequence = 0u
        onProgress(0.0)
    }

    private fun startAdvertising() {
        val advertiser = adapter?.bluetoothLeAdvertiser ?: run {
            onError("此手机无法进行 BLE 广播")
            return
        }
        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true)
            .build()
        val data = AdvertiseData.Builder()
            .addServiceUuid(ParcelUuid(BleIds.service))
            .setIncludeDeviceName(false)
            .build()
        val scanResponse = AdvertiseData.Builder()
            .addServiceData(
                ParcelUuid(BleIds.service),
                BleInterop.sessionServiceData(sessionCode)
            )
            .build()
        advertiser.startAdvertising(settings, data, scanResponse, advertiseCallback)
    }

    private fun beginIfReady() {
        if (!subscribed || !helloAccepted || awaitingAck || offset > 0) return
        onLog("蓝牙会话匹配，开始发送…")
        sendNextChunk()
    }

    private fun sendNextChunk() {
        if (offset >= payload.size) {
            onProgress(1.0)
            onFinished()
            return
        }
        val capacity = (maxOf(20, mtu - 3) - BleChunk.headerSize).coerceAtLeast(1)
        currentPayloadSize = minOf(capacity, payload.size - offset)
        val isLast = offset + currentPayloadSize >= payload.size
        currentChunk = BleChunk.encode(
            sequence,
            isLast,
            payload.copyOfRange(offset, offset + currentPayloadSize)
        )
        awaitingAck = true
        transmitCurrentChunk()
    }

    private fun transmitCurrentChunk() {
        val device = connectedDevice ?: return
        val characteristic = dataCharacteristic ?: return
        val chunk = currentChunk ?: return
        handler.removeCallbacks(ackTimeout)
        val result = if (Build.VERSION.SDK_INT >= 33) {
            gattServer?.notifyCharacteristicChanged(device, characteristic, true, chunk)
                ?: BluetoothGatt.GATT_FAILURE
        } else {
            @Suppress("DEPRECATION")
            characteristic.value = chunk
            @Suppress("DEPRECATION")
            if (gattServer?.notifyCharacteristicChanged(device, characteristic, true) == true) {
                BluetoothGatt.GATT_SUCCESS
            } else {
                BluetoothGatt.GATT_FAILURE
            }
        }
        if (sequence == 0u) {
            onLog("蓝牙首片提交：$result（${chunk.size} 字节）")
        }
        handler.postDelayed(ackTimeout, 1_200)
    }

    private fun handleAck(ack: UInt) {
        if (!awaitingAck || ack != sequence) return
        if (sequence == 0u) onLog("蓝牙首片 ACK 已收到")
        handler.removeCallbacks(ackTimeout)
        awaitingAck = false
        offset += currentPayloadSize
        sequence += 1u
        onProgress(offset.toDouble() / payload.size.toDouble())
        sendNextChunk()
    }
}
