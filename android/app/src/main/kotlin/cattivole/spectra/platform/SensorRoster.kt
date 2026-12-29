package cattivole.spectra.platform

import android.content.Context
import cattivole.spectra.core.SensorRoster
import cattivole.spectra.core.TextStore
import cattivole.spectra.ui.tr

private var shared: SensorRoster? = null

/** The one list of sensors of this process: the screens and the service of the traps look at the same. Main thread only. */
fun sensorRosterOf(context: Context): SensorRoster = shared ?: run {
    val prefs = context.applicationContext.getSharedPreferences("spectra", Context.MODE_PRIVATE)
    val store = object : TextStore {
        override fun read(key: String): String? = prefs.getString(key, null)
        override fun write(key: String, value: String) = prefs.edit().putString(key, value).apply()
    }
    SensorRoster(store, unnamed = { tr("Spectra sensor") }).also { shared = it }
}
