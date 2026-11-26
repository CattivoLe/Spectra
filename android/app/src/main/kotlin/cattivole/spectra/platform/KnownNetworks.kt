package cattivole.spectra.platform

import android.content.Context
import cattivole.spectra.core.KnownNetworks

/**
 * The saved networks of this phone: the list sits in its own settings file
 * (left out of backups, see `data_extraction_rules.xml`), sealed by a Keystore
 * key of its own.
 */
fun savedNetworksOf(context: Context): KnownNetworks {
    val prefs = context.applicationContext.getSharedPreferences(KNOWN_WIFI_FILE, Context.MODE_PRIVATE)
    val store = object : KnownNetworks.Store {
        override fun get(key: String): String? = prefs.getString(key, null)

        override fun put(key: String, value: String?) {
            prefs.edit().apply { if (value == null) remove(key) else putString(key, value) }.apply()
        }
    }
    return KnownNetworks(store, KeystoreKeyGuard("Spectra.known-wifi"))
}

/** Named in both backup rule files as `spectra-known-wifi.xml`; keep them in step. */
private const val KNOWN_WIFI_FILE = "spectra-known-wifi"
