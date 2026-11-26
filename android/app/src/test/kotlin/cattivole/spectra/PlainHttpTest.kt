package cattivole.spectra

import cattivole.spectra.core.HttpField
import cattivole.spectra.core.PlainHttpCall
import cattivole.spectra.core.RepeatRequest
import cattivole.spectra.platform.RequestRepeater
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.util.zip.GZIPOutputStream
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlainHttpTest {
    private fun request(method: String, url: String, headers: List<HttpField> = emptyList(), body: String? = null) =
        RepeatRequest(method, url, headers, body?.toByteArray())

    private fun wire(call: PlainHttpCall) = String(call.wire, Charsets.ISO_8859_1)

    @Test
    fun onlyPlainHttpAddressesAreTaken() {
        assertNull(PlainHttpCall.of(request("GET", "https://example.com/")))
        assertNull(PlainHttpCall.of(request("GET", "ftp://example.com/")))
        assertNull(PlainHttpCall.of(request("GET", "not a url")))
        assertNull(PlainHttpCall.of(request("GET", "http:///nohost")))
        assertNotNull(PlainHttpCall.of(request("GET", "HTTP://example.com")))
    }

    @Test
    fun theRequestIsWrittenAsSentByABrowser() {
        val call = PlainHttpCall.of(
            request(
                "GET", "http://192.168.1.20:8080/cgi/status?id=7&name=a%20b",
                listOf(HttpField("Accept", "*/*"), HttpField("Host", "other"), HttpField("Connection", "keep-alive"), HttpField("Cookie", "a=1")),
            ),
        )!!
        assertEquals("192.168.1.20", call.host)
        assertEquals(8080, call.port)
        assertEquals(
            "GET /cgi/status?id=7&name=a%20b HTTP/1.1\r\nHost: 192.168.1.20:8080\r\nAccept: */*\r\nCookie: a=1\r\nConnection: close\r\n\r\n",
            wire(call),
        )
        // No path is "/", port 80 is not named, and an IPv6 address keeps its brackets in Host only.
        assertTrue(wire(PlainHttpCall.of(request("HEAD", "http://example.com"))!!).startsWith("HEAD / HTTP/1.1\r\nHost: example.com\r\n"))
        val six = PlainHttpCall.of(request("GET", "http://[fe80::1]:81/x"))!!
        assertEquals("fe80::1", six.host)
        assertTrue(wire(six).contains("Host: [fe80::1]:81\r\n"))
    }

    @Test
    fun aBodyGoesWithItsLength() {
        val post = wire(PlainHttpCall.of(request("POST", "http://h/login", listOf(HttpField("Content-Length", "999")), "user=a&pass=b"))!!)
        assertTrue(post.contains("\r\nContent-Length: 13\r\n"))
        assertFalse(post.contains("999"))
        assertTrue(post.endsWith("\r\n\r\nuser=a&pass=b"))
        // A POST without a body says so; a GET never carries one.
        assertTrue(wire(PlainHttpCall.of(request("POST", "http://h/ping"))!!).contains("\r\nContent-Length: 0\r\n"))
        val get = wire(PlainHttpCall.of(request("GET", "http://h/", body = "ignored"))!!)
        assertFalse(get.contains("Content-Length"))
        assertTrue(get.endsWith("\r\n\r\n"))
    }

    @Test
    fun aHeaderValueCannotStartANewLine() {
        val text = wire(PlainHttpCall.of(request("GET", "http://h/", listOf(HttpField("X-Note", "a\r\nInjected: yes"))))!!)
        assertTrue(text.contains("X-Note: a Injected: yes\r\n"))
        assertFalse(text.contains("\r\nInjected:"))
    }

    @Test
    fun anAnswerWithALengthEndsWithoutTheServerClosing() {
        val call = PlainHttpCall.of(request("GET", "http://h/"))!!
        call.feed("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Le".toByteArray())
        assertFalse(call.done)
        call.feed("ngth: 5\r\n\r\nhel".toByteArray())
        assertFalse(call.done)
        call.feed("lo".toByteArray())
        assertTrue(call.done)
        val result = call.result(12)!!
        assertEquals(200, result.status)
        assertEquals("OK", result.statusText)
        assertEquals("hello", String(result.body))
        assertEquals("text/plain", result.headers.first { it.name == "Content-Type" }.value)
        assertFalse(result.cut)
        assertEquals(12L, result.durationMs)
    }

    @Test
    fun chunksAndGzipAreUndone() {
        val packed = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write("{\"ok\":true}".toByteArray()) } }.toByteArray()
        val half = packed.size / 2
        val answer = ByteArrayOutputStream().apply {
            write("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Encoding: gzip\r\n\r\n".toByteArray())
            write("${half.toString(16)}\r\n".toByteArray()); write(packed, 0, half); write("\r\n".toByteArray())
            write("${(packed.size - half).toString(16)}\r\n".toByteArray()); write(packed, half, packed.size - half); write("\r\n".toByteArray())
            write("0\r\n\r\n".toByteArray())
        }.toByteArray()
        val call = PlainHttpCall.of(request("GET", "http://h/"))!!
        call.feed(answer)
        assertTrue(call.done)
        assertEquals("{\"ok\":true}", String(call.result(1)!!.body))
    }

    @Test
    fun anAnswerWithoutALengthEndsWhenTheServerCloses() {
        val call = PlainHttpCall.of(request("GET", "http://h/"))!!
        call.feed("HTTP/1.0 404 Not Found\r\n\r\ngone".toByteArray())
        assertFalse(call.done)
        assertNull(call.result(1))
        call.closed()
        assertTrue(call.done)
        assertEquals(404, call.result(1)!!.status)
        assertEquals("gone", String(call.result(1)!!.body))
    }

    @Test
    fun headAndRedirectsHaveNoBodyToWaitFor() {
        val head = PlainHttpCall.of(request("HEAD", "http://h/"))!!
        head.feed("HTTP/1.1 200 OK\r\nContent-Length: 4096\r\n\r\n".toByteArray())
        assertTrue(head.done)
        val moved = PlainHttpCall.of(request("GET", "http://h/"))!!
        moved.feed("HTTP/1.1 301 Moved Permanently\r\nLocation: https://h/\r\nContent-Length: 0\r\n\r\n".toByteArray())
        assertTrue(moved.done)
        assertEquals("https://h/", moved.result(1)!!.headers.first { it.name == "Location" }.value)
    }

    @Test
    fun aBrokenOffAnswerIsNoAnswer() {
        val call = PlainHttpCall.of(request("GET", "http://h/"))!!
        call.feed("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nshort".toByteArray())
        call.closed()
        assertNull(call.result(1))
        val silent = PlainHttpCall.of(request("GET", "http://h/"))!!
        silent.closed()
        assertNull(silent.result(1))
    }

    @Test
    fun anEndlessAnswerIsCutAtTheCap() {
        val call = PlainHttpCall.of(request("GET", "http://camera/stream"))!!
        call.feed("HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace\r\n\r\n".toByteArray())
        val block = ByteArray(256 * 1024) { 7 }
        var blocks = 0
        while (!call.over && blocks < 100) {
            call.feed(block)
            blocks++
        }
        assertTrue(call.over)
        assertTrue(blocks < 100)
        call.closed()
        val result = call.result(1)!!
        assertEquals(200, result.status)
        assertTrue(result.cut)
    }

    /** The whole way: a socket server on this machine, and the repeater that Android would refuse `http://` to. */
    @Test
    fun theRepeaterSendsPlainHttpThroughItsOwnSocket() {
        val server = ServerSocket(0, 1, InetAddress.getLoopbackAddress())
        var seen = ""
        val serving = thread {
            server.accept().use { socket ->
                val input = socket.getInputStream()
                val got = ByteArrayOutputStream()
                val buffer = ByteArray(4096)
                while (!String(got.toByteArray(), Charsets.ISO_8859_1).endsWith("\r\n\r\nping")) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    got.write(buffer, 0, count)
                }
                seen = String(got.toByteArray(), Charsets.ISO_8859_1)
                socket.getOutputStream().apply {
                    write("HTTP/1.1 201 Created\r\nContent-Length: 4\r\nX-Served: yes\r\n\r\npong".toByteArray())
                    flush()
                }
                // The connection is left open on purpose: the length alone must end the answer.
                Thread.sleep(300)
            }
        }
        val result = server.use {
            RequestRepeater.send(request("POST", "http://127.0.0.1:${server.localPort}/echo?x=1", listOf(HttpField("X-Test", "1")), "ping"))
        }
        serving.join(5_000)
        assertNull(result.error)
        assertEquals(201, result.status)
        assertEquals("pong", String(result.body))
        assertEquals("yes", result.headers.first { it.name == "X-Served" }.value)
        assertTrue(seen.startsWith("POST /echo?x=1 HTTP/1.1\r\nHost: 127.0.0.1:${server.localPort}\r\nX-Test: 1\r\nContent-Length: 4\r\nConnection: close\r\n\r\nping"))
    }

    @Test
    fun aServerThatHangsUpGivesAnErrorNotAnAnswer() {
        val server = ServerSocket(0, 1, InetAddress.getLoopbackAddress())
        val serving = thread { runCatching { server.accept().close() } }
        val result = server.use { RequestRepeater.send(request("GET", "http://127.0.0.1:${server.localPort}/")) }
        serving.join(5_000)
        assertNull(result.status)
        assertNotNull(result.error)
    }
}
