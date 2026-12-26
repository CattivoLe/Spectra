package cattivole.spectra.core

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction

/**
 * Opens values written in a code for the wire: a JWT, Base64 and what is inside it. It only reads: nothing is
 * decrypted and no signature is checked. Values are named by strict rules, as an ordinary word, an identifier or a hash
 * called Base64 is worse than a value missed. What it opens is never kept, logged or handed to the assistant:
 * [TrafficSecrets] works on the request as recorded. Mirrors the iOS `ValueDecoder`: one table of values in the tests.
 */
object ValueDecoder {
    enum class Kind(val label: String) { JWT("JWT"), BASE64("Base64") }

    /**
     * A value worth opening, and where it stands: a field, a cookie, a path in JSON. An empty [name] is the whole of it.
     * [value] is the encoded part alone, without `Bearer` or a cookie's name. [declared]: the place itself says it is
     * Base64 (`Basic`), or a person does: no guessing.
     */
    data class Spot(val name: String, val kind: Kind, val value: String, val declared: Boolean = false)

    sealed class Step {
        data object Url : Step()
        data object Base64 : Step()
        data object Base64Url : Step()
        data object Gzip : Step()
        data object Deflate : Step()
        data object Jwt : Step()

        /** Into one field of what was opened before; not a decoding. */
        data class Field(val name: String) : Step()
    }

    sealed class Content {
        data class Jwt(val token: Token) : Content()
        data class Json(val text: String, val spots: List<Spot>) : Content()
        data class Text(val text: String) : Content()
        class Image(val bytes: ByteArray) : Content()
        class Binary(val bytes: ByteArray) : Content()
    }

    /** [cut]: unpacking stopped at the limit, or the packed data ends too early. */
    class Decoded(val steps: List<Step>, val content: Content, val cut: Boolean = false)

    /** [issued], [notBefore] and [expires] are seconds since the epoch, as the token has them. */
    data class Token(
        val header: String,
        val payload: String,
        val signature: Signature,
        val issued: Long?,
        val notBefore: Long?,
        val expires: Long?,
        val spots: List<Spot>,
    ) {
        enum class Signature { ALGORITHM_NONE, MISSING, UNCHECKED }
        enum class Validity { EXPIRED, NOT_YET, CURRENT, UNLIMITED }

        fun validity(now: Long): Validity = when {
            expires != null && expires <= now -> Validity.EXPIRED
            notBefore != null && notBefore > now -> Validity.NOT_YET
            expires == null -> Validity.UNLIMITED
            else -> Validity.CURRENT
        }
    }

    /** No value longer than the longest body kept. */
    const val INPUT_LIMIT = 4 * 1024 * 1024

    /** The most of a pasted text: a field cannot carry a whole body. */
    const val PASTED_LIMIT = 100_000

    /** The most one unpacking gives. */
    const val OUTPUT_LIMIT = 1024 * 1024

    /** As much as recognising a value needs of what is packed in it. */
    private const val GLIMPSE = 64 * 1024
    const val MAX_STEPS = 8

    /** How many values of one body are listed, and how many are tried. */
    const val SPOT_LIMIT = 50
    private const val TRY_LIMIT = 10_000
    private const val SHORTEST = 8

    // Recognising.

    /** What [value] is written in, when that is certain. */
    fun kindOf(value: String): Kind? {
        if (value.length < SHORTEST || value.length > INPUT_LIMIT) return null
        var text = trimmed(value)
        repeat(3) {
            if (text.length < SHORTEST) return null
            if (token(text, wantsSpots = false) != null) return Kind.JWT
            dataUrl(text)?.let { return if (it.isEmpty() || base64(it) == null) null else Kind.BASE64 }
            if (base64(text)?.let(::isTelling) == true) return Kind.BASE64
            text = trimmed(percentDecoded(text) ?: return null)
        }
        return null
    }

    /** [length] counts letters and digits, without the padding. */
    private class Raw(
        val bytes: ByteArray,
        val isUrl: Boolean,
        val length: Int,
        val padded: Boolean,
        val hasPlusAndSlash: Boolean,
        val mixed: Boolean,
        val hasDigit: Boolean,
    )

