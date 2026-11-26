package cattivole.spectra.platform

import cattivole.spectra.core.VulnFailure
import cattivole.spectra.core.VulnPage
import cattivole.spectra.core.VulnQuery
import cattivole.spectra.core.VulnResult
import cattivole.spectra.core.Vulnerabilities
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

/** Carries a question to the NVD and reads the answer. Nothing but the question's own words goes out. */
object NvdClient {
    /** The NVD answers slowly at times, a quarter of a minute for a question it has not heard lately. */
    private const val TIMEOUT_MS = 45_000

    private val pace = Mutex()
    private val sent = ArrayDeque<Long>()

    suspend fun ask(query: VulnQuery): VulnResult = Vulnerabilities.ask(query, fetch = ::fetch)

    /** Keeps the app under the NVD's limit for a client without a key: five questions in any thirty seconds. */
    private suspend fun turn() = pace.withLock {
        while (true) {
            val now = System.currentTimeMillis()
            while (sent.isNotEmpty() && now - sent.first() > 30_000) sent.removeFirst()
            if (sent.size < 4) {
                sent.addLast(now)
                break
            }
            delay((30_200 - (now - sent.first())).coerceAtLeast(200))
        }
    }

    private suspend fun fetch(address: String): VulnPage = withContext(Dispatchers.IO) {
        turn()
        runCatching {
            val connection = URL(address).openConnection() as HttpURLConnection
            try {
                connection.connectTimeout = 15_000
                connection.readTimeout = TIMEOUT_MS
                connection.useCaches = false
                connection.setRequestProperty("Accept", "application/json")
                connection.setRequestProperty("User-Agent", "Spectra")
                when (connection.responseCode) {
                    200 -> VulnPage.Text(connection.inputStream.bufferedReader().use { it.readText() })
                    403, 429, 503 -> VulnPage.Failed(VulnFailure.LIMITED)
                    else -> VulnPage.Failed(VulnFailure.UNREADABLE)
                }
            } finally {
                connection.disconnect()
            }
        }.getOrElse { VulnPage.Failed(VulnFailure.OFFLINE) }
    }
}
