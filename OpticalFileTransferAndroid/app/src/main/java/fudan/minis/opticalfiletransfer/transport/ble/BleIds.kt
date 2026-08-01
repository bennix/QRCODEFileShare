package fudan.minis.opticalfiletransfer.transport.ble

import java.util.UUID

object BleIds {
    val service: UUID = UUID.fromString("A0F70001-0F71-4B8A-9C11-0F71D0010001")
    val session: UUID = UUID.fromString("A0F70002-0F71-4B8A-9C11-0F71D0010001")
    val control: UUID = UUID.fromString("A0F70003-0F71-4B8A-9C11-0F71D0010001")
    val data: UUID = UUID.fromString("A0F70004-0F71-4B8A-9C11-0F71D0010001")
    val clientConfiguration: UUID = UUID.fromString("00002902-0000-1000-8000-00805F9B34FB")
}
