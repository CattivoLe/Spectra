package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * Every network a linked sensor has joined and handed over, the phone joined
 * through Spectra, or the user added. The sensor only keeps a short unsent
 * buffer; this is the list it draws from.
 *
 * The list holds passwords, so it is written sealed by a [KeyGuard]: in the app
 * a key of the Android Keystore that never leaves the phone, so the stored text
 * is useless in a backup or on another device. Earlier versions wrote it as
 * plain text; that copy is sealed on the first read and erased. Mirrors the iOS
 * `Model/KnownNetworks.swift`.
 */
class KnownNetworks(private val store: Store, private val guard: KeyGuard) {
    /** A few strings kept between launches: a settings file in the app, a map in tests. */
    interface Store {
        fun get(key: String): String?

        /** Null removes the value. */
        fun put(key: String, value: String?)
    }

    private var cached: List<Pair<String, String>>? = null

    @Synchronized
    fun remember(ssid: String, password: String) {
        if (ssid.isEmpty()) return
        save(listOf(ssid to password) + load().filterNot { it.first == ssid })
    }

    @Synchronized
    fun forget(ssid: String) {
        save(load().filterNot { it.first == ssid })
    }

    /** Newest first. */
    @Synchronized
    fun all(): List<Pair<String, String>> = load()

    private fun load(): List<Pair<String, String>> {
        cached?.let { return it }
        val sealed = store.get(SEALED)
        val rows = if (sealed != null) {
            if (store.get(PLAIN) != null) store.put(PLAIN, null) // left behind when the move was cut short
            // A list sealed by a key this phone does not have (a copy from another phone) reads as empty.
            runCatching { decode(String(guard.open(Base64.getDecoder().decode(sealed)), Charsets.UTF_8)) }
                .getOrDefault(emptyList())
        } else {
            val plain = store.get(PLAIN)
            decode(plain).also { if (plain != null) save(it) }
        }
        cached = rows
        return rows
    }

    /**
     * The plain copy goes only once the sealed one is written. When the Keystore
     * refuses, the list lives on in memory for this run and nothing new is
     * written in the clear.
     */
    private fun save(rows: List<Pair<String, String>>) {
        cached = rows
        val sealed = runCatching {
            Base64.getEncoder().encodeToString(guard.seal(encode(rows).toByteArray(Charsets.UTF_8)))
        }.getOrNull() ?: return
        store.put(SEALED, sealed)
        store.put(PLAIN, null)
    }

    companion object {
        /** The key earlier versions wrote the list under, as plain JSON. */
        const val PLAIN = "list"
        const val SEALED = "sealed"

        fun encode(rows: List<Pair<String, String>>): String {
            val array = JSONArray()
            rows.forEach { (ssid, pass) -> array.put(JSONObject().put("ssid", ssid).put("pass", pass)) }
            return array.toString()
        }

        fun decode(text: String?): List<Pair<String, String>> {
            val array = runCatching { JSONArray(text ?: return emptyList()) }.getOrNull() ?: return emptyList()
            return buildList {
                for (index in 0 until array.length()) {
                    val obj = array.optJSONObject(index) ?: continue
                    val ssid = obj.optString("ssid")
                    if (ssid.isNotEmpty()) add(ssid to obj.optString("pass"))
                }
            }
        }
    }
}
