package com.alainpharmacy.mobile_order_picking

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.URI
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.ZipFile
import javax.net.ssl.HttpsURLConnection

private const val PREFS = "android-update-install"
private const val MAX_BYTES = 209715200L
private const val BUFFER = 128 * 1024
private class UpdateFailure(val reason: String) : IOException()

private data class Release(val code: Long, val size: Long, val digest: String, val signer: String) {
    companion object {
        fun from(call: MethodCall): Release {
            val code = call.argument<Number>("code")?.toLong() ?: 0
            val bytes = call.argument<Number>("size")?.toLong() ?: 0
            val digest = call.argument<String>("digest") ?: ""
            val signer = call.argument<String>("signer") ?: ""
            val hash = Regex("[0-9a-f]{64}")
            if (code !in 1..2100000000 || bytes !in 1..MAX_BYTES ||
                !hash.matches(digest) || !hash.matches(signer)) throw UpdateFailure("release")
            return Release(code, bytes, digest, signer)
        }
    }
}

internal class AndroidAppUpdater(private val activity: MainActivity, messenger: BinaryMessenger) {
    private val context = activity.applicationContext
    private val pm = context.packageManager
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val channel = MethodChannel(messenger, "store_picking/android_updates")
    private val executor = Executors.newSingleThreadExecutor()
    private val busy = AtomicBoolean(false)
    private val cancelled = AtomicBoolean(false)
    @Volatile private var connection: HttpsURLConnection? = null
    @Volatile private var transferred = 0L
    private var foreground = false
    private val directory get() = File(context.noBackupFilesDir, "apk-updates")

    init {
        channel.setMethodCallHandler(::handle)
        UpdateInstallReceiver.onPending = { launchConfirmation() }
        executor.execute {
            directory.listFiles()?.filter {
                it.name.matches(Regex("[0-9a-f]{64}\\.apk")) &&
                    it.lastModified() < System.currentTimeMillis() - 2 * 86_400_000L
            }?.forEach { it.delete() }
        }
    }

    fun resume() {
        foreground = true
        launchConfirmation()
    }

    fun pause() { foreground = false }

    fun close() {
        foreground = false
        UpdateInstallReceiver.onPending = null
        cancelled.set(true)
        channel.setMethodCallHandler(null)
        executor.shutdown()
    }

