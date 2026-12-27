package cattivole.spectra.platform

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.PersistableBundle
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat
import cattivole.spectra.MainActivity
import cattivole.spectra.R
import cattivole.spectra.core.CheckupReminder
import cattivole.spectra.core.CheckupReminders
import cattivole.spectra.core.TextStore
import cattivole.spectra.ui.reminderText
import cattivole.spectra.ui.tr
import kotlin.math.abs

/**
 * Android's side of the checkup reminder (rules in [CheckupReminder]): one delayed job, which shows the notification
 * and puts the next one in place. The job needs no network and does no checkup.
 */
class CheckupReminderDesk(context: Context) : CheckupReminders.Desk {
    private val context = context.applicationContext
    private val scheduler = this.context.getSystemService(JobScheduler::class.java)
    private val notices = this.context.getSystemService(NotificationManager::class.java)

    override fun waiting(): Pair<CheckupReminder.Task, Long?>? =
        scheduler?.getPendingJob(JOB_ID)?.extras?.let { extras -> extras.task()?.let { it to extras.last() } }

    override fun clockWasSet(): Boolean {
        val then = scheduler?.getPendingJob(JOB_ID)?.extras?.getLong(CLOCK) ?: return false
        return abs(clock() - then) > CLOCK_SLACK
    }

    override fun put(task: CheckupReminder.Task, last: Long?) {
        nameChannel()
        val wait = (task.at - System.currentTimeMillis()).coerceAtLeast(0)
        val job = JobInfo.Builder(JOB_ID, ComponentName(context, CheckupReminderService::class.java))
            .setMinimumLatency(wait)
            // Without a limit newer versions of Android may hold a job back for hours, until the phone charges.
            .setOverrideDeadline(wait + WINDOW)
            .setPersisted(true)
            .setExtras(
                PersistableBundle().apply {
                    putLong(ANCHOR, task.anchor)
                    putInt(NUMBER, task.number)
                    putLong(AT, task.at)
                    if (last != null) putLong(LAST, last)
                    putLong(CLOCK, clock())
                },
            )
            .build()
        scheduler?.schedule(job)
    }

    override fun cancel() {
        scheduler?.cancel(JOB_ID)
    }

    override fun clear() {
        notices?.cancel(NOTICE_ID)
    }

    /** The job has run. */
    internal fun run(extras: PersistableBundle) {
        runCatching { CheckupReminders(checkupReminderStore(context), this).run(extras.task(), extras.last(), checkupRunning) }
            .onFailure { Log.w(TAG, "the reminder was not shown", it) }
    }

    override fun show(last: Long?, quietly: Boolean) {
        nameChannel()
        if (!allowed(context)) return
        // A request code of its own: the notice of new devices has the same intent under another one.
        // Whatever of the system's is open over the app, such as a file picker, gives way: a second copy of the app must not start.
        val open = PendingIntent.getActivity(
            context, REQUEST,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP).putExtra(OPENED, true),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // No names and nothing of what was found: this is read on a locked screen.
        val notice = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_traffic)
            .setContentTitle(tr("Time for a checkup"))
            .setContentText(reminderText(last, System.currentTimeMillis()))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setSilent(quietly)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        notices?.notify(NOTICE_ID, notice)
    }

    /** Again after a change of the language, too: the system's settings show this name. */
    fun nameChannel() {
        notices?.createNotificationChannel(
            NotificationChannel(CHANNEL, tr("Checkup reminders"), NotificationManager.IMPORTANCE_DEFAULT),
        )
    }

    companion object {
        private const val TAG = "SpectraReminder"
        private const val JOB_ID = 4302
        private const val NOTICE_ID = 4202
        private const val REQUEST = 2
        private const val CHANNEL = "checkup-reminder"

        /** Marks the intent of the reminder. */
        const val OPENED = "checkupReminder"

        private const val ANCHOR = "anchor"
        private const val NUMBER = "number"
        private const val AT = "at"
        private const val LAST = "last"
        private const val CLOCK = "clock"
        private const val CLOCK_SLACK = 60_000L

        /**
         * Time for the system to run the job together with others; one that has an hour or more it may hold back. The
         * least of 15 minutes in Android 16 is only for jobs with a condition such as a network, and this one has none.
         */
        private const val WINDOW = 30 * 60_000L

        /** A checkup is running in this process: the user does not need to be reminded. */
        @Volatile
        var checkupRunning = false

        /** The wall clock against the one that is never set. After a restart it differs too: the job is then put again. */
        private fun clock() = System.currentTimeMillis() - SystemClock.elapsedRealtime()

        private fun PersistableBundle.task(): CheckupReminder.Task? =
            if (containsKey(ANCHOR) && containsKey(NUMBER) && containsKey(AT)) {
                CheckupReminder.Task(getLong(ANCHOR), getInt(NUMBER), getLong(AT))
            } else {
                null
            }

        private fun PersistableBundle.last(): Long? = if (containsKey(LAST)) getLong(LAST) else null

        /** Whether a reminder would be seen: the permission, the app's switch in the system and the channel's own. */
        fun allowed(context: Context): Boolean = appAllowed(context) && channelAllowed(context)

        private fun appAllowed(context: Context) = androidx.core.app.NotificationManagerCompat.from(context).areNotificationsEnabled()

        private fun channelAllowed(context: Context): Boolean =
            context.getSystemService(NotificationManager::class.java)?.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE

        /** The page of the system's settings where what is in the way is turned on. */
        fun settings(context: Context): Intent =
            if (appAllowed(context)) {
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL)
            } else {
                // Without the channel: named here too, Android opens a page whose switch turns on the channel and leaves the app forbidden.
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            }.putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
    }
}

/** The app's own settings, where the reminder is one of them. */
fun checkupReminderStore(context: Context): TextStore = object : TextStore {
    private val prefs = context.applicationContext.getSharedPreferences("spectra", Context.MODE_PRIVATE)
    override fun read(key: String): String? = runCatching { prefs.getString(key, null) }.getOrNull()
    override fun write(key: String, value: String) = prefs.edit().putString(key, value).apply()
}

/** Runs on the date of the reminder. */
class CheckupReminderService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        CheckupReminderDesk(this).run(params.extras)
        return false
    }

    override fun onStopJob(params: JobParameters): Boolean = false
}
