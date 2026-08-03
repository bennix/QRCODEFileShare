package fudan.minis.opticalfiletransfer.util

import android.annotation.SuppressLint
import android.content.Context
import android.net.ConnectivityManager
import android.net.wifi.WifiManager
import fudan.minis.opticalfiletransfer.protocol.HandshakePayload
import java.net.Inet4Address
import java.net.NetworkInterface

object LocalNetwork {
    fun primaryIPv4(context: Context): String? {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        val interfaceName = connectivity.activeNetwork
            ?.let(connectivity::getLinkProperties)
            ?.interfaceName
        val activeAddress = interfaceName
            ?.let { runCatching { NetworkInterface.getByName(it) }.getOrNull() }
            ?.inetAddresses
            ?.toList()
            ?.filterIsInstance<Inet4Address>()
            ?.firstOrNull { !it.isLoopbackAddress && it.isSiteLocalAddress }
            ?.hostAddress
        return activeAddress ?: primaryIPv4()
    }

    fun primaryIPv4(): String? =
        NetworkInterface.getNetworkInterfaces()?.toList()
            ?.asSequence()
            ?.filter { it.isUp && !it.isLoopback }
            ?.flatMap { it.inetAddresses.toList().asSequence() }
            ?.filterIsInstance<Inet4Address>()
            ?.firstOrNull { !it.isLoopbackAddress && it.isSiteLocalAddress }
            ?.hostAddress

    @SuppressLint("MissingPermission", "WifiManagerPotentialLeak")
    fun currentSSID(context: Context): String? {
        return runCatching {
            val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
            if (!wifi.isWifiEnabled) return@runCatching null
            val raw = wifi.connectionInfo?.ssid ?: return@runCatching null
            val unquoted = raw.removeSurrounding("\"")
            if (unquoted.equals("<unknown ssid>", ignoreCase = true)) return@runCatching null
            HandshakePayload.normalizeSSID(unquoted)
        }.getOrNull()
    }

    fun isSameSubnet(localIPv4: String?, remoteIPv4: String?): Boolean {
        val local = localIPv4?.split('.')?.mapNotNull(String::toIntOrNull) ?: return false
        val remote = remoteIPv4?.split('.')?.mapNotNull(String::toIntOrNull) ?: return false
        return local.size == 4 && remote.size == 4 && local.take(3) == remote.take(3)
    }
}