    private fun launchConfirmation() {
        if (!foreground || activity.isFinishing) return
        val intent = UpdateInstallReceiver.pending ?: return
        UpdateInstallReceiver.pending = null
        try {
            activity.startActivity(intent)
        } catch (_: RuntimeException) {
            prefs.edit().putString("state", "install_failed").apply()
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "device" -> {
                    val info = pm.getPackageInfo(context.packageName, 0)
                    val code = version(info)
                    val target = prefs.getLong("target", 0)
                    if (target > 0 && code >= target) {
                        prefs.edit().remove("session").remove("target").putString("state", "installed").apply()
                        prefs.getString("digest", null)?.takeIf { it.matches(Regex("[0-9a-f]{64}")) }
                            ?.let { digest -> executor.execute { File(directory, "$digest.apk").delete() } }
                    }
                    result.success(mapOf("id" to context.packageName, "code" to code,
                        "name" to (info.versionName ?: code.toString()), "sdk" to Build.VERSION.SDK_INT,
                        "abis" to Build.SUPPORTED_ABIS.toList()))
                }
                "progress" -> result.success(transferred)
                "installState" -> result.success(prefs.getString("state", "idle"))
                "canInstall" -> result.success(Build.VERSION.SDK_INT < 26 || pm.canRequestPackageInstalls())
                "permission" -> {
                    if (Build.VERSION.SDK_INT >= 26) {
                        activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:${context.packageName}")))
                    }
                    result.success(null)
                }
                "cancel" -> {
                    cancelled.set(true)
                    // Disconnect may block on some Android transports.
                    val active = connection
                    if (active != null) Thread { runCatching { active.disconnect() } }.start()
                    result.success(null)
                }
                "download", "install" -> {
                    val release = Release.from(call)
                    if (!busy.compareAndSet(false, true)) throw UpdateFailure("busy")
                    cancelled.set(false)
                    executor.execute {
                        try {
                            if (call.method == "download") {
                                download(release, call.argument<String>("url") ?: "",
                                    call.argument<String>("storageOrigin") ?: "")
                            } else {
                                install(release)
                            }
                            activity.runOnUiThread { result.success(null) }
                        } catch (error: Exception) {
                            val reason = if (cancelled.get()) "cancelled"
                                else if (error is UpdateFailure) error.reason
                                else if (directory.usableSpace < 2 * BUFFER) "space"
                                else if (call.method == "download") "network" else "install_failed"
                            activity.runOnUiThread { result.error(reason, null, null) }
                        } finally {
                            busy.set(false)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error(if (error is UpdateFailure) error.reason else "unavailable", null, null)
        }
    }

    private fun download(release: Release, url: String, origin: String) {
        val uri = URI(url)
        val base = URI(origin)
        if (uri.scheme != "https" || base.scheme != "https" || uri.host == null ||
            uri.host != base.host || uri.port != base.port || uri.userInfo != null ||
            uri.fragment != null ||
            uri.path != "/storage/v1/object/sign/app-updates/${context.packageName}/${release.code}/${release.digest}.apk" ||
            uri.rawQuery.isNullOrBlank()) throw UpdateFailure("url")
        directory.mkdirs()
        val file = File(directory, "${release.digest}.apk")
        directory.listFiles()?.filter { it != file && it.name.matches(Regex("[0-9a-f]{64}\\.apk")) }
            ?.forEach { it.delete() }
        if (file.length() > release.size) file.delete()
        val offset = file.length()
        transferred = offset
        if (offset < release.size) {
            if (directory.usableSpace < release.size - offset + 2 * BUFFER) throw UpdateFailure("space")
            val source = uri.toURL().openConnection() as HttpsURLConnection
            connection = source
            try {
                source.instanceFollowRedirects = false
                source.connectTimeout = 15_000
                source.readTimeout = 25_000
                source.setRequestProperty("Accept-Encoding", "identity")
                if (offset > 0) source.setRequestProperty("Range", "bytes=$offset-")
                val status = source.responseCode
                if (status == 400 || status == 401 || status == 403) throw UpdateFailure("url_expired")
                if (status != 200 && status != 206) throw UpdateFailure("network")
                val append = status == 206
                val start = if (append) offset else 0L
                if (append && source.getHeaderField("Content-Range") !=
                    "bytes $offset-${release.size - 1}/${release.size}") throw UpdateFailure("range")
                val declared = source.contentLengthLong
                if (declared >= 0 && declared != release.size - start) throw UpdateFailure("size")
                transferred = start
                source.inputStream.use { input ->
                    java.io.FileOutputStream(file, append).use { output ->
                        val buffer = ByteArray(BUFFER)
                        while (true) {
                            if (cancelled.get()) throw UpdateFailure("cancelled")
                            val count = input.read(buffer)
                            if (count < 0) break
                            if (transferred + count > release.size) throw UpdateFailure("size")
                            output.write(buffer, 0, count)
                            transferred += count
                        }
                    }
                }
            } catch (error: UpdateFailure) {
                if (error.reason == "size" || error.reason == "range") file.delete()
                throw error
            } finally {
                connection = null
                source.disconnect()
            }
        }
        if (file.length() != release.size) throw UpdateFailure("interrupted")
        verifyOrDelete(file, release)
    }

    private fun verifyOrDelete(file: File, release: Release) {
        try {
            if (!file.isFile || file.length() != release.size) throw UpdateFailure("size")
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(BUFFER)
                while (true) {
                    if (cancelled.get()) throw UpdateFailure("cancelled")
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            if (digest.digest().hex() != release.digest) throw UpdateFailure("checksum")
            @Suppress("DEPRECATION")
            val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                else PackageManager.GET_SIGNATURES
            val archive = pm.getPackageArchiveInfo(file.absolutePath, flags) ?: throw UpdateFailure("apk")
            val installed = pm.getPackageInfo(context.packageName, flags)
            if (archive.packageName != context.packageName) throw UpdateFailure("package")
            if (version(archive) != release.code || version(archive) <= version(installed)) {
                throw UpdateFailure("version")
            }
            if (signers(archive) != setOf(release.signer) || signers(installed) != setOf(release.signer)) {
                throw UpdateFailure("signature")
            }
            if ((archive.applicationInfo?.minSdkVersion ?: Int.MAX_VALUE) > Build.VERSION.SDK_INT) {
                throw UpdateFailure("compatibility")
            }
            ZipFile(file).use { zip ->
                val abis = zip.entries().asSequence().mapNotNull {
                    Regex("^lib/([^/]+)/[^/]+\\.so$").matchEntire(it.name)?.groupValues?.get(1)
                }.toSet()
                if (abis.isEmpty() || Build.SUPPORTED_ABIS.none(abis::contains)) throw UpdateFailure("compatibility")
            }
        } catch (error: Exception) {
            if (error !is UpdateFailure || error.reason != "cancelled") file.delete()
            throw error
        }
    }

    private fun install(release: Release) {
        if (Build.VERSION.SDK_INT >= 26 && !pm.canRequestPackageInstalls()) throw UpdateFailure("permission")
        val file = File(directory, "${release.digest}.apk")
        verifyOrDelete(file, release)
        if (directory.usableSpace < release.size) throw UpdateFailure("space")
        val installer = pm.packageInstaller
        val previous = prefs.getInt("session", -1)
        if (previous >= 0) runCatching { installer.abandonSession(previous) }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        params.setSize(release.size)
        if (Build.VERSION.SDK_INT >= 31) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite("base.apk", 0, release.size).use { output ->
                    file.inputStream().use { it.copyTo(output, BUFFER) }
                    session.fsync(output)
                }
                val status = Intent(context, UpdateInstallReceiver::class.java)
                    .setAction("store_picking.update.install.$id")
                val callback = PendingIntent.getBroadcast(context, id, status, PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0))
                check(prefs.edit().putInt("session", id).putLong("target", release.code)
                    .putString("digest", release.digest).putString("state", "installer").commit())
                session.commit(callback.intentSender)
            }
        } catch (error: Exception) {
            runCatching { installer.abandonSession(id) }
            prefs.edit().putString("state", "install_failed").apply()
            throw error
        }
    }

    @Suppress("DEPRECATION")
    private fun version(info: PackageInfo) =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners
            else info.signatures
        return signatures.orEmpty().map {
            MessageDigest.getInstance("SHA-256").digest(it.toByteArray()).hex()
        }.toSet()
    }
}

internal class UpdateInstallReceiver : BroadcastReceiver() {
    companion object {
        var pending: Intent? = null
        var onPending: (() -> Unit)? = null
    }

    @Suppress("DEPRECATION")
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val id = prefs.getInt("session", -1)
        if (id < 0 || intent.action != "store_picking.update.install.$id" ||
            intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != id) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                pending = intent.getParcelableExtra(Intent.EXTRA_INTENT)
                prefs.edit().putString("state", if (pending == null) "install_failed" else "confirm").apply()
                onPending?.invoke()
            }
            PackageInstaller.STATUS_SUCCESS -> prefs.edit().putString("state", "reopen").apply()
            PackageInstaller.STATUS_FAILURE_ABORTED -> prefs.edit().putString("state", "install_cancelled").apply()
            else -> prefs.edit().putString("state", "install_failed").apply()
        }
    }
}

private fun ByteArray.hex() = joinToString("") { "%02x".format(it.toInt() and 255) }
