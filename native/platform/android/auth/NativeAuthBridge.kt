package com.centurykoshi.lumareader

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Native auth bridge; no Google OAuth token/cookie, only encrypted Luma session. */
class NativeAuthBridge(private val activity: MainActivity, messenger: BinaryMessenger) {
    private val io = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "art.luma.reader/nativeAuth")
    // The callback lives only in memory. A process death ends the PKCE attempt.
    private var callback: String? = null
    private val store = SecureSession(activity)
    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "callbackReset" -> { callback = null; result.success(null) }
                "callbackTake" -> { val uri=callback; callback=null; result.success(uri) }
                "openBrowser" -> {
                    val value = call.argument<String>("url")
                    val uri = if (value == null) null else Uri.parse(value)
                    if (uri == null || value!!.length > 2048 || uri.scheme != "https" ||
                        uri.host != "bookwarmlight.vercel.app" || uri.userInfo != null ||
                        uri.port != -1 || uri.path != "/api/native-auth/authorize" ||
                        uri.fragment != null || uri.query.isNullOrBlank()) {
                        result.error("AUTH_DESTINATION","Rejected browser destination.",null)
                    } else {
                        try {
                            activity.startActivity(Intent(Intent.ACTION_VIEW,uri).addCategory(Intent.CATEGORY_BROWSABLE))
                            result.success(null)
                        } catch (_: Exception) { result.error("AUTH_BROWSER","Default browser unavailable.",null) }
                    }
                }
                "vaultRead","vaultWrite","vaultClear" -> {
                    io.execute {
                        try {
                            val value: Any? = when(call.method) {
                                "vaultRead" -> store.read()
                                "vaultWrite" -> { store.write(call.argument<String>("value") ?: throw IllegalArgumentException()); null }
                                else -> { store.clear(); null }
                            }
                            activity.runOnUiThread { result.success(value) }
                        } catch (_: Exception) {
                            // No token, path, provider data or crypto diagnostic leaks.
                            activity.runOnUiThread { result.error("AUTH_VAULT","Android secure storage unavailable.",null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
    fun onIntent(intent: Intent?) {
        val uri=intent?.data ?: return
        if (intent.action == Intent.ACTION_VIEW && uri.scheme=="com.centurykoshi.lumareader"
            && uri.authority==null && uri.path=="/oauth/callback" && uri.fragment==null
            && uri.toString().length<=2048) callback=uri.toString()
    }
    fun close() { callback=null; channel.setMethodCallHandler(null); io.shutdown() }
}
private class SecureSession(context: Context) {
    private val file=AtomicFile(File(context.noBackupFilesDir,"luma-native-session.v1"))
    private val alias="luma-native-auth-aes-v1"
    private fun keys()=KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun key(create:Boolean):SecretKey? {
        val ks=keys()
        val found=ks.getKey(alias,null)
        if(found is SecretKey)return found
        if(!create)return null
        val g=KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore")
        g.init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setKeySize(256).build())
        return g.generateKey()
    }
    fun read():String? {
        if(!file.baseFile.exists())return null
        if(file.baseFile.length()>2080)throw IllegalArgumentException()
        val data=file.readFully()
        if(data.size !in 29..2080 || data[0]!=1.toByte())throw IllegalArgumentException()
        val secret=key(false)?:throw SecurityException()
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,secret,GCMParameterSpec(128,data.copyOfRange(1,13)))
        val plain=cipher.doFinal(data,13,data.size-13)
        return try {
            if(plain.size !in 1..2048)throw IllegalArgumentException()
            plain.toString(Charsets.UTF_8)
        } finally { plain.fill(0) }
    }
    fun write(value:String) {
        val bytes=value.toByteArray(Charsets.UTF_8)
        try {
            if(bytes.size !in 1..2048)throw IllegalArgumentException()
            val cipher=Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE,key(true))
            val iv=cipher.iv
            if(iv.size!=12)throw SecurityException()
            val encrypted=cipher.doFinal(bytes)
            val stream=file.startWrite()
            try {
                stream.write(byteArrayOf(1))
                stream.write(iv);stream.write(encrypted)
                file.finishWrite(stream)
            } catch(e:Exception) {file.failWrite(stream);throw e}
        } finally {bytes.fill(0)}
    }
    fun clear() {
        // Removing the Keystore key makes even a retained encrypted file unusable.
        val ks=keys()
        if(ks.containsAlias(alias))ks.deleteEntry(alias)
        file.delete()
    }
}
