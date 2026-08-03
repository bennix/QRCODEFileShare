package fudan.minis.opticalfiletransfer.transport.lan

import fudan.minis.opticalfiletransfer.protocol.FileEnvelope
import fudan.minis.opticalfiletransfer.protocol.HandshakePayload
import java.io.DataInputStream
import java.io.EOFException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.Locale

data class ReceivedLanFile(
    val fileName: String,
    val fileData: ByteArray
)

class LanFileClient(
    private val connectTimeoutMillis: Int = 6_000,
    private val onProgress: (Double) -> Unit = {}
) {
    fun receive(host: String, port: Int, sessionCode: String, localSSID: String? = null): ReceivedLanFile {
        require(port in 1..65535)
        val socket = Socket()
        try {
            socket.connect(InetSocketAddress(host, port), connectTimeoutMillis)
            socket.soTimeout = connectTimeoutMillis
            val encodedSSID = localSSID?.let(HandshakePayload::encodeSSID).orEmpty()
            val hello = "OFTC${sessionCode.uppercase(Locale.US)}|$encodedSSID\n"
            socket.getOutputStream().apply {
                write(hello.toByteArray(Charsets.UTF_8))
                flush()
            }
            val input = DataInputStream(socket.getInputStream())
            val magic = ByteArray(4)
            input.readFully(magic)
            check(magic.contentEquals(FileEnvelope.magic)) { "协议头无效" }
            val nameLength = input.readUnsignedShort()
            check(nameLength in 1..FileEnvelope.maxFileNameBytes) { "文件名长度异常" }
            val nameBytes = ByteArray(nameLength)
            input.readFully(nameBytes)
            val fileName = nameBytes.toString(Charsets.UTF_8)
            check(FileEnvelope.safeFileName(fileName) == fileName) { "文件名无效" }
            val fileSize = input.readLong()
            check(fileSize in 0..Int.MAX_VALUE.toLong()) { "文件过大" }
            val expectedSha = ByteArray(32)
            input.readFully(expectedSha)

            val data = ByteArray(fileSize.toInt())
            var offset = 0
            while (offset < data.size) {
                val count = input.read(data, offset, minOf(64 * 1024, data.size - offset))
                if (count < 0) throw EOFException("连接已关闭，文件未收完")
                offset += count
                onProgress(if (data.isEmpty()) 1.0 else offset.toDouble() / data.size.toDouble())
            }
            check(FileEnvelope.sha256(data).contentEquals(expectedSha)) { "SHA256 校验失败" }
            return ReceivedLanFile(fileName, data)
        } catch (error: Exception) {
            throw IllegalStateException(error.message ?: "局域网接收失败", error)
        } finally {
            runCatching { socket.close() }
        }
    }
}
