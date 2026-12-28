package cattivole.spectra

import cattivole.spectra.core.FirmwareUpdate
import cattivole.spectra.core.FirmwareUpload
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FirmwareUploadTest {
    private val image = ByteArray(250) { if (it == 0) FirmwareUpdate.MAGIC else it.toByte() }
    private val ready = FirmwareUpdate.Status(FirmwareUpdate.Status.Phase.READY, 0, FirmwareUpdate.Status.Failure.NONE)

    private fun offset(packet: ByteArray) = (1..4).sumOf { (packet[it].toInt() and 0xFF) shl (8 * (it - 1)) }

    /** Sends everything that is left, one write after another, and gives the image back. */
    private fun rest(upload: FirmwareUpload, first: ByteArray?): ByteArray {
        val sent = mutableListOf<Byte>()
        var packet = first
        while (packet != null && packet[0] == 0x02.toByte()) {
            assertEquals(sent.size, offset(packet))
            sent += packet.drop(5)
            packet = upload.onWriteCompleted()
        }
        assertArrayEquals(FirmwareUpdate.Command.Finish.data, packet)
        assertEquals(FirmwareUpload.Phase.WaitDone, upload.phase)
        return sent.toByteArray()
    }

    @Test
    fun readyAfterTheWriteIsConfirmed() {
        val upload = FirmwareUpload(image, 100)
        upload.begin()
        assertNull(upload.onWriteCompleted())
        assertArrayEquals(image, rest(upload, upload.handle(ready)))
    }

    /** The sensor may be quicker than Android: the second chunk must not overtake the first. */
    @Test
    fun readyBeforeTheWriteIsConfirmed() {
        val upload = FirmwareUpload(image, 100)
        upload.begin()
        assertNull(upload.handle(ready))
        assertArrayEquals(image, rest(upload, upload.onWriteCompleted()))
    }

    @Test
    fun aBusySensorIsAskedAgain() {
        val busy = FirmwareUpdate.Status(FirmwareUpdate.Status.Phase.FAILED, 0, FirmwareUpdate.Status.Failure.BUSY)
        val upload = FirmwareUpload(image, 100)
        upload.begin()
        upload.onWriteCompleted()
        assertTrue(upload.isRefusedAsBusy(busy))
        upload.begin()
        assertNull(upload.handle(ready))
        assertArrayEquals(image, rest(upload, upload.onWriteCompleted()))
        assertFalse(upload.isRefusedAsBusy(busy))
    }
}
