package cattivole.spectra.core

import java.io.ByteArrayOutputStream
import java.net.URI

/**
 * One request over plain HTTP, written and read by the app itself. Android
 * refuses cleartext to `HttpURLConnection` and iOS to `URLSession`, and the app
 * does not ask for an exception: only the Repeat screen needs it, for a request
 * the user already saw go out unencrypted. So the request goes over a socket of
 * the app's own, and [HttpAssembler], which reads recorded traffic, reads the
 * answer: lengths, chunks and Content-Encoding work as they do in a recording.
 *
 * Feed it what the server sends until [done] or [over], then call [closed]
 * unless it is done: an answer without a length ends there, which is also how
 * an endless one (a camera's picture stream) is cut at the cap. Mirrors the iOS
 * `Sniffer/PlainHttp.swift`.
 */
class PlainHttpCall private constructor(val host: String, val port: Int, val wire: ByteArray) {
    private var body = ByteArray(0)
    private val assembler = HttpAssembler(sink = BodySink { _, request, bytes ->
        if (!request) body = bytes
        !request
    })

    init {
        assembler.client(wire)
    }

    /** The whole answer has arrived. */
    val done: Boolean get() = assembler.exchanges().firstOrNull()?.endedAt != null

    /** More came than an answer may take; stop reading. */
    val over: Boolean get() = received > LIMIT

    private var received = 0L

    fun feed(data: ByteArray) {
        received += data.size
        assembler.server(data)
    }

    /** The server closed the connection, or reading stopped: an answer without a length ends here. */
    fun closed() = assembler.serverClosed()

    /** Null when no whole answer came. */
    fun result(durationMs: Long): RepeatResult? {
        val exchange = assembler.exchanges().firstOrNull()?.takeIf { it.endedAt != null } ?: return null
        return RepeatResult(exchange.status, exchange.statusText, exchange.responseHeaders, body, exchange.responseCut, durationMs, null)
    }

    companion object {
        /** The body cap of a recording, and room for the header block. */
        const val LIMIT = HttpAssembler.RESPONSE_CAP + 64 * 1024L

        /** Headers this call writes itself. */
        private val OWN = setOf("host", "connection", "content-length", "transfer-encoding")

        /** Null when the address is not an `http://` one. */
        fun of(request: RepeatRequest): PlainHttpCall? {
            val uri = runCatching { URI(request.url.trim()) }.getOrNull() ?: return null
            if (!uri.scheme.equals("http", ignoreCase = true)) return null
            val host = uri.host?.takeIf { it.isNotEmpty() } ?: return null
            val port = if (uri.port > 0) uri.port else 80
            val target = uri.rawPath.orEmpty().ifEmpty { "/" } + (uri.rawQuery?.let { "?$it" } ?: "")
            val sendsBody = request.method != "GET" && request.method != "HEAD"
            val body = request.body?.takeIf { sendsBody && it.isNotEmpty() }
            val head = buildString {
                append(request.method).append(' ').append(target).append(" HTTP/1.1\r\n")
                // URI keeps the brackets of an IPv6 address, which is how Host wants it.
                append("Host: ").append(host).append(if (port == 80) "" else ":$port").append("\r\n")
                request.headers.filter { it.name.lowercase() !in OWN }.forEach { field ->
                    append(field.name).append(": ").append(field.value.replace("\r", "").replace("\n", " ")).append("\r\n")
                }
                if (body != null || (sendsBody && request.method != "DELETE" && request.method != "OPTIONS")) {
                    append("Content-Length: ").append(body?.size ?: 0).append("\r\n")
                }
                append("Connection: close\r\n\r\n")
            }
            val wire = ByteArrayOutputStream()
            wire.write(head.toByteArray(Charsets.ISO_8859_1))
            body?.let(wire::write)
            return PlainHttpCall(host.removeSurrounding("[", "]"), port, wire.toByteArray())
        }
    }
}
