package cattivole.spectra.platform

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import cattivole.spectra.MainActivity
import cattivole.spectra.R
import cattivole.spectra.core.TrapAlertPlanner
import cattivole.spectra.core.TrapScan
import cattivole.spectra.core.TrapVisit
import cattivole.spectra.ui.TrapTexts
import cattivole.spectra.ui.tr
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** One notice per guest of a trap; what it does next replaces it. */
class TrapNotices(private val context: Context, private val scope: CoroutineScope) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val waiting = HashMap<String, Job>()

    /** Without it the wait would stand still while the phone sleeps. Each hold ends by itself. */
    private val awake = context.getSystemService(PowerManager::class.java)
        ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "spectra:trap")?.apply { setReferenceCounted(false) }

    /** Shows the notice at the planned time, in place of the one that is waiting or was shown about the same guest. */
    fun show(plan: TrapAlertPlanner.Plan, visit: TrapVisit, trap: String, who: () -> Who, stillWanted: () -> Boolean) {
        val tag = "${prefix(visit.sensor)}${visit.visitor}"
        waiting.remove(tag)?.cancel()
        val wait = (plan.due - System.currentTimeMillis()).coerceAtLeast(0)
        // The longest wait is a minute, after a notice about the same guest.
        awake?.acquire(AWAKE_MS)
        waiting[tag] = scope.launch {
            delay(wait)
            waiting.remove(tag)
            if (stillWanted()) post(tag, plan.news, visit, trap, who())
            if (waiting.isEmpty() && awake?.isHeld == true) awake.release()
        }
    }

    /** What is known of a guest by the time its notice is due. */
    data class Who(val name: String?, val scan: TrapScan?)

    private fun post(tag: String, news: TrapAlertPlanner.News, visit: TrapVisit, trap: String, who: Who) {
        if (!NewDeviceNotifier.allowed(context)) return
        nameChannel()
        // The password itself is not shown: a notice is seen on a locked phone too.
        val finds = TrapTexts.sorted(news.finds)
        val lines = finds.map(TrapTexts::explain) + listOfNotNull(
            listOfNotNull(who.name, visit.ip, if (who.name == null) TrapTexts.maker(visit.mac) else null).joinToString(" · "),
            if (news.ports.size == 1) TrapTexts.service(visit.service, visit.port) else tr("Ports: %s", TrapTexts.ports(news.ports)),
            news.users.takeIf { it.isNotEmpty() }?.let { tr("Names tried: %s", it.sorted().joinToString(", ")) },
            who.scan?.let(TrapTexts::title),
        )
        manager?.notify(tag, NOTICE_ID, notice("$trap: ${finds.firstOrNull()?.let(TrapTexts::title) ?: TrapTexts.title(news.level)}", lines))
    }

    private fun notice(title: String, lines: List<String>) =
        NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_traffic)
            .setContentTitle(title)
            .setContentText(lines.first())
            .setStyle(NotificationCompat.BigTextStyle().bigText(lines.joinToString("\n")))
            .setContentIntent(openSensor(context))
            .setAutoCancel(true)
            .build()

    /** Ends a check of the trap. False when the person would not have seen it. */
    fun showCheck(sensor: String, trap: String): Boolean {
        if (!NewDeviceNotifier.allowed(context)) return false
        val manager = manager ?: return false
        nameChannel()
        if (!manager.areNotificationsEnabled() || manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        manager.notify("${prefix(sensor)}check", NOTICE_ID, notice("$trap: ${tr("The check went well")}", listOf(tr("Notices of this trap reach the phone."))))
        return true
    }

    private fun nameChannel() = manager?.createNotificationChannel(
        NotificationChannel(CHANNEL, tr("Guests of the trap"), NotificationManager.IMPORTANCE_HIGH),
    )

    fun remove(sensor: String) {
        val prefix = prefix(sensor)
        waiting.keys.filter { it.startsWith(prefix) }.forEach { waiting.remove(it)?.cancel() }
        removeShown(sensor)
    }

    /** Takes away what is shown of this trap; what is still to come stays. */
    fun removeShown(sensor: String) {
        val prefix = prefix(sensor)
        manager?.activeNotifications.orEmpty().filter { it.tag?.startsWith(prefix) == true }.forEach { manager?.cancel(it.tag, it.id) }
    }

    private fun prefix(sensor: String) = "sensor-$sensor-"

    companion object {
        private const val CHANNEL = "trap-guests"
        private const val NOTICE_ID = 4203
        private const val REQUEST = 3
        private const val AWAKE_MS = 65_000L

        /** Marks the intent of a notice about a trap: a tap opens the Sensor screen. */
        const val OPENED = "sensorNotice"

        fun openSensor(context: Context): PendingIntent = PendingIntent.getActivity(
            context, REQUEST,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP).putExtra(OPENED, true),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
