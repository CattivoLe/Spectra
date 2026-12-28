package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject

/** One board the phone knows. Boards of a kind all advertise the same name, so the person may give each its own. */
data class RememberedSensor(
    /** The Bluetooth address: Android shows it, and it is the same on every phone. */
    val id: String,
    /** The name in its firmware, such as ESP32-C5; "" until it was connected once. */
    val board: String,
    val title: String? = null,
    /** It stands guard on a network instead of scanning. */
    val isTrap: Boolean = false,
)

/**
 * Every sensor connected on this phone and not removed since. One of them scans for the Wi‑Fi tab (`SensorLink`); the
 * ones that stand guard keep links of their own (`TrapGuard`). Mirrors the iOS SensorRoster.swift.
 */
class SensorRoster(private val store: TextStore = MemoryTextStore(), private val unnamed: () -> String = { "Spectra sensor" }) {
    var sensors: List<RememberedSensor> = decode(store.read(KEY))
        private set

    operator fun get(id: String): RememberedSensor? = sensors.firstOrNull { it.id == id }

    val traps: List<RememberedSensor> get() = sensors.filter { it.isTrap }
    val scanners: List<RememberedSensor> get() = sensors.filterNot { it.isTrap }

    /** The person's own name for it, or that of the board; the second nameless board of a kind gets a number. */
    fun name(id: String): String {
        val sensor = get(id) ?: return unnamed()
        sensor.title?.let { return it }
        val board = sensor.board.ifEmpty(unnamed)
        val at = sensors.filter { it.title == null && it.board == sensor.board }.indexOfFirst { it.id == id }
        return if (at > 0) "$board (${at + 1})" else board
    }

    fun add(id: String, board: String) {
        val known = get(id)
        when {
            known == null -> save(sensors + RememberedSensor(id, board))
            board.isNotEmpty() -> change(id) { it.copy(board = board) }
        }
    }

    /** Versions before the list knew one sensor. */
    fun migrate(id: String?, board: String) {
        if (id != null && sensors.isEmpty()) add(id, board)
    }

    fun setTrap(id: String, isTrap: Boolean) = change(id) { it.copy(isTrap = isTrap) }

    fun rename(id: String, title: String) {
        val name = title.trim()
        change(id) { sensor -> sensor.copy(title = name.take(TITLE_LIMIT).takeIf { name.isNotEmpty() && name != sensor.board }) }
    }

    fun remove(id: String) {
        if (get(id) != null) save(sensors.filterNot { it.id == id })
    }

    private fun change(id: String, change: (RememberedSensor) -> RememberedSensor) {
        val next = sensors.map { if (it.id == id) change(it) else it }
        if (next != sensors) save(next)
    }

    private fun save(next: List<RememberedSensor>) {
        sensors = next
        store.write(KEY, encode(next))
    }

    companion object {
        const val KEY = "sensors"
        private const val TITLE_LIMIT = 40

        private fun encode(sensors: List<RememberedSensor>): String = JSONArray(
            sensors.map { JSONObject().put("id", it.id).put("board", it.board).put("title", it.title).put("isTrap", it.isTrap) },
        ).toString()

        private fun decode(text: String?): List<RememberedSensor> = runCatching {
            val rows = JSONArray(text ?: return emptyList())
            (0 until rows.length()).map(rows::getJSONObject).map { row ->
                RememberedSensor(
                    id = row.getString("id"),
                    board = row.optString("board"),
                    title = if (row.has("title")) row.getString("title") else null,
                    isTrap = row.optBoolean("isTrap"),
                )
            }
        }.getOrDefault(emptyList())
    }
}
