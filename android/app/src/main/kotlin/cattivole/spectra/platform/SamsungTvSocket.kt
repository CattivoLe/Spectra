package cattivole.spectra.platform

import android.annotation.SuppressLint
import android.content.Context
import android.net.Network
import cattivole.spectra.core.KnownNetworks
import cattivole.spectra.core.SamsungTv
import cattivole.spectra.core.TvTokens
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

/** The remote control channel of a Samsung TV. */
internal object SamsungTvSocket {
    /**
     * Every Samsung TV shows the same certificate of Samsung's own, made for no address: there is nothing to check.
     * Used for the TV's channel only.
     */
    @SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
    private object AnyCertificate : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>, type: String) = Unit
        override fun checkServerTrusted(chain: Array<out X509Certificate>, type: String) = Unit
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    /** Null when the TV did not take the connection within [waitMs]. [network] is null when a VPN refuses bound sockets. */
    @SuppressLint("BadHostnameVerifier")
    suspend fun connect(network: Network?, ip: String, token: String?, pressingPower: Boolean, waitMs: Long): SamsungTv.Reply? {
        val answer = CompletableDeferred<SamsungTv.Reply?>()
        val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(AnyCertificate), null) }
        val http = OkHttpClient.Builder()
            .apply { network?.let { socketFactory(it.socketFactory) } }
            .sslSocketFactory(tls.socketFactory, AnyCertificate)
            .hostnameVerifier { _, _ -> true }
            .connectTimeout(3, TimeUnit.SECONDS)
            .readTimeout(waitMs, TimeUnit.MILLISECONDS)
            .build()
        val socket = http.newWebSocket(
            Request.Builder().url(SamsungTv.remoteUrl(ip, token)).build(),
            object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    val reply = SamsungTv.reply(text)
                    if (reply != SamsungTv.Reply.Other) answer.complete(reply)
                }

                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                    answer.complete(null)
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    answer.complete(null)
                }
            },
        )
        return try {
            val reply = withTimeoutOrNull(waitMs) { answer.await() }
            if (reply is SamsungTv.Reply.Connected && pressingPower) {
                // Right after its greeting the TV may still miss a key.
                delay(250)
                if (!socket.send(SamsungTv.POWER_KEY)) return null
                // Closing at once would drop the key.
                delay(500)
            }
            reply
        } finally {
            socket.cancel()
            http.dispatcher.executorService.shutdown()
        }
    }
}

/** The tokens of this phone: in a settings file of their own, left out of backups, sealed by a Keystore key. */
fun tvTokensOf(context: Context): TvTokens {
    val prefs = context.applicationContext.getSharedPreferences(TV_TOKENS_FILE, Context.MODE_PRIVATE)
    val store = object : KnownNetworks.Store {
        override fun get(key: String): String? = prefs.getString(key, null)

        override fun put(key: String, value: String?) {
            prefs.edit().apply { if (value == null) remove(key) else putString(key, value) }.apply()
        }
    }
    return TvTokens(store, KeystoreKeyGuard("Spectra.tv-tokens"))
}

/** Named in both backup rule files as `spectra-tv-tokens.xml`; keep them in step. */
private const val TV_TOKENS_FILE = "spectra-tv-tokens"
