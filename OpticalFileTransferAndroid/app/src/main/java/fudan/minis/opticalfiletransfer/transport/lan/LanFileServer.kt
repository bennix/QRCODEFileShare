package fudan.minis.opticalfiletransfer.transport.lan

import fudan.minis.opticalfiletransfer.protocol.FileEnvelope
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
    private val onProgress: (Double) -> Unit = {},
    private val onFinished: () -> Unit = {}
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
                ?.uppercase(Locale.US)
            val expected = "OFTC${sessionCode.uppercase(Locale.US)}"
            if (hello == null || !hello.startsWith(expected)) return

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
