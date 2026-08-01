package fudan.minis.opticalfiletransfer.storage

import android.content.Context
import fudan.minis.opticalfiletransfer.protocol.FileEnvelope
import java.io.File

object ReceivedFileStore {
    private fun directory(context: Context): File =
        File(context.filesDir, "Received").apply { mkdirs() }

    fun save(context: Context, fileName: String, data: ByteArray): File {
        val safeName = FileEnvelope.safeFileName(fileName)
        val root = directory(context)
        var target = File(root, safeName)
        var index = 2
        val base = target.nameWithoutExtension
        val extension = target.extension.takeIf { it.isNotEmpty() }?.let { ".$it" } ?: ""
        while (target.exists()) {
            target = File(root, "$base ($index)$extension")
            index += 1
        }
        target.writeBytes(data)
        return target
    }

    fun count(context: Context): Int = directory(context).listFiles()?.count { it.isFile } ?: 0

    fun deleteAll(context: Context): Int {
        val files = directory(context).listFiles()?.filter { it.isFile }.orEmpty()
        files.forEach(File::delete)
        return files.size
    }
}
