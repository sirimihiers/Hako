package dev.hako.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.DataInputStream
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class SourceSessionStore(context: Context) {
  private val file = AtomicFile(File(context.noBackupFilesDir, "source_sessions.v1"))
  private val alias = "${context.packageName}.source_sessions.v1"

  fun handle(call: MethodCall, result: MethodChannel.Result) {
    try {
      when (call.method) {
        "read" -> result.success(read())
        "write" -> {
          val value = requireNotNull(call.arguments as? String).toByteArray(Charsets.UTF_8)
          require(value.isNotEmpty() && value.size <= MAX_RECORD_SIZE)
          write(value)
          result.success(null)
        }
        else -> result.notImplemented()
      }
    } catch (_: Exception) {
      result.error("SESSION_STORAGE_UNAVAILABLE", null, null)
    }
  }

  private fun read(): String? {
    val encrypted = try {
      readEncrypted()
    } catch (failure: FileNotFoundException) {
      if (file.baseFile.exists()) throw failure
      return null
    }
    val cipher = Cipher.getInstance(TRANSFORMATION)
    val key = requireNotNull(keyStore().getKey(alias, null) as? SecretKey)
    cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_SIZE * 8, encrypted, 0, IV_SIZE))
    return cipher.doFinal(encrypted, IV_SIZE, encrypted.size - IV_SIZE).toString(Charsets.UTF_8)
  }

  private fun write(value: ByteArray) {
    val key = keyStore().getKey(alias, null) as? SecretKey ?: createKey()
    val cipher = Cipher.getInstance(TRANSFORMATION)
    // For encryption the Keystore generates the IV to prevent accidental reuse.
    cipher.init(Cipher.ENCRYPT_MODE, key)
    check(cipher.iv.size == IV_SIZE)
    val encrypted = cipher.iv + cipher.doFinal(value)
    val output = file.startWrite()
    try {
      output.write(encrypted)
      output.fd.sync()
      file.finishWrite(output)
    } catch (failure: Exception) {
      file.failWrite(output)
      throw failure
    }
    // AtomicFile reports some filesystem failures only through the system log.
    check(readEncrypted().contentEquals(encrypted))
  }

  private fun readEncrypted(): ByteArray = file.openRead().use { input ->
    val size = input.channel.size()
    require(size in (IV_SIZE + TAG_SIZE + 1).toLong()..(MAX_RECORD_SIZE + IV_SIZE + TAG_SIZE).toLong())
    ByteArray(size.toInt()).also { DataInputStream(input).readFully(it) }
  }

  private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

  private fun createKey(): SecretKey {
    val spec = KeyGenParameterSpec.Builder(
      alias,
      KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
    )
      .setKeySize(256)
      .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
      .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
      .build()
    val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
    generator.init(spec)
    return generator.generateKey()
  }

  private companion object {
    const val TRANSFORMATION = "AES/GCM/NoPadding"
    const val IV_SIZE = 12
    const val TAG_SIZE = 16
    const val MAX_RECORD_SIZE = 65_536
  }
}
