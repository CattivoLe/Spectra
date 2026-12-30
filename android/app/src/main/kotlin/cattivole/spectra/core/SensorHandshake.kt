package cattivole.spectra.core

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Whether the sensor on the line is the person's own (protocol v14). Nothing private goes to it, and nothing it says is
 * taken, until this ends well.
 *
 * The sensor obeys paired phones only, over an encrypted link. An app cannot see whether a link is encrypted, so a false
 * sensor could just say that all is fine and be given the saved networks. That is why the true one hands over a key when
 * it is paired, and proves at every connection that it has it. Mirrors the iOS `Sensor/SensorHandshake.swift`.
 */
class SensorHandshake(private val key: ByteArray?, private val nonce: ByteArray = random()) {
    enum class Refusal {
        /** It has an owner, and does not take another phone now. */
        FOREIGN,

        /** It is not the one this phone was paired with: erased since, or another one under its address. */
        CHANGED,

        /** The person did not agree, or typed another code. */
        NOT_PAIRED,

        /** The sensor does not know this phone any more, and the phone's Bluetooth settings still hold it. */
        FORGOTTEN;

        /** The key this phone has is of no use any more, and trying again changes nothing. */
        val asksToPairAnew: Boolean get() = this == CHANGED || this == FORGOTTEN
    }

    sealed class Step {
        data object Wait : Step()

        class Write(val bytes: ByteArray) : Step()

        /** A key to keep comes with a new pairing, and again when the sensor has made another one. */
        class Trusted(val newKey: ByteArray?) : Step()

        /** Firmware before v14: anybody nearby can connect to it. */
        data object Old : Step()

        data class Refused(val reason: Refusal) : Step()
    }

    private var isRead = false
    private var isOld = false
    private var isSubscribed = false
    private var hasWord = false

    /** The system asks the person to agree to the pairing, or for the code on the sensor's screen. */
    var isPairing = false
        private set
    var isDone = false
        private set

    /** What Info says: the protocol, and whose the sensor is. */
    fun read(proto: Int, own: Int?): Step {
        if (isDone) return Step.Wait
        if (proto < VERSION || own == null) {
            if (key != null) return Step.Refused(Refusal.CHANGED)
            isOld = true
            return ask()
        }
        when (own) {
            1 -> return Step.Refused(Refusal.FOREIGN)
            0, 2 -> {
                // An owner's phone that finds it with no owner: whatever stands there now, it is to be added anew.
                if (key != null) return Step.Refused(Refusal.CHANGED)
                isPairing = true
            }
        }
        isRead = true
        return ask()
    }

    fun subscribed(): Step {
        isSubscribed = true
        return ask()
    }

    /** The messages of the handshake; [Step.Wait] for all others. */
    fun receive(data: ByteArray): Step {
        when (if (data.isEmpty()) 0 else data.u8(0)) {
            0x2B -> {
                hasWord = true
                return ask()
            }
            0x2C -> {
                if (isDone || !isRead || key == null) return Step.Wait
                val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key, "HmacSHA256")) }
                if (!MessageDigest.isEqual(mac.doFinal(nonce), data.copyOfRange(1, data.size))) return Step.Refused(Refusal.CHANGED)
                return trusted(null)
            }
            0x2D -> {
                // While the proof is awaited a new key would be the false sensor's own.
                if (data.size != 1 + KEY_LENGTH || !isRead || (key != null && !isDone)) return Step.Wait
                return trusted(data.copyOfRange(1, data.size))
            }
            else -> return Step.Wait
        }
    }

    private fun trusted(newKey: ByteArray?): Step {
        isDone = true
        isPairing = false
        return Step.Trusted(newKey)
    }

    /** The sensor's word (0x2B) means that the link is encrypted and commands are obeyed. */
    private fun ask(): Step {
        if (isOld && isSubscribed && !isDone) {
            isDone = true
            return Step.Old
        }
        if (isDone || !isRead || !isSubscribed || !hasWord) return Step.Wait
        return Step.Write(if (key == null) byteArrayOf(0x18) else byteArrayOf(0x17) + nonce)
    }

    companion object {
        const val VERSION = 14
        const val KEY_LENGTH = 16

        fun random(): ByteArray = ByteArray(16).also { SecureRandom().nextBytes(it) }
    }
}

/** Which phones the sensor knows (0x2B). */
data class SensorPhones(
    val count: Int,
    val max: Int,
    /** It takes one more phone for this long. */
    val secondsLeft: Int,
) {
    companion object {
        /** How long a sensor is told to wait for another phone, in seconds. */
        const val WINDOW = 120
        val accept: ByteArray get() = byteArrayOf(0x15, WINDOW.toByte())
        val acceptNoMore: ByteArray get() = byteArrayOf(0x15, 0)
        val forgetOthers: ByteArray get() = byteArrayOf(0x16, 0)
        val erase: ByteArray get() = byteArrayOf(0x16, 1)

        fun decode(data: ByteArray): SensorPhones? =
            if (data.size < 5 || data.u8(0) != 0x2B) null else SensorPhones(data.u8(2), data.u8(3), data.u8(4))
    }
}

/** The keys of the sensors paired with, sealed like the saved networks: a copy of the settings is of no use elsewhere. */
class SensorKeys(private val store: KnownNetworks.Store, private val guard: KeyGuard) {
    /** A key that does not open is not the same as no key, for a sensor without one is taken at its word: no sensor has the empty one. */
    fun key(id: String): ByteArray? {
        val sealed = store.get(id) ?: return null
        return runCatching { guard.open(Base64.getDecoder().decode(sealed)) }.getOrNull() ?: ByteArray(SensorHandshake.KEY_LENGTH)
    }

    fun keep(id: String, key: ByteArray) {
        store.put(id, Base64.getEncoder().encodeToString(guard.seal(key)))
    }

    fun forget(id: String) = store.put(id, null)
}
