package cattivole.spectra.platform

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** One request to a trap's web page. The page is not read further than that it came. */
object TrapKnock {
    suspend fun knock(context: Context, ip: String, port: Int, path: String): Boolean =
        withContext(Dispatchers.IO) { knock(wifi(context), ip, port, path, LIMIT_MS) }

    internal fun knock(network: Network?, ip: String, port: Int, path: String, limit: Int): Boolean = runCatching {
        NetConnect.connect(network, ip, port, limit).socket.use { socket ->
            socket.soTimeout = limit
            socket.getOutputStream().write("GET $path HTTP/1.1\r\nHost: $ip\r\nUser-Agent: Spectra\r\nConnection: close\r\n\r\n".toByteArray())
            socket.getInputStream().read() >= 0
        }
    }.getOrDefault(false)

    /** The phone may be on the mobile network by default, or in a VPN. */
    private fun wifi(context: Context): Network? {
        val connectivity = context.getSystemService(ConnectivityManager::class.java) ?: return null
        @Suppress("DEPRECATION")
        return connectivity.allNetworks.firstOrNull { network ->
            val caps = connectivity.getNetworkCapabilities(network) ?: return@firstOrNull false
            (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        }
    }

    private const val LIMIT_MS = 5_000
}
