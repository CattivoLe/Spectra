package cattivole.spectra.platform

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import cattivole.spectra.R
import cattivole.spectra.ui.tr

/**
 * Keeps the process alive while a sensor stands guard, so that its guests are told about at once. It does nothing
 * itself: the links are those of [TrapGuard].
 */
class TrapService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Whatever the reason for the start, Android wants the notification first.
        val stands = stand()
        starting = false
        if (!stands || !isWanted(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        running = this
        TrapGuard.of(this)
        return START_STICKY
    }

    override fun onDestroy() {
        if (running === this) running = null
        super.onDestroy()
    }

    /** False when Android refuses: started again by the system in the background, or a permission was taken away. */
    private fun stand(): Boolean = try {
        val manager = getSystemService(NotificationManager::class.java)
        // The badge of a channel cannot be changed later: the first one, which had it, gave way to another.
        runCatching { manager.deleteNotificationChannel(OLD_CHANNEL) }
        manager.createNotificationChannel(
            // It stands as long as the trap does: counted, it would leave a number on the app's icon for good.
            NotificationChannel(CHANNEL, tr("Trap on guard"), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
        )
        val notification = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_traffic)
            .setContentTitle(tr("Trap · %s", tr("On guard")))
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(TrapNotices.openSensor(this))
            .setShowWhen(false)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(ID, notification)
        }
        true
    } catch (e: RuntimeException) {
        Log.w(TAG, "the trap's service may not run now", e)
        false
    }

    companion object {
        private const val TAG = "SpectraTrap"
        private const val CHANNEL = "trap-guard"
        private const val OLD_CHANNEL = "trap"
        private const val ID = 44

        /** The one that has its notification; before that it must not be stopped, or Android takes the app down. */
        private var running: TrapService? = null
        private var starting = false

        private fun isWanted(context: Context): Boolean =
            sensorRosterOf(context).traps.isNotEmpty() && Permissions.canConnectBluetooth(context)

        /** Starts or stops it as the list of sensors says. One that is only starting looks at the list by itself. */
        fun update(context: Context) {
            if (!isWanted(context)) {
                running?.stopSelf()
                running = null
                return
            }
            if (running != null || starting) return
            starting = true
            try {
                ContextCompat.startForegroundService(context, Intent(context, TrapService::class.java))
            } catch (e: RuntimeException) {
                // Not from the background: the next time the app is opened.
                starting = false
                Log.w(TAG, "the trap's service was not started", e)
            }
        }

        /** Notifications were allowed after it had started: its own shows only when it is put up again. */
        fun showAgain() {
            running?.stand()
        }
    }
}

/** After a restart of the phone or an update of the app the traps are listened to again. */
class TrapBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) TrapService.update(context)
    }
}
