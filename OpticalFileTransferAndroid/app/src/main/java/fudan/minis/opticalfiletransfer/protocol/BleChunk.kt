package fudan.minis.opticalfiletransfer.protocol

import java.nio.ByteBuffer
import java.nio.ByteOrder

data class DecodedBleChunk(
    val sequence: UInt,
    val isLast: Boolean,
    val payload: ByteArray
)

object BleChunk {
    private val chunkMagic = byteArrayOf(0x4F, 0x46, 0x54, 0x42)
    private val ackMagic = byteArrayOf(0x4F, 0x46, 0x54, 0x41)
    const val headerSize = 11

    fun encode(sequence: UInt, isLast: Boolean, payload: ByteArray): ByteArray {
        require(payload.size <= 0xFFFF)
        return ByteBuffer.allocate(headerSize + payload.size)
            .order(ByteOrder.BIG_ENDIAN)
            .put(chunkMagic)
            .putInt(sequence.toInt())
            .put(if (isLast) 1 else 0)
            .putShort(payload.size.toShort())
            .put(payload)
            .array()
    }

    fun decode(bytes: ByteArray): DecodedBleChunk {
        require(bytes.size >= headerSize)
        val buffer = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
        val magic = ByteArray(4).also(buffer::get)
        require(magic.contentEquals(chunkMagic))
        val sequence = buffer.int.toUInt()
        val isLast = buffer.get().toInt() == 1
        val length = buffer.short.toInt() and 0xFFFF
        require(buffer.remaining() >= length)
        return DecodedBleChunk(
            sequence = sequence,
            isLast = isLast,
            payload = ByteArray(length).also(buffer::get)
        )
    }

    fun makeAck(sequence: UInt): ByteArray =
        ByteBuffer.allocate(8)
            .order(ByteOrder.BIG_ENDIAN)
            .put(ackMagic)
            .putInt(sequence.toInt())
            .array()

    fun parseAck(bytes: ByteArray): UInt? {
        if (bytes.size != 8 || !bytes.copyOfRange(0, 4).contentEquals(ackMagic)) return null
        return ByteBuffer.wrap(bytes, 4, 4).order(ByteOrder.BIG_ENDIAN).int.toUInt()
    }
}
