package fudan.minis.opticalfiletransfer.transport.lan

import fudan.minis.opticalfiletransfer.protocol.FileEnvelope
import fudan.minis.opticalfiletransfer.protocol.HandshakePayload
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.ServerSocket
import java.net.Socket
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class LanFileServer(
    private val sessionCode: String,
    private val fileName: String,
    private val fileData: ByteArray,
    private val expectedSSID: String? = null,
    private val onProgress: (Double) -> Unit = {},
    private val onFinished: () -> Unit = {},
    private val onSSIDVerified: (String) -> Unit = {}
) {
    private val executor = Executors.newSingleThreadExecutor()
    private val running = AtomicBoolean(false)
    private var serverSocket: ServerSocket? = null

    fun start(): Int {
        check(!running.get())
        val server = ServerSocket(0)
        server.reuseAddress = true
        serverSocket = server
        running.set(true)
        executor.execute {
            while (running.get()) {
                val client = runCatching { server.accept() }.getOrNull() ?: break
                handle(client)
            }
        }
        return server.localPort
    }

    fun stop() {
        running.set(false)
        runCatching { serverSocket?.close() }
        serverSocket = null
        executor.shutdownNow()
    }

    private fun handle(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 5_000
            val hello = BufferedReader(InputStreamReader(client.getInputStream(), Charsets.UTF_8))
                .readLine()
                ?.trim()
            val expected = "OFTC${sessionCode.uppercase(Locale.US)}"
            val parts = hello?.split('|', limit = 2) ?: return
            val receivedSSID = parts.getOrNull(1)?.takeIf(String::isNotEmpty)
                ?.let(HandshakePayload::decodeSSID)
            val normalizedExpected = expectedSSID?.let(HandshakePayload::normalizeSSID)
            val sessionMatches = parts.first().uppercase(Locale.US) == expected
            val ssidMatches = if (normalizedExpected == null) receivedSSID == null
                else normalizedExpected == receivedSSID
            if (!sessionMatches || !ssidMatches) return
            receivedSSID?.let(onSSIDVerified)

            val envelope = FileEnvelope.encode(fileName, fileData)
            onProgress(0.05)
            client.getOutputStream().use { output ->
                var offset = 0
                val chunkSize = 64 * 1024
                while (offset < envelope.size && running.get()) {
                    val count = minOf(chunkSize, envelope.size - offset)
                    output.write(envelope, offset, count)
                    offset += count
                    onProgress(offset.toDouble() / envelope.size.toDouble())
                }
                output.flush()
            }
            if (running.get()) onFinished()
        }
    }
}
