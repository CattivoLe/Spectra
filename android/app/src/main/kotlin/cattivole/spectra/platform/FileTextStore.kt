package cattivole.spectra.platform

import cattivole.spectra.core.TextStore
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Texts as files of [directory], the key being the file's name. A write either replaces the file whole or leaves the
 * old one. Both calls throw when the disk refuses.
 */
class FileTextStore(private val directory: File) : TextStore {
    override fun read(key: String): String? = File(directory, key).takeIf { it.exists() }?.readText()

    override fun write(key: String, value: String) {
        val fresh = File(directory, "$key.tmp")
        try {
            FileOutputStream(fresh).use {
                it.write(value.encodeToByteArray())
                it.fd.sync()
            }
            if (!fresh.renameTo(File(directory, key))) throw IOException("Could not replace $key")
        } catch (e: IOException) {
            fresh.delete()
            throw e
        }
    }

    private fun files(start: String, end: String): List<File> =
        directory.listFiles { file -> file.isFile && file.name.startsWith(start) && file.name.endsWith(end) }.orEmpty().toList()

    /** Whether there are files whose names start and end so. */
    fun has(start: String, end: String): Boolean = files(start, end).isNotEmpty()

    /** Erases the files whose names start and end so. */
    fun erase(start: String, end: String) = files(start, end).forEach { it.delete() }

    companion object {
        /**
         * The one thread the checkups' file is read and written on, for the whole process. A screen that is opened anew
         * makes a new store while the old one may still be writing: it reads after that, and they never write at once.
         */
        val disk: ExecutorService = Executors.newSingleThreadExecutor { Thread(it, "spectra-checkups") }
    }
}
