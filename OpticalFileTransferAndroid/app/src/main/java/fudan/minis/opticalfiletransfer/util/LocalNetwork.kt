package fudan.minis.opticalfiletransfer.util

import java.net.Inet4Address
import java.net.NetworkInterface

object LocalNetwork {
    fun primaryIPv4(): String? =
        NetworkInterface.getNetworkInterfaces()?.toList()
            ?.asSequence()
            ?.filter { it.isUp && !it.isLoopback }
            ?.flatMap { it.inetAddresses.toList().asSequence() }
            ?.filterIsInstance<Inet4Address>()
            ?.firstOrNull { !it.isLoopbackAddress && it.isSiteLocalAddress }
            ?.hostAddress
}