    /**
     * Reads Base64 or Base64url, with or without padding; line breaks are skipped. Only what an encoder writes passes:
     * one alphabet, a whole length, no bits left over ([loose] lets those be).
     */
    private fun base64(text: String, loose: Boolean = false): Raw? {
        // Most values end here: nothing is set aside for them.
        if (text.any { it !in 'A'..'Z' && it !in 'a'..'z' && it !in '0'..'9' && it !in "+/-_=\r\n" }) return null
        val out = ByteArrayOutputStream(text.length / 4 * 3 + 3)
        var bits = 0
        var length = 0
        var padding = 0
        var plus = false
        var slash = false
        var url = false
        var upper = false
        var lower = false
        var digit = false
        for (c in text) {
            val six = when (c) {
                in 'A'..'Z' -> { upper = true; c - 'A' }
                in 'a'..'z' -> { lower = true; c - 'a' + 26 }
                in '0'..'9' -> { digit = true; c - '0' + 52 }
                '+' -> { plus = true; 62 }
                '/' -> { slash = true; 63 }
                '-' -> { url = true; 62 }
                '_' -> { url = true; 63 }
                '=' -> { padding++; continue }
                else -> continue
            }
            if (padding > 0) return null
            bits = bits shl 6 or six
            length++
            if (length % 4 == 0) {
                out.write(bits shr 16)
                out.write(bits shr 8)
                out.write(bits)
                bits = 0
            }
        }
        val rest = length % 4
        if (length == 0 || rest == 1 || url && (plus || slash) || padding > 2 || padding > 0 && (length + padding) % 4 != 0) return null
        if (rest == 2) {
            if (!loose && bits and 0xF != 0) return null
            out.write(bits shr 4)
        } else if (rest == 3) {
            if (!loose && bits and 0x3 != 0) return null
            out.write(bits shr 10)
            out.write(bits shr 2)
        }
        return Raw(out.toByteArray(), url, length, padding > 0, plus && slash, upper && lower, digit)
    }

    /** Whether what came out of the Base64 proves it was Base64. Any word of a fitting length decodes to something. */
    private fun isTelling(raw: Raw): Boolean {
        // Any text gives capitals and small letters both; hex, numbers and most words do not have them.
        if (!raw.mixed) return false
        val bytes = raw.bytes
        val text = strictText(bytes)
        if (text != null && startsLikeJson(text)) {
            val scan = JsonScan.read(text)
            if (scan.complete && scan.isContainer) return true
        }
        if (raw.length < 16) return false
        if (text != null) return isPlausible(text, bytes.size)
        if (BodyPreview.isImage(bytes, null) || unpacked(bytes, GLIMPSE) != null) return true
        // Bytes with no meaning of their own: only when long, with a mark no identifier has, and not of a hash's size.
        if (bytes.size < 40 || bytes.size == 48 || bytes.size == 64 || !raw.hasDigit) return false
        return raw.padded || raw.length >= 200 && raw.hasPlusAndSlash
    }

    /** Text a person or a program would write, not characters that happen to be printable. The shorter, the stricter. */
    private fun isPlausible(text: String, bytes: Int): Boolean {
        var total = 0
        var plain = 0
        val scripts = HashSet<Int>()
        var strange = false
        var foreign = false
        var at = 0
        while (at < text.length) {
            val c = text.codePointAt(at)
            at += Character.charCount(c)
            total++
            if (c == ' '.code || Character.isAlphabetic(c) || Character.isDigit(c)) {
                plain++
                if (c > 127) {
                    foreign = true
                    scripts.add(if (c < 0x250) 0 else if (c in 0x400 until 0x530) 4 else c shr 8)
                }
            } else if (c > 127) {
                foreign = true
                if (c !in 0x2000 until 0x2070) strange = true
            }
        }
        if (bytes >= 40) return plain * 2 >= total
        if (foreign && (strange || scripts.size > 1 || bytes < 18)) return false
        return plain * 10 >= total * (if (bytes < 18) 9 else 8)
    }

    // Opening.

