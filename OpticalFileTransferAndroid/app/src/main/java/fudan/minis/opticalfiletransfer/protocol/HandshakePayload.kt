package fudan.minis.opticalfiletransfer.protocol

import java.security.SecureRandom
import java.util.Base64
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
    val hostPort: Int?,
    val ssidFingerprint: String? = null,
    val supportsBLE: Boolean = true,
    val ssid: String? = null
) {
    fun wireString(): String {
        val session = sessionCode.uppercase(Locale.US).padEnd(8, '0').take(8)
        val normalizedSSID = ssid?.let(::normalizeSSID)
        if (hostIPv4 != null || normalizedSSID != null) {
            val hasLAN = hostIPv4 != null && hostPort != null && hostPort in 1..65535
            var capabilities = if (hasLAN) 0x1 else 0
            if (supportsBLE) capabilities = capabilities or 0x2
            if (normalizedSSID != null) capabilities = capabilities or 0x4
            val ipHex = if (hasLAN) ipv4ToHex(hostIPv4!!) ?: "00000000" else "00000000"
            val portHex = if (hasLAN) hostPort!!.toString(16).uppercase().padStart(4, '0') else "0000"
            val encodedSSID = normalizedSSID?.let(::encodeSSID).orEmpty()
            val encodedLength = encodedSSID.toByteArray(Charsets.UTF_8).size
            return "OFT4$session${role.wireValue}${capabilities.toString(16).uppercase()}" +
                "$ipHex$portHex${encodedLength.toString(16).uppercase().padStart(2, '0')}$encodedSSID"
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
            val original = raw.trim()
            if (original.take(4).uppercase(Locale.US) == "OFT4") {
                val body = original.drop(4)
                if (body.length < 24) return null
                val fixed = body.take(24).uppercase(Locale.US)
                val role = HandshakeRole.fromWire(fixed[8]) ?: return null
                val capabilities = fixed.substring(9, 10).toIntOrNull(16) ?: return null
                val encodedLength = fixed.substring(22, 24).toIntOrNull(16) ?: return null
                val encodedSSID = body.drop(24)
                if (encodedSSID.toByteArray(Charsets.UTF_8).size != encodedLength) return null
                val hasLAN = capabilities and 0x1 != 0
                val hasBLE = capabilities and 0x2 != 0
                val hasSSID = capabilities and 0x4 != 0
                val ip = if (hasLAN) hexToIPv4(fixed.substring(10, 18)) ?: return null else null
                val port = if (hasLAN) fixed.substring(18, 22).toIntOrNull(16) ?: return null else null
                if (hasLAN && port !in 1..65535) return null
                val decodedSSID = if (hasSSID) decodeSSID(encodedSSID) ?: return null else null
                return HandshakePayload(
                    sessionCode = fixed.take(8),
                    role = role,
                    syncCounter = 0,
                    hostIPv4 = ip,
                    hostPort = port,
                    supportsBLE = hasBLE,
                    ssid = decodedSSID
                )
            }

            val text = original.uppercase(Locale.US)
            if (text.startsWith("OFT3")) {
                val body = text.drop(4)
                if (body.length < 28) return null
                val role = HandshakeRole.fromWire(body[8]) ?: return null
                val capabilities = body.substring(9, 10).toIntOrNull(16) ?: return null
                val hasLAN = capabilities and 0x1 != 0
                val hasBLE = capabilities and 0x2 != 0
                val hasSSID = capabilities and 0x4 != 0
                val ip = if (hasLAN) hexToIPv4(body.substring(10, 18)) ?: return null else null
                val port = if (hasLAN) body.substring(18, 22).toIntOrNull(16) ?: return null else null
                if (hasLAN && port !in 1..65535) return null
                val ssid = if (hasSSID) body.substring(22, 28) else null
                if (ssid != null && !ssid.matches(Regex("[0-9A-Z]{6}"))) return null
                return HandshakePayload(body.take(8), role, 0, ip, port, ssid, hasBLE)
            }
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

        fun normalizeSSID(value: String): String? {
            val normalized = java.text.Normalizer.normalize(value, java.text.Normalizer.Form.NFC)
                .trim { it.isISOControl() }
            return normalized.takeIf {
                it.isNotEmpty() && it.toByteArray(Charsets.UTF_8).size <= 32
            }
        }

        fun encodeSSID(ssid: String): String =
            Base64.getUrlEncoder().withoutPadding().encodeToString(ssid.toByteArray(Charsets.UTF_8))

        fun decodeSSID(encoded: String): String? = try {
            val decoded = Base64.getUrlDecoder().decode(encoded)
            val value = decoded.toString(Charsets.UTF_8)
            normalizeSSID(value)
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}
