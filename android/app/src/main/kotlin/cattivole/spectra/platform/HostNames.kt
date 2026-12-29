package cattivole.spectra.platform

import android.content.Context
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanIdentity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import kotlin.random.Random

/** Asks what one host of the phone's network is called. */
object HostNames {
    private const val WAIT_MS = 700

    /** The router is asked, which the host does not notice, and the host itself only when [directly]. */
    suspend fun ask(context: Context, ip: String, directly: Boolean): String? = withContext(Dispatchers.IO) {
        // In another network the same address is another device.
        val route = LanScanner(context).lanRoute()?.takeIf { it.subnet.contains(ip) && it.subnet.localIp != ip } ?: return@withContext null
        val id = Random.nextInt(1, 0x10000)
        val question = LanIdentity.ptrQuery(ip, id) ?: return@withContext null

        fun exchange(to: String, port: Int, payload: ByteArray): ByteArray? = runCatching {
            DatagramSocket().use { socket ->
                // An unbound one would go into a VPN's tunnel.
                route.network.bindSocket(socket)
                socket.soTimeout = WAIT_MS
                socket.connect(InetAddress.getByName(to), port)
                socket.send(DatagramPacket(payload, payload.size))
                val packet = DatagramPacket(ByteArray(1500), 1500)
                socket.receive(packet)
                packet.data.copyOf(packet.length)
            }
        }.getOrNull()

        val router = route.subnet.gateway?.takeIf { it != ip }
        // The router's own domain (".lan", ".home") says nothing about the host.
        var name = router?.let { exchange(it, 53, question) }?.let { LanIdentity.parsePtr(it, id) }?.substringBefore('.')
        if (name == null && directly) {
            name = exchange(ip, 5353, question)?.let { LanIdentity.parsePtr(it) }
                ?: exchange(ip, 137, LanIdentity.netbiosNodeStatusRequest())?.let(LanIdentity::parseNetBios)
                    ?.firstOrNull { it.suffix == 0 && !it.group }?.name
        }
        name?.let { LanDevice.usefulHostname(it, ip) }?.replace(Regex("\\.local$", RegexOption.IGNORE_CASE), "")?.take(60)?.ifEmpty { null }
    }
}