    /** Opens [spot] as far as it goes: `url → Base64 → gzip → JSON`. [prior] is how its place was reached. */
    fun open(spot: Spot, prior: List<Step> = emptyList()): Decoded {
        val steps = ArrayList<Step>()
        var cut = false
        var declared = spot.declared
        val before = prior.count { it !is Step.Field }
        fun hasRoom() = before + steps.size < MAX_STEPS
        if (spot.value.length > INPUT_LIMIT) return Decoded(emptyList(), Content.Text(spot.value.take(1000)), cut = true)
        var text = trimmed(spot.value)
        while (true) {
            if (hasRoom()) {
                token(text, wantsSpots = before + steps.size + 1 < MAX_STEPS)?.let { return Decoded(steps + Step.Jwt, Content.Jwt(it), cut) }
            }
            if (startsLikeJson(text)) {
                val spots = Spots(isOn = hasRoom())
                val scan = JsonScan.read(text, pretty = true, onString = spots::add)
                if (scan.complete) return Decoded(steps, Content.Json(scan.pretty ?: text, spots.found), cut)
                // Reading stops at the last value listed: the rest is still JSON.
                if (spots.isFull) JsonScan.read(text, pretty = true).pretty?.let { return Decoded(steps, Content.Json(it, spots.found), cut) }
            }
            if (!hasRoom()) return Decoded(steps, Content.Text(text), cut)
            val data = dataUrl(text)
            val trusted = declared || data != null
            val raw = base64(data ?: text, loose = trusted)?.takeIf { trusted || isTelling(it) }
            if (raw == null) {
                val plain = percentDecoded(text) ?: return Decoded(steps, Content.Text(text), cut)
                steps += Step.Url
                text = trimmed(plain)
                continue
            }
            declared = false
            steps += if (raw.isUrl) Step.Base64Url else Step.Base64
            var bytes = raw.bytes
            while (hasRoom()) {
                val inner = unpacked(bytes, OUTPUT_LIMIT) ?: break
                steps += inner.step
                bytes = inner.bytes
                cut = cut || inner.cut
            }
            if (BodyPreview.isImage(bytes, null)) return Decoded(steps, Content.Image(bytes), cut)
            text = trimmed(strictText(bytes, cut) ?: return Decoded(steps, Content.Binary(bytes), cut))
        }
    }

    /** What a person pasted: a value, or a header's worth of it (`Bearer …`). Null when there is nothing to open. */
    fun openPasted(text: String): Decoded? {
        val value = trimmed(text)
        if (value.isEmpty()) return null
        val bare = credentials(value)?.first ?: value
        fun Decoded.opened() = steps.isNotEmpty() || content !is Content.Text
        return open(Spot("", Kind.BASE64, bare)).takeIf { it.opened() }
            ?: open(Spot("", Kind.BASE64, bare, declared = true)).takeIf { it.opened() }
    }

    private fun token(text: String, wantsSpots: Boolean): Token? {
        if (text.length < 20 || text.length > INPUT_LIMIT || text.count { it == '.' } != 2) return null
        val parts = text.split('.')
        val head = base64(parts[0], loose = true)?.let { strictText(it.bytes) }?.takeIf(::startsLikeJson) ?: return null
        val header = JsonScan.read(head, pretty = true)
        val algorithm = header.top["alg"]?.takeIf { header.complete && it.isString } ?: return null
        val body = base64(parts[1], loose = true)?.let { strictText(it.bytes) }?.takeIf { it.startsWith("{") } ?: return null
        if (parts[2].isNotEmpty() && base64(parts[2], loose = true) == null) return null
        val spots = Spots(isOn = wantsSpots)
        JsonScan.read(body, onString = spots::add)
        val payload = JsonScan.read(body, pretty = true)
        if (!payload.complete) return null
        fun date(name: String): Long? =
            payload.top[name]?.takeIf { !it.isString }?.text?.toDoubleOrNull()?.takeIf { it in 0.0..253_402_300_799.0 }?.toLong()
        return Token(
            header = header.pretty ?: head,
            payload = payload.pretty ?: body,
            signature = when {
                algorithm.text.equals("none", ignoreCase = true) -> Token.Signature.ALGORITHM_NONE
                parts[2].isEmpty() -> Token.Signature.MISSING
                else -> Token.Signature.UNCHECKED
            },
            issued = date("iat"),
            notBefore = date("nbf"),
            expires = date("exp"),
            spots = spots.found,
        )
    }

    private class Unpacked(val step: Step, val bytes: ByteArray, val cut: Boolean)

