package cattivole.spectra

import cattivole.spectra.core.LanIdentity
import cattivole.spectra.platform.Halt
import cattivole.spectra.platform.endsHeaders
import cattivole.spectra.platform.endsHttp
import cattivole.spectra.platform.exchange
import cattivole.spectra.platform.StayScan
import cattivole.spectra.platform.halting
import cattivole.spectra.platform.readFrame
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/** Answers read from a real socket on this machine, from devices that do not close the connection. */
class ExchangeTest {
    private val rtsp = "RTSP/1.0 200 OK\r\nCSeq: 1\r\nServer: Example\r\nPublic: OPTIONS, DESCRIBE\r\n\r\n"
    private val page = "HTTP/1.1 200 OK\r\nServer: Example\r\n%s\r\n<html><title>Example Camera</title></html>"

    /** Takes one connection, reads the question, lets [answer] speak and then keeps the connection open while [work] goes on. */
    private fun <T> withDevice(answer: (Socket) -> Unit, work: (Socket) -> T): T =
        ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { server ->
            val over = CountDownLatch(1)
            val device = thread {
                server.accept().use { socket ->
                    socket.getInputStream().read(ByteArray(1024))
                    runCatching { answer(socket) }
                    over.await(10, TimeUnit.SECONDS)
                }
            }
            try {
                Socket(server.inetAddress, server.localPort).use(work)
            } finally {
                over.countDown()
                device.join()
            }
        }

    private fun say(text: String): (Socket) -> Unit = { it.getOutputStream().run { write(text.toByteArray()); flush() } }

    private fun <T> timed(work: () -> T): Pair<T, Long> {
        val start = System.nanoTime()
        return work() to (System.nanoTime() - start) / 1_000_000
    }

    /** The camera's answer is whole at its empty line: nobody waits for more. */
    @Test
    fun rtspFromACameraThatKeepsTheConnection() {
        val (reply, took) = timed { withDevice(say(rtsp)) { exchange(it, LanIdentity.rtspOptions(), 5000, 4096, ::endsHeaders) } }
        assertEquals("OPTIONS, DESCRIBE", LanIdentity.parseRtsp(reply!!)!!.methods)
        assertTrue("$took", took < 4000)
    }

    /** Without the end of the headers silence ends it, and what has come counts. */
    @Test
    fun rtspThatIsCutShort() {
        val reply = withDevice(say(rtsp.dropLast(2))) { exchange(it, LanIdentity.rtspOptions(), 300, 4096, ::endsHeaders) }
        assertEquals("Example", LanIdentity.parseRtsp(reply!!)!!.server)
    }

    @Test
    fun pageFromADeviceThatKeepsTheConnection() {
        val question = LanIdentity.httpRequest("192.0.2.20", "GET")
        val reply = withDevice(say(page.format(""))) { exchange(it, question, 300, 65_536, ::endsHttp) }
        assertEquals("Example Camera", LanIdentity.parseHttp(reply!!)!!.title)
        // One that says how long it is has no need of the wait.
        val body = page.substringAfter("%s\r\n").length
        val (said, took) = timed { withDevice(say(page.format("Content-Length: $body\r\n"))) { exchange(it, question, 5000, 65_536, ::endsHttp) } }
        assertEquals("Example Camera", LanIdentity.parseHttp(said!!)!!.title)
        assertTrue("$took", took < 4000)
    }

    /** An answer to `HEAD` has no body, whatever length it names: nobody waits for one. */
    @Test
    fun headersAloneAreAWholeAnswer() {
        val answer = "HTTP/1.1 200 OK\r\nServer: Example\r\nContent-Length: 500\r\n\r\n"
        val (reply, took) = timed { withDevice(say(answer)) { exchange(it, LanIdentity.httpRequest("192.0.2.20", "HEAD"), 5000, 4096, ::endsHeaders) } }
        assertEquals("Example", LanIdentity.parseHttp(reply!!)!!.server)
        assertTrue("$took", took < 4000)
    }

    @Test
    fun aDrippingAnswerIsCutOff() {
        val drip: (Socket) -> Unit = { socket ->
            repeat(100) {
                socket.getOutputStream().run { write('a'.code); flush() }
                Thread.sleep(50)
            }
        }
        val (reply, took) = timed { withDevice(drip) { socket -> timed { exchange(socket, ByteArray(1), 300, 65_536) } } }.first
        assertTrue(reply!!.isNotEmpty() && reply.size < 60)
        assertTrue("$took", took in 850..3000)
    }

    /** A slow camera has its time, and the whole of it is the limit, however the answer comes. */
    @Test
    fun aSlowAnswerWithinItsTime() {
        assertEquals(4000, StayScan.RTSP_PATIENCE)
        val late: (Socket) -> Unit = { Thread.sleep(600); say(rtsp)(it) }
        val reply = withDevice(late) { exchange(it, LanIdentity.rtspOptions(), 4000, 4096, ::endsHeaders, 4000) }
        assertEquals("Example", LanIdentity.parseRtsp(reply!!)!!.server)
        val drip: (Socket) -> Unit = { socket ->
            repeat(100) {
                socket.getOutputStream().run { write('a'.code); flush() }
                Thread.sleep(50)
            }
        }
        val (_, took) = withDevice(drip) { socket -> timed { exchange(socket, ByteArray(1), 500, 4096, ::endsHeaders, 500) } }
        assertTrue("$took", took in 450..1400)
    }

