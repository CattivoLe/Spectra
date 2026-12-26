package cattivole.spectra.platform

import cattivole.spectra.core.TextStore
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/**
 * Texts as files of [directory], the key being the file's name. A write either replaces the file whole or leaves the
 * old one. Both calls throw when the disk refuses.
 */
class FileTextStore(private val directory: File) : TextStore {
    override fun read(key: String): String? = File(directory, key).takeIf { it.exists() }?.readText()

    override fun write(key: String, value: String) {
        val fresh = File(directory, "$key.tmp")
        FileOutputStream(fresh).use {
            it.write(value.encodeToByteArray())
            it.fd.sync()
        }
        if (!fresh.renameTo(File(directory, key))) throw IOException("Could not replace $key")
    }

    /** Erases the files whose names start and end so. */
    fun erase(start: String, end: String) {
        directory.listFiles { file -> file.isFile && file.name.startsWith(start) && file.name.endsWith(end) }?.forEach { it.delete() }
    }
}