    /** gzip and deflate, by what a recording already undoes. Null when the bytes are neither. */
    private fun unpacked(bytes: ByteArray, cap: Int): Unpacked? {
        if (bytes.size < 8) return null
        val isGzip = bytes[0] == 0x1F.toByte() && bytes[1] == 0x8B.toByte() && bytes[2] == 8.toByte()
        val (out, cut) = decodeBody(bytes, listOf(HttpField("Content-Encoding", if (isGzip) "gzip" else "deflate")), cap)
        // What cannot be unpacked comes back as it was.
        if (out.isEmpty() || out.take(64) == bytes.take(64)) return null
        if (isGzip) return Unpacked(Step.Gzip, out, cut)
        // Deflate has no mark of its own (SAML sends it bare): random bytes can start like it, but give no text for long.
        if (cut && out.size < cap) return null
        if (out.size < 16 || out.size * 2L < bytes.size) return null
        val text = strictText(out, cut) ?: return null
        return if (isPlausible(text, out.size)) Unpacked(Step.Deflate, out, cut) else null
    }

    // In a request.

    /** The values of one exchange, field by field, in the order the fields have. */
    class Found(
        val query: List<List<Spot>> = emptyList(),
        val parameters: List<List<Spot>> = emptyList(),
        val requestHeaders: List<List<Spot>> = emptyList(),
        val responseHeaders: List<List<Spot>> = emptyList(),
    )

    fun inExchange(exchange: HttpExchange): Found = Found(
        query = exchange.query.map { inValue(it.name, it.value, isForm = true) },
        parameters = exchange.parameters.map { inValue(it.name, it.value, isForm = true) },
        requestHeaders = exchange.requestHeaders.map(::inHeader),
        responseHeaders = exchange.responseHeaders.map(::inHeader),
    )

    fun inHeader(header: HttpField): List<Spot> {
        val name = header.name.lowercase()
        // HTTP/2 sends the address as a header: its parameters are listed on their own.
        if (name.startsWith(":")) return emptyList()
        return when (name) {
            "cookie" -> header.value.split(';').filter { it.isNotEmpty() }.take(100).flatMap(::cookie)
            "set-cookie" -> cookie(header.value.substringBefore(';'))
            "location", "referer", "content-location" -> {
                // OAuth hands tokens over after the `#`.
                val fields = queryFields(header.value.substringBefore('#')) + queryFields("?" + header.value.substringAfter('#', ""))
                fields.flatMap { inValue(it.name, it.value, isForm = true) }
            }
            else -> {
                val (value, isBasic) = credentials(header.value) ?: (header.value to false)
                when {
                    !isBasic -> inValue(header.name, value)
                    base64(value, loose = true) == null -> emptyList()
                    else -> listOf(Spot(header.name, Kind.BASE64, value, declared = true))
                }
            }
        }
    }

    private fun cookie(pair: String): List<Spot> =
        if ('=' in pair) inValue(pair.substringBefore('=').trim(), pair.substringAfter('=')) else emptyList()

    /** `Bearer x`, `Basic x`: the scheme goes, the value stays. True for Basic. */
    private fun credentials(value: String): Pair<String, Boolean>? {
        val scheme = value.trimStart(' ').substringBefore(' ', "").lowercase()
        if (scheme !in setOf("bearer", "basic", "jwt", "token")) return null
        val rest = value.trimStart(' ').substringAfter(' ').trim()
        return if (rest.isEmpty()) null else rest to (scheme == "basic")
    }

    /** [isForm]: a plus sent as it is has been read as a space. */
    fun inValue(name: String, value: String, isForm: Boolean = false): List<Spot> {
        if (value.length > INPUT_LIMIT) return emptyList()
        if (startsLikeJson(value)) {
            val spots = Spots(isOn = true)
            JsonScan.read(value) { text, path -> spots.add(text) { path().let { if (it.startsWith("[")) name + it else "$name.$it" } } }
            return spots.found
        }
        kindOf(value)?.let { return listOf(Spot(name, it, trimmed(value))) }
        if (!isForm || ' ' !in value) return emptyList()
        val mended = trimmed(value).replace(' ', '+')
        return listOfNotNull(kindOf(mended)?.let { Spot(name, it, mended) })
    }