    /** Whatever a device does to the connection, it ends the exchange and nothing else. */
    @Test
    fun aClosedOrSilentConnectionIsNoFailure() {
        assertNull(withDevice({ }) { it.close(); exchange(it, ByteArray(1), 200, 4096) })
        assertNull(withDevice({ }) { it.shutdownOutput(); exchange(it, ByteArray(1), 200, 4096) })
        assertNull(withDevice({ }) { it.close(); readFrame(it, 200) })
    }

    /** SMB in the usual scan: a device that has opened its port and says nothing must not hold the scan. */
    @Test
    fun aSilentSmbPortIsLeft() {
        fun read(answer: (Socket) -> Unit) = withDevice(answer) { socket ->
            socket.getOutputStream().write(1)
            timed { readFrame(socket, 300) }
        }
        fun bytes(vararg all: Int): (Socket) -> Unit = { it.getOutputStream().run { write(all.map(Int::toByte).toByteArray()); flush() } }
        for (part in listOf<(Socket) -> Unit>({ }, bytes(0, 0), bytes(0, 0, 0, 5, 1, 2))) {
            val (frame, took) = read(part)
            assertNull(frame)
            assertTrue("$took", took in 250..2000)
        }
        // One that drips is cut off, too.
        val (dripped, took) = read { socket ->
            bytes(0, 0, 0, 200)(socket)
            repeat(100) {
                bytes(1)(socket)
                Thread.sleep(50)
            }
        }
        assertNull(dripped)
        assertTrue("$took", took in 850..3000)
        assertArrayEquals(byteArrayOf(0, 0, 0, 2, 7, 8), read(bytes(0, 0, 0, 2, 7, 8)).first)
        assertNull(read(bytes(0, 0, 0, 0)).first)
        // It hangs up in the middle.
        assertNull(read { bytes(0, 0, 0, 5, 1)(it); it.close() }.first)
    }

    @Test
    fun silenceIsNoAnswer() {
        assertNull(withDevice({ }) { exchange(it, ByteArray(1), 200, 4096) })
    }

    @Test
    fun noMoreIsReadThanAllowed() {
        val reply = withDevice(say("a".repeat(5000))) { exchange(it, ByteArray(1), 300, 1024) }
        assertArrayEquals("a".repeat(1024).toByteArray(), reply!!.copyOf(1024))
        assertTrue(reply.size <= 2048)
    }

    @Test
    fun theEndOfAnHttpAnswer() {
        fun ends(text: String) = endsHttp(text.toByteArray())
        assertTrue(ends("HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nabc"))
        assertFalse(ends("HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nab"))
        assertFalse(ends("HTTP/1.1 200 OK\r\nContent-Length: 3\r\n"))
        assertTrue(ends("HTTP/1.1 200 OK\r\ntransfer-encoding: chunked\r\n\r\n1\r\na\r\n0\r\n\r\n"))
        assertFalse(ends("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\na\r\n"))
        assertFalse(ends("HTTP/1.1 200 OK\r\n\r\nabc"))
    }

    /** The socket may be closed between any two calls: what they throw then must not bring the app down. */
    @Test
    fun whatAClosedSocketThrowsAfterStopIsNoFailure() {
        val failures = AtomicInteger()
        val thrown = AtomicInteger()
        runBlocking {
            val begun = CountDownLatch(1)
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + CoroutineExceptionHandler { _, _ -> failures.incrementAndGet() })
            val job = scope.launch {
                halting { halt ->
                    val socket = DatagramSocket()
                    halt.watch(socket)
                    begun.countDown()
                    while (!socket.isClosed) Thread.sleep(5)
                    try {
                        socket.soTimeout = 100
                    } catch (e: SocketException) {
                        thrown.incrementAndGet()
                        throw e
                    }
                }
            }
            assertTrue(begun.await(5, TimeUnit.SECONDS))
            job.cancelAndJoin()
            assertTrue(job.isCancelled)
        }
        assertEquals(1 to 0, thrown.get() to failures.get())
        // Without a stop it is a failure like any other.
        assertThrows(SocketException::class.java) { runBlocking { halting { throw SocketException("example") } } }
    }

    /** After "stop" the exchange that is on ends at once, and no other begins. */
    @Test
    fun stopClosesTheSocketAndLetsNoOtherOpen() {
        ServerSocket(0, 5, InetAddress.getLoopbackAddress()).use { server ->
            val begun = CountDownLatch(1)
            val questions = AtomicInteger()
            val device = thread {
                runCatching {
                    while (true) {
                        val socket = server.accept()
                        if (socket.getInputStream().read(ByteArray(64)) > 0) questions.incrementAndGet()
                        begun.countDown()
                    }
                }
            }
            fun ask(halt: Halt) {
                val socket = Socket()
                if (!halt.watch(socket)) return
                socket.use {
                    it.connect(server.localSocketAddress)
                    exchange(it, ByteArray(1), 10_000, 4096)
                }
            }
            val (_, took) = timed {
                runBlocking {
                    val job = launch(Dispatchers.Default) { halting { halt -> repeat(3) { ask(halt) } } }
                    assertTrue(begun.await(5, TimeUnit.SECONDS))
                    job.cancelAndJoin()
                }
            }
            assertTrue("$took", took < 8000)
            assertEquals(1, questions.get())
            server.close()
            device.join()
        }
    }
}
