package fudan.minis.opticalfiletransfer.transport

import fudan.minis.opticalfiletransfer.transport.lan.LanFileClient
import fudan.minis.opticalfiletransfer.transport.lan.LanFileServer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class LanTransportTest {
    @Test
    fun transfersFileOverLocalhostWithAppleHandshake() {
        val payload = ByteArray(64 * 1024) { (it % 251).toByte() }
        val server = LanFileServer("ABC12345", "sample.bin", payload)
        val port = server.start()
        try {
            val received = LanFileClient().receive("127.0.0.1", port, "ABC12345")
            assertEquals("sample.bin", received.fileName)
            assertArrayEquals(payload, received.fileData)
        } finally {
            server.stop()
        }
    }

    @Test
    fun rejectsWrongSession() {
        val server = LanFileServer("ABC12345", "sample.bin", byteArrayOf(1, 2, 3))
        val port = server.start()
        try {
            assertThrows(IllegalStateException::class.java) {
                LanFileClient(connectTimeoutMillis = 1_000)
                    .receive("127.0.0.1", port, "WRONG000")
            }
        } finally {
            server.stop()
        }
    }

    @Test
    fun requiresExactSsidForLanHandshake() {
        val server = LanFileServer(
            "ABC12345",
            "sample.bin",
            byteArrayOf(1, 2, 3),
            expectedSSID = "Office WiFi"
        )
        val port = server.start()
        try {
            assertThrows(IllegalStateException::class.java) {
                LanFileClient(connectTimeoutMillis = 1_000)
                    .receive("127.0.0.1", port, "ABC12345", "Guest WiFi")
            }
            val received = LanFileClient(connectTimeoutMillis = 1_000)
                .receive("127.0.0.1", port, "ABC12345", "Office WiFi")
            assertArrayEquals(byteArrayOf(1, 2, 3), received.fileData)
        } finally {
            server.stop()
        }
    }
}
