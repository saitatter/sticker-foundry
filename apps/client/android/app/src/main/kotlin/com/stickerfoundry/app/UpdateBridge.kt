package com.stickerfoundry.app

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.Executors

/** Downloads a release into an install session and lets Android ask the user to confirm it. */
class UpdateBridge(private val activity: Activity) {
    private class Install(val result: MethodChannel.Result) {
        @Volatile var cancelled = false
        @Volatile var session = -1
    }

    private val executor = Executors.newSingleThreadExecutor()
    private var current: Install? = null
    private var channel: MethodChannel? = null
    private val installer get() = activity.packageManager.packageInstaller

    fun attach(methodChannel: MethodChannel) {
        channel = methodChannel
    }

    fun handles(method: String) = method in setOf("appVersion", "installUpdate", "cancelUpdate")

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Debug builds are signed with another key, so a release cannot replace them.
            "appVersion" -> result.success(
                mapOf(
                    "version" to BuildConfig.VERSION_NAME,
                    "updatable" to (activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0),
                ),
            )
            "cancelUpdate" -> { cancel(); result.success(null) }
            "installUpdate" -> start(call, result)
        }
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        if (!activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")),
            )
            result.success("permission")
            return
        }
        cancel()
        val install = Install(result)
        current = install
        val url = call.argument<String>("url")!!
        val sha256 = call.argument<String>("sha256")!!
        val size = call.argument<Number>("size")!!.toLong()
        UpdateReceiver.listener = { status -> onStatus(install, status) }
        executor.execute {
            try {
                download(install, url, sha256, size)
            } catch (e: Exception) {
                activity.runOnUiThread { fail(install, e.message ?: "The download failed") }
            }
        }
    }

    private fun download(install: Install, url: String, sha256: String, size: Long) {
        // Sessions that an earlier run of the app left behind still hold their download.
        installer.mySessions.forEach { abandon(it.sessionId) }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(activity.packageName)
        params.setSize(size)
        val id = installer.createSession(params)
        install.session = id
        installer.openSession(id).use { session ->
            val digest = MessageDigest.getInstance("SHA-256")
            val connection = URL(url).openConnection() as HttpURLConnection
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            try {
                check(connection.responseCode == 200) { "The download failed (${connection.responseCode})" }
                connection.inputStream.use { input ->
                    session.openWrite("update.apk", 0, size).use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var written = 0L
                        var percent = -1
                        while (true) {
                            check(!install.cancelled) { "Cancelled" }
                            val count = input.read(buffer)
                            if (count < 0) break
                            written += count
                            check(written <= size) { "The download does not match the release" }
                            output.write(buffer, 0, count)
                            digest.update(buffer, 0, count)
                            val now = (written * 100 / size).toInt()
                            if (now != percent) {
                                percent = now
                                activity.runOnUiThread { channel?.invokeMethod("updateProgress", now / 100.0) }
                            }
                        }
                        check(written == size) { "The download is incomplete" }
                        session.fsync(output)
                    }
                }
            } finally {
                connection.disconnect()
            }
            val actual = digest.digest().joinToString("") { "%02x".format(it) }
            check(actual == sha256) { "The download does not match the release" }
            check(!install.cancelled) { "Cancelled" }
            // The installer adds its answer to this intent, so it has to be mutable.
            val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
            val status = PendingIntent.getBroadcast(
                activity, id, Intent(activity, UpdateReceiver::class.java), PendingIntent.FLAG_UPDATE_CURRENT or mutable,
            )
            session.commit(status.intentSender)
        }
    }

    private fun onStatus(install: Install, intent: Intent) {
        if (intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != install.session) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                if (install.cancelled) return
                val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm == null) fail(install, "Android could not open the installer") else activity.startActivity(confirm)
            }
            PackageInstaller.STATUS_SUCCESS -> finish(install) { it.success("installed") }
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish(install) { it.success("cancelled") }
            PackageInstaller.STATUS_FAILURE_CONFLICT -> fail(install, "The update is signed with a different key. Uninstall the app and install the new version by hand.")
            PackageInstaller.STATUS_FAILURE_STORAGE -> fail(install, "There is not enough free space for the update")
            else -> fail(install, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "Android could not install the update")
        }
    }

    private fun cancel() {
        val install = current ?: return
        install.cancelled = true
        finish(install) { it.success("cancelled") }
    }

    private fun fail(install: Install, message: String) = finish(install) { it.error("UPDATE", message, null) }

    private fun finish(install: Install, reply: (MethodChannel.Result) -> Unit) {
        abandon(install.session)
        if (current !== install) return
        current = null
        UpdateReceiver.listener = null
        reply(install.result)
    }

    // A finished session no longer belongs to the app, and abandoning it throws.
    private fun abandon(session: Int) {
        if (session >= 0) try { installer.abandonSession(session) } catch (_: Exception) {}
    }
}

/** Receives the installer's answer. Not exported, so other apps cannot send one. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        listener?.invoke(intent)
    }

    companion object {
        var listener: ((Intent) -> Unit)? = null
    }
}
