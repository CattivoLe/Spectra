package cattivole.spectra.assistant

/** Service words a small model lets slip into a card's text. */
object AssistantText {
    // MARK: - Service words

    // Word edges spelled out: Android's regex engine (ICU) rejects the (?U) flag, and plain \b is ASCII-only on the JVM.
    private const val START = """(?<![\p{L}\p{N}_])"""

    /** The blocks a card's prompt hands the data in: see CardPrompts. */
    private const val TAG = """`?</?(?:data|check|web)(?:\s[^>]*)?>`?"""

    /** Phrases a small model builds around the tag it was given the data in, and what a person should read instead. */
    private val phrases: List<Pair<Regex, (Boolean) -> String>> = listOf(
        Regex(START + """(?:по состоянию на|согласно|судя по|по данным|исходя из)\s+$TAG""", RegexOption.IGNORE_CASE) to { _ -> "по данным Spectra" },
        Regex(START + """(?:во|в)\s+$TAG""", RegexOption.IGNORE_CASE) to { _ -> "в данных Spectra" },
        Regex(START + """из\s+$TAG""", RegexOption.IGNORE_CASE) to { _ -> "из данных Spectra" },
        Regex(START + """(?:according to|based on|as of|per)\s+(?:the\s+)?$TAG""", RegexOption.IGNORE_CASE) to { _ -> "according to Spectra's data" },
        Regex(START + """(?:in|from)\s+(?:the\s+)?$TAG""", RegexOption.IGNORE_CASE) to { _ -> "in Spectra's data" },
    )
    private val bareTag = Regex(TAG)

    /**
     * A text the model was stopped in, without the sentence or the list item it did not finish. With too little left by
     * that, all of it and an ellipsis. In step with AssistantText in AssistantCardRunner.swift.
     */
    fun finished(text: String): String {
        var end = 0
        var lineStart = 0
        for (index in text.indices) {
            if (text[index] == '\n') {
                end = index
                lineStart = index + 1
                continue
            }
            if (text[index] !in ".!?…") continue
            var next = index + 1
            while (next < text.length && text[next] in "»”\")*_`]") next++
            val last = next == text.length
            if (!last && !text[next].isWhitespace()) continue
            // "2." of a list, and an address cut at a dot.
            if (index > lineStart && text[index - 1].isDigit() &&
                (last || text.substring(lineStart, index).all { it.isDigit() || it.isWhitespace() })
            ) continue
            // An abbreviation: the sentence goes on.
            if (text.substring(next).firstOrNull { !it.isWhitespace() }?.isLowerCase() == true) continue
            end = next
        }
        val lines = text.substring(0, end).split("\n").toMutableList()
        // Words that only announce what has been cut off.
        while (lines.isNotEmpty()) {
            val line = lines.last().trim()
            val heading = line.startsWith("**") && line.endsWith("**") && line.dropLast(2).lastOrNull() !in ".!?…".toSet()
            if (line.isEmpty() || line.endsWith(":") || line.endsWith(":**") || heading) {
                lines.removeAt(lines.lastIndex)
            } else {
                break
            }
        }
        val kept = lines.joinToString("\n").trim()
        if (kept.isNotEmpty() && kept.length * 3 >= text.length) return kept
        return if (text.isEmpty()) text else "$text …"
    }

    /**
     * Takes the service tags out of a text: «По состоянию на <data>:» reads «По данным Spectra:». The model
     * sees its data inside such tags and now and then names them; the person never saw them.
     */
    fun polish(text: String): String {
        if (!text.contains('<')) return text
        var result = text
        for ((pattern, replacement) in phrases) {
            result = pattern.replace(result) { match ->
                val words = replacement(true)
                if (match.value.first().isUpperCase()) words.replaceFirstChar { it.uppercase() } else words
            }
        }
        val russian = result.any { it in 'а'..'я' || it in 'А'..'Я' }
        result = bareTag.replace(result) { if (russian) "данные Spectra" else "Spectra's data" }
        return result
    }
}
