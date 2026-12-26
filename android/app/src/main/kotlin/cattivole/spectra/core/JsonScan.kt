package cattivole.spectra.core

/**
 * Reads JSON once from start to end: whether it is whole and valid, its text indented with every value and the order of
 * the fields kept as they were, the plain fields of the top object, and every string with the path to it. No recursion
 * and hard limits: the text comes from the network. Mirrors the iOS `JSONScan`.
 */
class JsonScan private constructor(private val text: String, private val wantsPretty: Boolean) {
    /** A plain value of the top object, as written: a string is unescaped, a number is not read. */
    data class Scalar(val text: String, val isString: Boolean)

    var complete = false
        private set
    /** An object or a list, not a bare string or number. */
    var isContainer = false
        private set
    /** Null unless asked for, and when the text is not whole or grew too long. */
    var pretty: String? = null
        private set
    val top = HashMap<String, Scalar>()

    private class Frame(val isObject: Boolean) {
        var key = ""
        var index = 0
        var isEmpty = true

        val end get() = if (isObject) '}' else ']'
    }

    private enum class Expect { VALUE, VALUE_OR_END, KEY, KEY_OR_END, AFTER }

    private val stack = ArrayList<Frame>()
    private val out = StringBuilder()
    private var printing = wantsPretty
    private var i = 0

    private fun write(from: Int, to: Int) {
        if (!printing) return
        out.append(text, from, to)
        fits()
    }

    private fun fits() {
        if (out.length <= PRETTY_LIMIT) return
        printing = false
        out.setLength(0)
    }

    private fun newLine() {
        if (!printing) return
        out.append('\n')
        repeat(stack.size) { out.append("  ") }
        fits()
    }

    /** Before each element: a new line, after the comma that parted it from the last one. */
    private fun element() {
        val last = stack.lastOrNull() ?: return
        last.isEmpty = false
        newLine()
    }

    private fun close() {
        val frame = stack.removeAt(stack.size - 1)
        if (!frame.isEmpty) newLine()
        write(i, i + 1)
        i++
    }

    private fun path(): String = buildString {
        for (frame in stack) {
            if (frame.isObject) {
                if (isNotEmpty()) append('.')
                append(frame.key.take(60))
            } else {
                append('[').append(frame.index).append(']')
            }
        }
    }

    /** The end of the string that starts at [i], past its closing quote; -1 when it has none. */
    private fun stringEnd(): Int {
        var end = i + 1
        while (end < text.length && text[end] != '"') end += if (text[end] == '\\') 2 else 1
        return if (end < text.length) end + 1 else -1
    }

    private fun skipBlanks() {
        while (i < text.length && text[i] in " \t\n\r") i++
    }

    private fun run(onString: (value: String, path: () -> String) -> Boolean) {
        var expect = Expect.VALUE
        while (true) {
            skipBlanks()
            if (expect == Expect.AFTER && stack.isEmpty()) {
                complete = i == text.length
                if (complete && printing) pretty = out.toString()
                return
            }
            if (i >= text.length) return
            val c = text[i]
            when {
                expect == Expect.KEY_OR_END && c == '}' || expect == Expect.VALUE_OR_END && c == ']' -> {
                    close()
                    expect = Expect.AFTER
                }
                expect == Expect.KEY || expect == Expect.KEY_OR_END -> {
                    val end = if (c == '"') stringEnd() else -1
                    if (end < 0) return
                    element()
                    stack.last().key = unescaped(i + 1, end - 1)
                    write(i, end)
                    i = end
                    skipBlanks()
                    if (i >= text.length || text[i] != ':') return
                    if (printing) out.append(": ")
                    i++
                    expect = Expect.VALUE
                }
                expect == Expect.VALUE || expect == Expect.VALUE_OR_END -> {
                    if (stack.lastOrNull()?.isObject == false) element()
                    if (c == '{' || c == '[') {
                        if (stack.size >= MAX_DEPTH) return
                        if (stack.isEmpty()) isContainer = true
                        stack.add(Frame(isObject = c == '{'))
                        write(i, i + 1)
                        i++
                        expect = if (c == '{') Expect.KEY_OR_END else Expect.VALUE_OR_END
                        continue
                    }
                    val isTop = stack.size == 1 && stack[0].isObject
                    if (c == '"') {
                        val end = stringEnd()
                        if (end < 0) return
                        val value = unescaped(i + 1, end - 1)
                        if (isTop) top[stack[0].key] = Scalar(value, isString = true)
                        if (!onString(value, ::path)) return
                        write(i, end)
                        i = end
                    } else {
                        var end = i
                        while (end < text.length && (text[end] in '0'..'9' || text[end] in 'a'..'z' || text[end] in "E+-.")) end++
                        val word = text.substring(i, end)
                        if (word !in LITERALS && !NUMBER.matches(word)) return
                        if (isTop) top[stack[0].key] = Scalar(word, isString = false)
                        write(i, end)
                        i = end
                    }
                    expect = Expect.AFTER
                }
                c == ',' -> {
                    val frame = stack.last()
                    write(i, i + 1)
                    frame.index++
                    i++
                    expect = if (frame.isObject) Expect.KEY else Expect.VALUE
                }
                c == stack.last().end -> close()
                else -> return
            }
        }
    }

    private fun unescaped(from: Int, to: Int): String {
        val raw = text.substring(from, to)
        if ('\\' !in raw) return raw
        return buildString {
            var at = 0
            while (at < raw.length) {
                val c = raw[at]
                if (c != '\\' || at + 1 >= raw.length) {
                    append(c)
                    at++
                    continue
                }
                val unit = if (raw[at + 1] == 'u' && at + 6 <= raw.length) raw.substring(at + 2, at + 6).toIntOrNull(16) else null
                if (unit != null) {
                    append(unit.toChar())
                    at += 6
                    continue
                }
                append(when (val next = raw[at + 1]) { 'n' -> '\n'; 'r' -> '\r'; 't' -> '\t'; 'b' -> '\b'; 'f' -> '\u000C'; else -> next })
                at += 2
            }
        }
    }

    companion object {
        const val MAX_DEPTH = 64

        /** Indenting can blow a small text up: past this the text is shown as it came. */
        const val PRETTY_LIMIT = 4 * 1024 * 1024
        private val LITERALS = setOf("true", "false", "null")
        private val NUMBER = Regex("""-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?""")

        /** [onString] gets every string value with a way to ask for its path, and says whether to go on. */
        fun read(text: String, pretty: Boolean = false, onString: (value: String, path: () -> String) -> Boolean = { _, _ -> true }): JsonScan =
            JsonScan(text, pretty).apply { run(onString) }
    }
}
