package cattivole.spectra.platform

import android.content.Context
import cattivole.spectra.core.KnownNetworks
import cattivole.spectra.core.SensorKeys

/** The keys of this phone's sensors, in a settings file of their own that is left out of backups. */
fun sensorKeysOf(context: Context): SensorKeys {
    val prefs = context.applicationContext.getSharedPreferences(SENSOR_KEYS_FILE, Context.MODE_PRIVATE)
    val store = object : KnownNetworks.Store {
        override fun get(key: String): String? = prefs.getString(key, null)

        override fun put(key: String, value: String?) {
            prefs.edit().apply { if (value == null) remove(key) else putString(key, value) }.apply()
        }
    }
    return SensorKeys(store, KeystoreKeyGuard("Spectra.sensor-key"))
}

/** Named in both backup rule files as `spectra-sensor-keys.xml`; keep them in step. */
private const val SENSOR_KEYS_FILE = "spectra-sensor-keys"
