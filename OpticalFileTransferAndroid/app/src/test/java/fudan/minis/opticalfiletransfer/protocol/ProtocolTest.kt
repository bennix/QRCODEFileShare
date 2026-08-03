package fudan.minis.opticalfiletransfer.protocol

import android.bluetooth.BluetoothGattCharacteristic
import fudan.minis.opticalfiletransfer.transport.ble.BleFileReassembler
import fudan.minis.opticalfiletransfer.transport.ble.BleInterop
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtocolTest {
    @Test
    fun oft4RoundTripsFullUnicodeSsid() {
        val payload = HandshakePayload(
            sessionCode = "ABC12345",
            role = HandshakeRole.SENDER,
            syncCounter = 0,
            hostIPv4 = "192.168.1.10",
            hostPort = 8080,
            supportsBLE = true,
            ssid = "办公室 WiFi 📶"
        )
        val wire = payload.wireString()
        assertTrue(wire.startsWith("OFT4"))
        assertEquals(payload, HandshakePayload.parse(wire))
    }

    @Test
    fun parsesOft4FullSsidWithoutChangingBase64Case() {
        val parsed = HandshakePayload.parse(
            "OFT4ABC12345S7C0A8010A1F900FT2ZmaWNlIFdpRmk"
        )
        assertEquals("ABC12345", parsed?.sessionCode)
        assertEquals("192.168.1.10", parsed?.hostIPv4)
        assertEquals(8080, parsed?.hostPort)
        assertEquals("Office WiFi", parsed?.ssid)
        assertEquals(true, parsed?.supportsBLE)
    }

    @Test
    fun parsesOft3NetworkAndBleMetadata() {
        val parsed = HandshakePayload.parse("OFT3ABC12345S7C0A8010A1F90ABC123")
        assertEquals("ABC12345", parsed?.sessionCode)
        assertEquals("192.168.1.10", parsed?.hostIPv4)
        assertEquals(8080, parsed?.hostPort)
        assertEquals("ABC123", parsed?.ssidFingerprint)
        assertEquals(true, parsed?.supportsBLE)
    }

    @Test
    fun parsesLegacyOft2AppleFormat() {
        val parsed = HandshakePayload.parse("OFT2ABC12345SC0A8010A1F90")
        assertEquals("ABC12345", parsed?.sessionCode)
        assertEquals("192.168.1.10", parsed?.hostIPv4)
        assertEquals(8080, parsed?.hostPort)
    }

    @Test
    fun oft1ParsesAndRejectsInvalidInput() {
        val parsed = HandshakePayload.parse("OFT1ABC12345S0Z")
        assertEquals("ABC12345", parsed?.sessionCode)
        assertEquals(35, parsed?.syncCounter)
        assertNull(HandshakePayload.parse("https://example.com"))
    }

    @Test
    fun fileEnvelopeRoundTripsAndVerifiesSha256() {
        val bytes = "hello Android and Apple".toByteArray()
        val encoded = FileEnvelope.encode("hello.txt", bytes)
        val decoded = FileEnvelope.decode(encoded)

        assertEquals("hello.txt", decoded.fileName)
        assertArrayEquals(bytes, decoded.fileData)
        assertTrue(decoded.isShaValid)

        encoded[encoded.lastIndex] = (encoded.last() + 1).toByte()
        assertFalse(FileEnvelope.decode(encoded).isShaValid)
    }

    @Test
    fun bleChunkAndAckUseBigEndianAppleWireFormat() {
        val chunk = BleChunk.encode(
            sequence = 0x01020304u,
            isLast = true,
            payload = byteArrayOf(0x11, 0x22)
        )
        assertArrayEquals(
            byteArrayOf(
                0x4F, 0x46, 0x54, 0x42,
                0x01, 0x02, 0x03, 0x04,
                0x01, 0x00, 0x02, 0x11, 0x22
            ),
            chunk
        )
        val decoded = BleChunk.decode(chunk)
        assertEquals(0x01020304u, decoded.sequence)
        assertTrue(decoded.isLast)
        assertArrayEquals(byteArrayOf(0x11, 0x22), decoded.payload)

        val ack = BleChunk.makeAck(0x01020304u)
        assertArrayEquals(
            byteArrayOf(0x4F, 0x46, 0x54, 0x41, 0x01, 0x02, 0x03, 0x04),
            ack
        )
        assertEquals(0x01020304u, BleChunk.parseAck(ack))
    }

    @Test
    fun bleReassemblerHandlesDuplicatesAndCompletesFile() {
        val payload = ByteArray(1_000) { (it % 239).toByte() }
        val envelope = FileEnvelope.encode("ble.bin", payload)
        val reassembler = BleFileReassembler()
        val chunks = envelope.asList().chunked(120).map { it.toByteArray() }

        val first = reassembler.accept(BleChunk.decode(BleChunk.encode(0u, false, chunks[0])))
        assertEquals(0u, first.ackSequence)
        val duplicate = reassembler.accept(BleChunk.decode(BleChunk.encode(0u, false, chunks[0])))
        assertEquals(0u, duplicate.ackSequence)

        var completed: DecodedFileEnvelope? = null
        chunks.drop(1).forEachIndexed { index, bytes ->
            val sequence = (index + 1).toUInt()
            val result = reassembler.accept(
                BleChunk.decode(
                    BleChunk.encode(sequence, sequence == chunks.lastIndex.toUInt(), bytes)
                )
            )
            completed = result.completedFile ?: completed
        }
        assertEquals("ble.bin", completed?.fileName)
        assertArrayEquals(payload, completed?.fileData)
        assertTrue(completed?.isShaValid == true)
    }

    @Test
    fun bleInteropPrefersIndicationAndAdvertisesSessionServiceData() {
        val properties = BluetoothGattCharacteristic.PROPERTY_INDICATE or
            BluetoothGattCharacteristic.PROPERTY_NOTIFY
        assertArrayEquals(
            byteArrayOf(0x02, 0x00),
            BleInterop.preferredCccdValue(properties)
        )
        assertArrayEquals(
            "ABC12345".toByteArray(),
            BleInterop.sessionServiceData("abc12345")
        )
    }
}
