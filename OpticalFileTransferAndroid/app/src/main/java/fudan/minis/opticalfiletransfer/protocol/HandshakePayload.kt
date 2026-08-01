package fudan.minis.opticalfiletransfer.protocol

import java.security.SecureRandom
import java.util.Locale

enum class HandshakeRole(val wireValue: Char) {
    SENDER('S'),
    RECEIVER('R');

    companion object {
        fun fromWire(value: Char): HandshakeRole? = entries.firstOrNull { it.wireValue == value }
    }
}

data class HandshakePayload(
    val sessionCode: String,
    val role: HandshakeRole,
    val syncCounter: Int,
    val hostIPv4: String?,
    val hostPort: Int?
) {
    fun wireString(): String {
        val session = sessionCode.uppercase(Locale.US).padEnd(8, '0').take(8)
        if (hostIPv4 != null && hostPort != null && hostPort in 1..65535) {
            val ipHex = ipv4ToHex(hostIPv4)
            if (ipHex != null) {
                return "OFT2$session${role.wireValue}$ipHex${hostPort.toString(16).uppercase().padStart(4, '0')}"
            }
        }
        val sync = (syncCounter.mod(1296)).toString(36).uppercase().padStart(2, '0')
        return "OFT1$session${role.wireValue}$sync"
    }

    companion object {
        private const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTUVWXYZ"
        private val random = SecureRandom()

        fun makeSessionCode(): String = buildString(8) {
            repeat(8) { append(ALPHABET[random.nextInt(ALPHABET.length)]) }
        }

        fun parse(raw: String): HandshakePayload? {
            val text = raw.trim().uppercase(Locale.US)
            if (text.startsWith("OFT2")) {
                val body = text.drop(4)
                if (body.length < 21) return null
                val role = HandshakeRole.fromWire(body[8]) ?: return null
                val ip = hexToIPv4(body.substring(9, 17)) ?: return null
                val port = body.substring(17, 21).toIntOrNull(16) ?: return null
                if (port !in 1..65535) return null
                return HandshakePayload(body.take(8), role, 0, ip, port)
            }
            if (!text.startsWith("OFT1")) return null
            val body = text.drop(4)
            if (body.length < 9) return null
            val role = HandshakeRole.fromWire(body[8]) ?: return null
            val sync = body.drop(9).take(2).toIntOrNull(36) ?: 0
            return HandshakePayload(body.take(8), role, sync, null, null)
        }

        fun ipv4ToHex(ip: String): String? {
            val octets = ip.split('.').map { it.toIntOrNull() ?: return null }
            if (octets.size != 4 || octets.any { it !in 0..255 }) return null
            return octets.joinToString("") { it.toString(16).uppercase().padStart(2, '0') }
        }

        fun hexToIPv4(hex: String): String? {
            if (hex.length != 8) return null
            val octets = (0 until 4).map {
                hex.substring(it * 2, it * 2 + 2).toIntOrNull(16) ?: return null
            }
            return octets.joinToString(".")
        }
    }
}
