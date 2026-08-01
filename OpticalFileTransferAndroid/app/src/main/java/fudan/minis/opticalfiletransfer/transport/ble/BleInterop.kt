package fudan.minis.opticalfiletransfer.transport.ble

import android.bluetooth.BluetoothGattCharacteristic
import java.util.Locale

object BleInterop {
    fun preferredCccdValue(properties: Int): ByteArray = when {
        properties and BluetoothGattCharacteristic.PROPERTY_INDICATE != 0 ->
            byteArrayOf(0x02, 0x00)
        properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0 ->
            byteArrayOf(0x01, 0x00)
        else -> error("数据特征不支持通知或指示")
    }

    fun sessionServiceData(sessionCode: String): ByteArray =
        sessionCode.uppercase(Locale.US).toByteArray(Charsets.UTF_8)
}
