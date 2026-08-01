package fudan.minis.opticalfiletransfer.protocol

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

data class DecodedFileEnvelope(
    val fileName: String,
    val fileData: ByteArray,
    val expectedSha256: ByteArray,
    val isShaValid: Boolean
)

object FileEnvelope {
    val magic = byteArrayOf(0x4F, 0x46, 0x54, 0x53)
    const val fixedHeaderSize = 4 + 2 + 8 + 32
    const val maxFileNameBytes = 1023

    fun encode(fileName: String, fileData: ByteArray): ByteArray {
        val safeName = safeFileName(fileName)
        val nameBytes = safeName.toByteArray(Charsets.UTF_8)
        require(nameBytes.isNotEmpty() && nameBytes.size <= maxFileNameBytes)
        val digest = sha256(fileData)
        return ByteBuffer.allocate(fixedHeaderSize + nameBytes.size + fileData.size)
            .order(ByteOrder.BIG_ENDIAN)
            .put(magic)
            .putShort(nameBytes.size.toShort())
            .put(nameBytes)
            .putLong(fileData.size.toLong())
            .put(digest)
            .put(fileData)
            .array()
    }

    fun decode(bytes: ByteArray): DecodedFileEnvelope {
        require(bytes.size >= fixedHeaderSize)
        val buffer = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
        val actualMagic = ByteArray(4).also(buffer::get)
        require(actualMagic.contentEquals(magic)) { "OFTS magic invalid" }
        val nameLength = buffer.short.toInt() and 0xFFFF
        require(nameLength in 1..maxFileNameBytes)
        require(buffer.remaining() >= nameLength + 8 + 32)
        val nameBytes = ByteArray(nameLength).also(buffer::get)
        val fileName = nameBytes.toString(Charsets.UTF_8)
        require(safeFileName(fileName) == fileName)
        val fileSize = buffer.long
        require(fileSize >= 0 && fileSize <= Int.MAX_VALUE)
        val expectedSha = ByteArray(32).also(buffer::get)
        require(buffer.remaining() >= fileSize.toInt())
        val data = ByteArray(fileSize.toInt()).also(buffer::get)
        return DecodedFileEnvelope(
            fileName = fileName,
            fileData = data,
            expectedSha256 = expectedSha,
            isShaValid = expectedSha.contentEquals(sha256(data))
        )
    }

    fun sha256(data: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-256").digest(data)

    fun safeFileName(raw: String): String {
        val leaf = raw.replace('\\', '/').substringAfterLast('/').trim()
        require(leaf.isNotEmpty() && leaf != "." && leaf != "..")
        return leaf
    }
}
