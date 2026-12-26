package cattivole.spectra

import cattivole.spectra.assistant.CardAction
import cattivole.spectra.assistant.CardPrompts
import cattivole.spectra.assistant.TrafficCards
import cattivole.spectra.core.HttpField
import cattivole.spectra.core.JsonScan
import cattivole.spectra.core.TrafficSecrets
import cattivole.spectra.core.ValueDecoder
import cattivole.spectra.core.ValueDecoder.Content
import cattivole.spectra.core.ValueDecoder.Kind
import cattivole.spectra.core.ValueDecoder.Spot
import cattivole.spectra.core.ValueDecoder.Step
import cattivole.spectra.core.ValueDecoder.Token
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.Base64
import java.util.zip.GZIPOutputStream

class ValueDecoderTest {
    private class Case(val value: String, val kind: String, val steps: String, val inside: String)

    /**
     * The same table is in iOS's `ValueDecoderTests`: the rules are one. The value, its label, the steps down, and how
     * what is inside begins.
     */
    private val encoded = listOf(
        // Tokens.
        Case("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8", "JWT", "JWT", "{\n  \"sub\": \"1234567890\""),
        Case("eyJhbGciOiAibm9uZSJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.", "JWT", "JWT", "{\n  \"sub\": \"1234567890\""),
        Case("\"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8\"", "JWT", "JWT", "{\n  \"sub\": \"1234567890\""),
        Case("eyJhbGciOiAibm9uZSJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.eCF-eCF-eCF-", "JWT", "JWT", "{\n  \"sub\""),
        Case("ZXlKaGJHY2lPaUpJVXpJMU5pSXNJblI1Y0NJNklrcFhWQ0o5LmV5SnpkV0lpT2lJeE1qTTBOVFkzT0Rrd0lpd2libUZ0WlNJNklrUmxiVzhnVlhObGNpSXNJbWxoZENJNk1UVXhOakl6T1RBeU1pd2laWGh3SWpveE5URTJNalF5TmpJeWZRLkFBRUNBd1FGQmdjSUNRb0xEQTBPRHhBUkVoTVVGUllYR0JrYUd4d2RIaDg=", "Base64", "Base64 JWT", "{\n  \"sub\""),
        // Text and JSON, both alphabets, with padding and without.
        Case("eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ==", "Base64", "Base64", "{\n  \"user\": \"demo\",\n  \"plan\": \"free\",\n  \"ids\": [\n    1,"),
        Case("eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ", "Base64", "Base64", "{\n  \"user\""),
        Case("eyJhIjoxfQ==", "Base64", "Base64", "{\n  \"a\": 1\n}"),
        Case("WzEyMzRd", "Base64", "Base64", "[\n  1234\n]"),
        Case("VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFnYWluIGFuZCBhZ2Fpbi4=", "Base64", "Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFnYWluIGFuZCBhZ2Fpbi4", "Base64", "Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("0J/RgNC40LLQtdGCLCDRjdGC0L4g0L/RgNC+0LLQtdGA0LrQsA==", "Base64", "Base64", "Привет, это проверка"),
        Case("0J_RgNC40LLQtdGCPyDQrdGC0L4g0L_RgNC-0LLQtdGA0LrQsD4-", "Base64", "Base64url", "Привет? Это проверка>>"),
        Case("dXNlcj1kZW1vJmNpdHk9UGFyaXMmcGFnZT0yJnNvcnQ9bmFtZQ==", "Base64", "Base64", "user=demo&city"),
        Case("VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFn\nYWluIGFuZCBhZ2Fpbi5UaGUgcXVpY2sgYnJvd24gZm94IGp1bXBzIG92ZXIgdGhlIGxhenkgZG9n\nLCBhZ2FpbiBhbmQgYWdhaW4gYW5kIGFnYWluLg==\n", "Base64", "Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        // Steps under steps.
        Case("eyJxIjoiYT9iPmMifQ%3D%3D", "Base64", "URL Base64", "{\n  \"q\": \"a?b>c\"\n}"),
        Case("eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfSA%253D", "Base64", "URL URL Base64", "{\n  \"user\""),
        Case("VkdobElIRjFhV05ySUdKeWIzZHVJR1p2ZUNCcWRXMXdjeUJ2ZG1WeUlIUm9aU0JzWVhwNUlHUnZaeXdnWVdkaGFXNGdZVzVrSUdGbllXbHVJR0Z1WkNCaFoyRnBiaTQ9", "Base64", "Base64 Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("JTdCJTIydXNlciUyMiUzQSUyMmRlbW8lMjIlMkMlMjJwbGFuJTIyJTNBJTIyZnJlZSUyMiUyQyUyMmlkcyUyMiUzQSU1QjElMkMyJTJDMyU1RCU3RA==", "Base64", "Base64 URL", "{\n  \"user\""),
        Case("H4sIAAAAAAACE6tWKi1OLVKyUkpJzc1X0lEqyEnMA/LSilJTgbzMlGIlq2hDHSMd49haANhhPVkrAAAA", "Base64", "Base64 gzip", "{\n  \"user\""),
        Case("eJwLyUhVKCzNTM5WSCrKL89TSMuvUMgqzS0oVsgvSy1SKAFK5yRWVSqk5KfrKCSmJ2bmKSTmpaCz9ACcahk6", "Base64", "Base64 deflate", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("sylOzM0psHIsLcnIC0otLE0tLlHwdLFVik9Jzc1XUghLLSrOzM%2BzVTLSM1CyswEptvIsLi5NLbLLKCkpKLbS1y8u0EutSMwtyEnVS87PtdFHVgPhoRpvBwA%3D", "Base64", "URL Base64 deflate", "<samlp:AuthnRequest ID=\"_demo\""),
        // Pictures and plain bytes.
        Case("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC", "Base64", "Base64", "image"),
        Case("data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC", "Base64", "Base64", "image"),
        Case("data:text/plain;base64,c2hvcnQ=", "Base64", "Base64", "short"),
        Case("pU3KGCUwux1tEyze1iN7LtkeP3IfyxlxF0SU1kk8nVw0YL4xIB5p/tqg7ui5mX9cfCmZ/a/lkyU81lSvTfrXFCegrrP+6SMvivIhH57kkcWxCw==", "Base64", "Base64", "bytes"),
    )

    /** Never labelled. Also the same on iOS. */
    private val ordinary = listOf(
        // Words, names and paths.
        "password", "applicationName", "international", "NotificationSettings", "XMLHttpRequestUpload", "application/json",
        "images/Backgrounds/Header12", "/usr/local/share/data", "com.example.app", "hello world hello world",
        "ThisIsALongCamelCaseIdentifierName2026", "iPhone16ProMaxDeepBlue256GB", "SCREAMING_SNAKE_CASE_NAME", "kebab-case-name-of-a-thing",
        "Mozilla/5.0", "text/html,application/xhtml+xml", "cloudcapSturdily", "enfesterUnretted",
        // Numbers, hashes and identifiers.
        "1234567890123456", "20261226T101500Z", "1.2.3", "GA1.2.1234567890.1700000000", "10.0.0.1", "fe01ce2a7fbac8fafaed7c982a04e229",
        "89e495e7941cf9e40e6980d14a16bf023ccd4c91", "2a97516c354b68848cdbd8f54a226a0a55b21ed138e207ad6c5cbb9c00aa5aea",
        "2A97516C354B68848CDBD8F54A226A0A55B21ED138E207AD6C5CBB9C00AA5AEA",
        "26c669cd0814ac40e5328752b21c4aa6450d16295e4eec30356a06a911c23983aaebe12d5da38eeebfc1b213be650498df8419194d5a26c7e0a50af156853c79",
        "550e8400-e29b-41d4-a716-446655440000", "550E8400-E29B-41D4-A716-446655440000", "507f1f77bcf86cd799439011", "/gHOKn+6yPr67XyYKgTiKQ==",
        "ieSV55Qc+eQOaYDRSha/AjzNTJE=", "KpdRbDVLaISM29j1SiJqClWyHtE44getbFy7nACqWuo=",
        "3P4QPFyd3R5VGhcOhVNAM6WcXG9Qm4wQHtSJ1wzerdJDbKgyP7TNnjaZzfop/x+0",
        "JsZpzQgUrEDlModSshxKpkUNFileTuwwNWoGqRHCOYOq6+EtXaOO7r/BshO+ZQSY34QZGU1aJsfgpQrxVoU8eQ==",
        "sha256-KpdRbDVLaISM29j1SiJqClWyHtE44getbFy7nACqWuo=", "dQw4w9WgXcQ", "V1StGXR8_Z5jdHi6B-myT", "01ARZ3NDEKTSV4RRFFQ69G5FAV",
        "AKIAIOSFODNN7EXAMPLE", "3kTMd8fJ2nQpX7vL9wZb",
        // Too short, broken, or not what it looks like.
        "", "dGVzdA==", "eyJhbGci", "a.b.c", "abcd.efgh.ijkl",
        "VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFnYWluIGFuZCBhZ2Fpbi4!",
        "eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ===", "eyJ1c2VyIjoiZGVtbyIs-_+/YW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ==", "100%25",
        "hello%20world%20hello", "%E0%A4%A",
        "pU3KGCUwux1tEyze1iN7LtkeP3IfyxlxF0SU1kk8nVw0YL4xIB5p_tqg7ui5mX9cfCmZ_a_lkyU81lSvTfrXFCegrrP-6SMvivIhH57kkcWxCw", "data:image/png;base64,",
        "data:text/plain,hello%20there", "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.bm90IGpzb24.x",
    )

    private fun shown(steps: List<Step>) = steps.joinToString(" ") { step ->
        when (step) {
            Step.Url -> "URL"
            Step.Base64 -> "Base64"
            Step.Base64Url -> "Base64url"
            Step.Gzip -> "gzip"
            Step.Deflate -> "deflate"
            Step.Jwt -> "JWT"
            is Step.Field -> "." + step.name
        }
    }

    private fun inside(content: Content) = when (content) {
        is Content.Jwt -> content.token.payload
        is Content.Json -> content.text
        is Content.Text -> content.text
        is Content.Image -> "image"
        is Content.Binary -> "bytes"
    }

    private fun open(value: String, prior: List<Step> = emptyList(), declared: Boolean = false) =
        ValueDecoder.open(Spot("x", Kind.BASE64, value, declared), prior)

    private fun base64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
    private fun base64(text: String) = base64(text.toByteArray())

    @Test fun encodedValuesAreNamedAndOpened() {
        for (item in encoded) {
            assertEquals(item.value, item.kind, ValueDecoder.kindOf(item.value)?.label)
            val decoded = open(item.value)
            assertEquals(item.value, item.steps, shown(decoded.steps))
            assertTrue("${item.value}: ${inside(decoded.content)}", inside(decoded.content).startsWith(item.inside))
            assertFalse(decoded.cut)
        }
    }

    @Test fun ordinaryValuesAreLeftAlone() {
        for (value in ordinary) {
            assertNull(value, ValueDecoder.kindOf(value))
            assertTrue(value, ValueDecoder.inValue("x", value, isForm = true).isEmpty())
        }
    }

    /** The same numbers as on iOS give the same identifiers. */
    @Test fun randomIdentifiersAreLeftAlone() {
        var state = 2026L
        fun next(bound: Int): Int {
            state = (state * 6_364_136_223_846_793_005L + 1_442_695_040_888_963_407L) and Long.MAX_VALUE
            return ((state ushr 33) % bound).toInt()
        }
        val letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        val found = ArrayList<String>()
        repeat(20_000) {
            val length = 8 + next(60)
            val alphabet = if (next(2) == 0) 62 else 64
            val value = String(CharArray(length) { letters[next(alphabet)] })
            if (ValueDecoder.kindOf(value) != null) found.add(value)
        }
        assertEquals(emptyList<String>(), found)
    }

    // JWT.

    private fun token(header: String, payload: String, signature: String = "c2ln") =
        listOf(header, payload).joinToString(".") { Base64.getUrlEncoder().withoutPadding().encodeToString(it.toByteArray()) } + "." + signature

    private fun opened(value: String): Token = (open(value).content as Content.Jwt).token

    @Test fun aTokensDatesSayWhetherItIsValid() {
        val full = opened(token("""{"alg":"RS256"}""", """{"iat":1000,"nbf":2000,"exp":3000.5}"""))
        assertEquals(listOf(1000L, 2000L, 3000L), listOf(full.issued, full.notBefore, full.expires))
        assertEquals(Token.Validity.NOT_YET, full.validity(1500))
        assertEquals(Token.Validity.CURRENT, full.validity(2000))
        assertEquals(Token.Validity.EXPIRED, full.validity(3000))
        assertEquals(Token.Signature.UNCHECKED, full.signature)
        assertEquals(Token.Validity.UNLIMITED, opened(token("""{"alg":"RS256"}""", """{"sub":"demo"}""")).validity(1))
        // Not a number of seconds: no date is made up.
        val odd = opened(token("""{"alg":"RS256"}""", """{"exp":"3000","iat":1e30,"nbf":-5}"""))
        assertEquals(listOf(null, null, null), listOf(odd.issued, odd.notBefore, odd.expires))
    }

    @Test fun aTokenWithoutASignatureIsMarked() {
        assertEquals(Token.Signature.ALGORITHM_NONE, opened(token("""{"alg":"none"}""", "{}", "")).signature)
        assertEquals(Token.Signature.ALGORITHM_NONE, opened(token("""{"alg":"None"}""", "{}")).signature)
        assertEquals(Token.Signature.MISSING, opened(token("""{"alg":"HS256"}""", "{}", "")).signature)
        // No algorithm, or a payload that is not an object: not a JWT.
        assertNull(ValueDecoder.kindOf(token("""{"typ":"JWT"}""", """{"sub":"demo"}""")))
        assertNull(ValueDecoder.kindOf(token("""{"alg":"HS256"}""", """["demo"]""")))
    }

    // In a request.

    private val jwt = encoded[0].value
    private val blob = encoded[5].value

    @Test fun headersAndCookiesAreReadByTheirForm() {
        fun at(name: String, value: String) = ValueDecoder.inHeader(HttpField(name, value))
        assertEquals(listOf(Spot("Authorization", Kind.JWT, jwt)), at("Authorization", "Bearer $jwt"))
        assertEquals(listOf(Spot("X-Token", Kind.JWT, jwt)), at("X-Token", jwt))
        assertTrue(at("Authorization", "Bearer 3kTMd8fJ2nQpX7vL9wZb").isEmpty())
        // Basic says itself that it is Base64, however short.
        val basic = at("Authorization", "Basic ZGVtbzpkZW1v")
        assertEquals(listOf(Spot("Authorization", Kind.BASE64, "ZGVtbzpkZW1v", declared = true)), basic)
        assertEquals(Content.Text("demo:demo"), ValueDecoder.open(basic[0]).content)
        assertEquals(
            listOf(Spot("session", Kind.JWT, jwt), Spot("prefs", Kind.BASE64, blob)),
            at("Cookie", "theme=dark; session=$jwt; prefs=$blob; id=3kTMd8fJ2nQpX7vL9wZb"),
        )
        assertEquals(listOf(Spot("prefs", Kind.BASE64, blob)), at("Set-Cookie", "prefs=\"$blob\"; Path=/; HttpOnly"))
        assertEquals(
            listOf(Spot("state", Kind.BASE64, blob), Spot("id_token", Kind.JWT, jwt)),
            at("Location", "https://app.example/cb?state=${blob.replace("=", "%3D")}#id_token=$jwt"),
        )
        assertTrue(at(":path", "/?t=$jwt").isEmpty())
    }

    @Test fun theFieldsOfAnExchangeKeepTheirPlaces() {
        val exchange = TrafficSamples.exchange(
            "POST", "/v1?page=2&token=$jwt", request = listOf("X-Token" to jwt), response = listOf("X-Id" to "42"),
            parameters = listOf("name" to "demo", "data" to blob, "json" to """{"deep":[{"t":"$jwt"}]}"""),
        )
        val found = ValueDecoder.inExchange(exchange)
        assertEquals(listOf(0, 1), found.query.map { it.size })
        assertEquals(listOf(emptyList(), listOf("data"), listOf("json.deep[0].t")), found.parameters.map { spots -> spots.map { it.name } })
        assertEquals(listOf(0, 1), found.requestHeaders.map { it.size })
        assertEquals(listOf(0), found.responseHeaders.map { it.size })
    }

    @Test fun aPlusReadAsASpaceIsPutBack() {
        val plus = "0J/RgNC40LLQtdGCLCDRjdGC0L4g0L/RgNC+0LLQtdGA0LrQsA=="
        assertEquals(listOf(Spot("q", Kind.BASE64, plus)), ValueDecoder.inValue("q", plus.replace('+', ' '), isForm = true))
        assertTrue(ValueDecoder.inValue("q", plus.replace('+', ' ')).isEmpty())
    }

    @Test fun aBodyIsSearchedForItsStrings() {
        fun names(text: String, type: String?) = ValueDecoder.inBody(text.toByteArray(), type).map { "${it.name} ${it.kind.label}" }
        val json = """{"id":"3kTMd8fJ2nQpX7vL9wZb","auth":{"access_token":"$jwt"},"items":[1,{"blob":"${blob.replace("/", "\\/")}"}]}"""
        assertEquals(listOf("auth.access_token JWT", "items[1].blob Base64"), names(json, "application/json"))
        assertEquals(2, names(")]}',\n$json", null).size)
        // Cut half-way: what came before counts.
        assertEquals(listOf("auth.access_token JWT"), names(json.dropLast(30), "application/json"))
        assertEquals(listOf("token JWT"), names("a=1&token=$jwt", "application/x-www-form-urlencoded"))
        assertEquals(listOf(" JWT"), names(jwt + "\n", "text/plain"))
        assertEquals(listOf(" JWT"), names("\"$jwt\"", "application/json"))
        assertTrue(names(json, "image/png").isEmpty() && names("", null).isEmpty())
        assertTrue(ValueDecoder.inBody(byteArrayOf(-1, -2, 0, 1), null).isEmpty())
        assertEquals(ValueDecoder.SPOT_LIMIT, names(List(80) { "\"$jwt\"" }.joinToString(",", "[", "]"), null).size)
    }

    // Deeper.

    @Test fun valuesInsideAValueAreFoundWithThePathToThem() {
        val content = open(base64("""{"ctx":{"token":"$jwt"},"plain":"demo"}""")).content as Content.Json
        assertEquals(listOf(Spot("ctx.token", Kind.JWT, jwt)), content.spots)
        assertEquals("JWT", shown(ValueDecoder.open(content.spots[0], listOf(Step.Base64, Step.Field("ctx.token"))).steps))
    }

    @Test fun thereIsAnEndToTheSteps() {
        var value = "The quick brown fox jumps over the lazy dog"
        repeat(20) { value = base64(value) }
        assertEquals(ValueDecoder.MAX_STEPS, open(value).steps.size)
        val prior = List(ValueDecoder.MAX_STEPS - 1) { Step.Base64 }
        assertEquals(1, open(value, prior + Step.Field("a")).steps.size)
        assertTrue(open(jwt, prior + Step.Base64).steps.isEmpty())
        // At the last step nothing is offered any more.
        assertTrue((open(base64("""{"t":"$jwt"}"""), prior).content as Content.Json).spots.isEmpty())
    }

    private fun gzip(data: ByteArray): ByteArray =
        ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(data) } }.toByteArray()

    @Test fun aBombIsStopped() {
        val bomb = base64(gzip(ByteArray(50_000_000) { 'a'.code.toByte() }))
        assertTrue(bomb.length < 200_000)
        assertEquals(Kind.BASE64, ValueDecoder.kindOf(bomb))
        val decoded = open(bomb)
        assertTrue(decoded.cut)
        assertEquals(ValueDecoder.OUTPUT_LIMIT, (decoded.content as Content.Text).text.length)
        assertNull(ValueDecoder.kindOf("QUJD".repeat(ValueDecoder.INPUT_LIMIT / 4 + 1)))
    }

    @Test fun brokenDataNeverFails() {
        // Nested past any reader's stack.
        val deep = "[".repeat(200_000)
        assertTrue(ValueDecoder.inBody(deep.toByteArray(), "application/json").isEmpty())
        assertEquals(deep, inside(open(base64(deep), declared = true).content))
        // A gzip cut short gives what it had.
        val text = (0 until 400).joinToString("\n") { "line ${it * 7919} of the demo" }
        val half = open(base64(gzip(text.toByteArray()).copyOf(700)))
        assertTrue(half.cut && inside(half.content).startsWith("line 0 of the demo"))
        for (sample in encoded.take(12)) {
            for (length in sample.value.indices step 5) {
                open(sample.value.take(length), declared = true)
                ValueDecoder.kindOf(sample.value.drop(length))
            }
        }
    }

    @Test fun aPastedValueIsOpenedOnRequest() {
        assertEquals("JWT", shown(ValueDecoder.openPasted("Bearer $jwt\n")!!.steps))
        // Too short to be named by itself, but a person asked.
        assertEquals(Content.Text("test"), ValueDecoder.openPasted("dGVzdA==")?.content)
        assertEquals(Content.Json("{\n  \"a\": 1\n}", emptyList()), ValueDecoder.openPasted("""{"a":1}""")?.content)
        assertEquals(Content.Text("a b"), ValueDecoder.openPasted("a%20b")?.content)
        assertNull(ValueDecoder.openPasted("just some words here."))
        assertNull(ValueDecoder.openPasted("  "))
    }

    // Privacy.

    /**
     * The assistant sees a request through `TrafficSecrets`, which does not look inside encoded values: what the decoder
     * can show must not reach a card, not even as a name.
     */
    @Test fun whatIsInsideNeverReachesTheAssistant() {
        val hidden = base64("""{"secret_plan":"swordfish","mail":"demo@example.com"}""")
        val claims = token("""{"alg":"HS256","kid":"swordfish"}""", """{"mail":"demo@example.com","password":"swordfish"}""")
        val exchange = TrafficSamples.exchange(
            "GET", "/v1/me?state=$hidden", status = 500, request = listOf("Authorization" to "Bearer $claims", "Cookie" to "prefs=$hidden"),
            parameters = listOf("data" to hidden),
        )
        assertEquals(2, ValueDecoder.inExchange(exchange).requestHeaders.flatten().size)
        val flow = TrafficSamples.flow(exchange)
        val context = TrafficCards.Context(null, listOf(flow), { _, _ -> """{"blob":"$hidden"}""".toByteArray() }, recording = false)
        val facts = TrafficCards.request(flow, 0, context)!!
        val text = "${facts.title} ${facts.data} ${facts.deepData} ${facts.findings} ${facts.steps.map { it.call }} " +
            "${CardAction.entries.map { CardPrompts.user(facts, it) }} ${TrafficSecrets.inExchange(exchange)}"
        for (value in listOf("swordfish", "demo@example.com", "secret_plan", hidden, claims)) assertFalse(value, value in text)
    }
}

class JsonScanTest {
    @Test fun validJsonIsIndentedAsItIs() {
        assertEquals(
            """
            {
              "b": 1.50,
              "a": [],
              "c": {},
              "d": [
                true,
                null,
                "x\/\u00e9"
              ],
              "e": {
                "n": -1e5
              }
            }
            """.trimIndent(),
            JsonScan.read("""{"b":1.50,"a":[],"c":{},"d":[true,null,"x\/\u00e9"],"e":{"n":-1e5}}""", pretty = true).pretty,
        )
    }

    @Test fun whatIsNotJsonIsNotComplete() {
        for (text in listOf("", "{", "[1,]", "{\"a\"}", "{\"a\":}", "{a:1}", "[1 2]", "[01]", "[1.]", "[-]", "[tru]", "{\"a\":1}}", "[\"a]", "{\"a\":1,}", "[}", "nope")) {
            assertFalse(text, JsonScan.read(text).complete)
        }
        for (text in listOf("[]", " {\"a\" : 1 } ", "[0,-0.5,1E+9]", "\"x\"", "12", "null")) assertTrue(text, JsonScan.read(text).complete)
        assertFalse(JsonScan.read("[".repeat(65) + "]".repeat(65)).complete)
        assertTrue(JsonScan.read("[".repeat(64) + "]".repeat(64)).complete)
    }

    @Test fun stringsComeWithTheirPaths() {
        val found = ArrayList<String>()
        val scan = JsonScan.read("""{"a":"1\n\ud83d\ude00","l":[{"b":"2"},["3"]],"n":7}""") { value, path -> found.add("${path()}=$value") }
        assertEquals(listOf("a=1\n😀", "l[0].b=2", "l[1][0]=3"), found)
        assertEquals(mapOf("a" to JsonScan.Scalar("1\n😀", true), "n" to JsonScan.Scalar("7", false)), scan.top)
    }
}
