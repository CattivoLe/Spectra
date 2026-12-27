package cattivole.spectra.platform

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.net.Socket

/** Ends blocking work on sockets from another thread: closes the one in use and lets no other be opened. */
internal class Halt {
    private var isOn = false
    val isPulled: Boolean @Synchronized get() = isOn
    private var socket: Closeable? = null

    /** Watches over [socket] from now on. False, with the socket closed, when the work is to end. */
    @Synchronized
    fun watch(socket: Closeable): Boolean {
        this.socket = socket
        if (isOn) runCatching { socket.close() }
        return !isOn
    }

    @Synchronized
    fun pull() {
        isOn = true
        socket?.let { runCatching { it.close() } }
    }
}

/** Blocking [work] that ends at once when the coroutine is cancelled: no more is sent after the user has said stop. */
internal suspend fun <T> halting(work: (Halt) -> T): T = coroutineScope {
    val halt = Halt()
    val task = async(Dispatchers.IO) {
        try {
            work(halt)
        } catch (e: IOException) {
            // The socket was closed under it on purpose: that is the end that was asked for, not a failure.
            throw if (halt.isPulled) CancellationException("halted", e) else e
        }
    }
    try {
        task.await()
    } catch (e: CancellationException) {
        halt.pull()
        throw e
    }
}

/** Sends [payload] and reads the answer; see [readReply]. Null when nothing came. */
internal fun exchange(
    socket: Socket, payload: ByteArray, timeoutMs: Int, limit: Int, isWhole: (ByteArray) -> Boolean = { false }, mostMs: Int = timeoutMs * 3,
): ByteArray? {
    try {
        socket.getOutputStream().write(payload)
        socket.getOutputStream().flush()
    } catch (_: IOException) {
        return null
    }
    return readReply(socket, timeoutMs, limit, mostMs, isWhole)
}

/**
 * What the other side says until it closes, falls silent for [timeoutMs], has said [limit] bytes or all of it
 * ([isWhole]). Many devices keep the connection open after their answer, so silence is an end like any other. One that
 * drips byte by byte is cut off after [mostMs].
 */
internal fun readReply(socket: Socket, timeoutMs: Int, limit: Int, mostMs: Int, isWhole: (ByteArray) -> Boolean): ByteArray? {
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(1024)
    val end = System.nanoTime() + mostMs * 1_000_000L
    try {
        val input = socket.getInputStream()
        while (out.size() < limit) {
            val left = (end - System.nanoTime()) / 1_000_000
            if (left <= 0) break
            socket.soTimeout = minOf(left, timeoutMs.toLong()).toInt()
            val count = input.read(buffer)
            if (count < 0) break
            out.write(buffer, 0, count)
            if (isWhole(out.toByteArray())) break
        }
    } catch (_: IOException) {
        // Silence or a reset: what has come before it counts.
    }
    return out.toByteArray().takeIf { it.isNotEmpty() }
}

/** Fills [buffer]. False when the other side ends, resets or falls silent before that. */
internal fun readFully(input: InputStream, buffer: ByteArray): Boolean {
    var offset = 0
    try {
        while (offset < buffer.size) {
            val count = input.read(buffer, offset, buffer.size - offset)
            if (count < 0) return false
            offset += count
        }
    } catch (_: IOException) {
        return false
    }
    return true
}

/** The empty line after the headers has come. Enough for an answer that has no body. */
internal fun endsHeaders(reply: ByteArray): Boolean = reply.toString(Charsets.ISO_8859_1).let { "\r\n\r\n" in it || "\n\n" in it }

/** An HTTP answer has come to the end it has announced itself, by its length or by the last chunk. Not for `HEAD`. */
internal fun endsHttp(reply: ByteArray): Boolean {
    val text = reply.toString(Charsets.ISO_8859_1)
    val body = text.indexOf("\r\n\r\n").takeIf { it >= 0 }?.plus(4) ?: return false
    val headers = text.substring(0, body).lowercase()
    if (Regex("""\r\ntransfer-encoding:[^\r]*chunked""").containsMatchIn(headers)) return text.endsWith("\r\n0\r\n\r\n")
    val length = Regex("""\r\ncontent-length:[ \t]*(\d{1,9})[ \t]*\r""").find(headers)?.groupValues?.get(1)?.toInt() ?: return false
    return text.length - body >= length
}