    /** The strings of a JSON body, the fields of a form, or the whole body when it is one value. */
    fun inBody(body: ByteArray, contentType: String?): List<Spot> {
        val type = contentType?.lowercase().orEmpty()
        if (body.isEmpty() || listOf("image/", "video/", "audio/", "font/").any(type::startsWith)) return emptyList()
        if ("x-www-form-urlencoded" in type) {
            return formFields(body).flatMap { inValue(it.name, it.value, isForm = true) }.take(SPOT_LIMIT)
        }
        val text = String(body, Charsets.UTF_8).trimStart('\uFEFF').trim().removePrefix(")]}',").removePrefix("while(1);")
        if (startsLikeJson(text) || text.startsWith("\"")) {
            val spots = Spots(isOn = true)
            JsonScan.read(text, onString = spots::add)
            return spots.found
        }
        return listOfNotNull(kindOf(text)?.let { Spot("", it, text) })
    }

    /** Collects the values of one JSON text, and stops the reading when there are enough. */
    private class Spots(private val isOn: Boolean) {
        val found = ArrayList<Spot>()
        private var tried = 0
        val isFull get() = found.size >= SPOT_LIMIT || tried >= TRY_LIMIT

        fun add(value: String, path: () -> String): Boolean {
            if (!isOn || value.length < SHORTEST || value.indexOf(' ') in 0 until 40) return true
            tried++
            kindOf(value)?.let { found.add(Spot(path(), it, trimmed(value))) }
            return !isFull
        }
    }

    // Text.

    private fun trimmed(text: String): String {
        val plain = text.trim()
        return if (plain.length > 2 && plain.startsWith('"') && plain.endsWith('"')) plain.substring(1, plain.length - 1) else plain
    }

    private fun startsLikeJson(text: String): Boolean = text.firstOrNull { it.code > 32 }.let { it == '{' || it == '[' }

    /** The Base64 of `data:image/png;base64,…`. */
    private fun dataUrl(text: String): String? {
        if (!text.startsWith("data:")) return null
        val comma = text.take(200).indexOf(',')
        return if (comma > 0 && text.substring(0, comma).endsWith(";base64")) text.substring(comma + 1) else null
    }

    /** The bytes as text when all of them are: valid UTF-8 without control characters. A [cut] one may end inside a character. */
    private fun strictText(bytes: ByteArray, cut: Boolean = false): String? {
        var text: String? = null
        for (less in 0..(if (cut) 3 else 0)) {
            if (bytes.size <= less) break
            text = runCatching {
                Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(bytes, 0, bytes.size - less)).toString()
            }.getOrNull()
            if (text != null) break
        }
        val clean = text?.removePrefix("\uFEFF") ?: return null
        val isClean = clean.all { it.code >= 32 && it.code !in 127 until 160 && it != '\uFFFD' || it == '\n' || it == '\r' || it == '\t' }
        return clean.takeIf { isClean && it.isNotEmpty() }
    }

    /** Undoes `%7B`; a plus stays a plus. Null unless the whole text is written that way: no character a URL cannot have. */
    private fun percentDecoded(text: String): String? {
        if ('%' !in text) return null
        val out = ByteArrayOutputStream(text.length)
        var i = 0
        while (i < text.length) {
            val c = text[i]
            if (c.code <= 32 || c.code >= 127 || c in "\"<>\\^`{|}") return null
            if (c == '%') {
                val high = if (i + 2 < text.length) Character.digit(text[i + 1], 16) else -1
                val low = if (i + 2 < text.length) Character.digit(text[i + 2], 16) else -1
                if (high < 0 || low < 0) return null
                out.write(high shl 4 or low)
                i += 3
            } else {
                out.write(c.code)
                i++
            }
        }
        return strictText(out.toByteArray())
    }
}

/**
 * The values opened one from another, in memory alone. A screen knows its own by number: a route is written to disk by
 * the system, so no value may be in it.
 */
class OpenedValues {
    class Item(val spot: ValueDecoder.Spot, val prior: List<ValueDecoder.Step>)

    private val items = ArrayList<Item>()

    /** What stands in the field for a value of one's own. */
    var draft = ""

    /** Puts a value after the one numbered [after] (null starts anew) and gives its number. */
    fun add(item: Item, after: Int?): Int {
        val keep = if (after == null) 0 else after + 1
        while (items.size > keep) items.removeAt(items.size - 1)
        items.add(item)
        return items.size - 1
    }

    operator fun get(number: Int): Item? = items.getOrNull(number)
}
