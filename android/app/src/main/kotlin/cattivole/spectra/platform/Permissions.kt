package cattivole.spectra.platform

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat

object Permissions {
    fun missing(context: Context): List<String> {
        val wanted = buildList {
            if (Build.VERSION.SDK_INT >= 31) {
                add(Manifest.permission.BLUETOOTH_SCAN)
                add(Manifest.permission.BLUETOOTH_CONNECT)
            }
            if (Build.VERSION.SDK_INT >= 33) {
                add(Manifest.permission.NEARBY_WIFI_DEVICES)
            }
            add(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        return wanted.filter {
            ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED
        }
    }

    /** The precise one: with only the approximate location Android keeps the network's name to itself. */
    fun hasLocation(context: Context): Boolean = granted(context, Manifest.permission.ACCESS_FINE_LOCATION)

    /** The phone's own switch: with it off Android names no networks, whatever the app is allowed. */
    fun isLocationOn(context: Context): Boolean =
        Build.VERSION.SDK_INT < 28 || context.getSystemService(LocationManager::class.java)?.isLocationEnabled != false

    /** "Nearby devices" in Android's settings, since Android 12. */
    fun hasNearby(context: Context): Boolean =
        canScanBluetooth(context) && (Build.VERSION.SDK_INT < 33 || granted(context, Manifest.permission.NEARBY_WIFI_DEVICES))

    fun canScanBluetooth(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 31) return true
        return granted(context, Manifest.permission.BLUETOOTH_SCAN) &&
            granted(context, Manifest.permission.BLUETOOTH_CONNECT)
    }

    /** Enough for a link to a sensor whose address is known. */
    fun canConnectBluetooth(context: Context): Boolean =
        Build.VERSION.SDK_INT < 31 || granted(context, Manifest.permission.BLUETOOTH_CONNECT)

    /** Without which no tag is heard. Before Android 12 that is the location. */
    fun missingForTags(context: Context): List<String> {
        val wanted = if (Build.VERSION.SDK_INT >= 31) {
            listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            listOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        return wanted.filterNot { granted(context, it) }
    }

    /** Nearby Wi-Fi on API 33+, and location on every release. Either gap yields an empty scan. */
    fun canScanWifi(context: Context): Boolean {
        val nearby = Build.VERSION.SDK_INT < 33 || granted(context, Manifest.permission.NEARBY_WIFI_DEVICES)
        return nearby && granted(context, Manifest.permission.ACCESS_FINE_LOCATION)
    }

    /** One of them was refused, and Android will still show its question. It says the same "no" before the first question and after the last. */
    fun mayAskAgain(context: Context, permissions: List<String>): Boolean {
        val activity = activity(context) ?: return false
        return permissions.any { ActivityCompat.shouldShowRequestPermissionRationale(activity, it) }
    }

    /** The app's own page in the system's settings: the way out once Android asks no more. */
    fun openSettings(context: Context) = context.startActivity(
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)),
    )

    fun activity(context: Context): Activity? {
        var current = context
        while (current is ContextWrapper) {
            if (current is Activity) return current
            current = current.baseContext
        }
        return null
    }

    private fun granted(context: Context, permission: String): Boolean =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
}
