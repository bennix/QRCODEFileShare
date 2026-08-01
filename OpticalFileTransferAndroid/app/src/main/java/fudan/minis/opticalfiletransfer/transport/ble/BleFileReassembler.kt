package fudan.minis.opticalfiletransfer.transport.ble

import fudan.minis.opticalfiletransfer.protocol.DecodedBleChunk
import fudan.minis.opticalfiletransfer.protocol.DecodedFileEnvelope
import fudan.minis.opticalfiletransfer.protocol.FileEnvelope
import java.io.ByteArrayOutputStream

data class BleReceiveResult(
    val ackSequence: UInt?,
    val completedFile: DecodedFileEnvelope?
)

class BleFileReassembler {
    private val stream = ByteArrayOutputStream()
    private var expectedSequence = 0u

    fun accept(chunk: DecodedBleChunk): BleReceiveResult {
        if (chunk.sequence < expectedSequence) {
            return BleReceiveResult(chunk.sequence, null)
        }
        if (chunk.sequence > expectedSequence) {
            return BleReceiveResult(null, null)
        }

        stream.write(chunk.payload)
        val accepted = expectedSequence
        expectedSequence += 1u
        val completed = if (chunk.isLast) FileEnvelope.decode(stream.toByteArray()) else null
        return BleReceiveResult(accepted, completed)
    }

    fun reset() {
        stream.reset()
        expectedSequence = 0u
    }
}
