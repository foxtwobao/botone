package com.rakazo.clientupdate

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import java.io.File
import java.security.MessageDigest

class UpdateFileProvider : FileProvider()

class ClientUpdateModule : Module() {
  override fun definition() = ModuleDefinition {
    Name("RakazoClientUpdate")

    AsyncFunction("checkPermission") {
      val activity = requireNotNull(appContext.currentActivity)
      if (Build.VERSION.SDK_INT < 26 || activity.packageManager.canRequestPackageInstalls()) {
        true
      } else {
        activity.startActivity(Intent(
          Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
          Uri.fromParts("package", activity.packageName, null)
        ))
        false
      }
    }

    AsyncFunction("install") { versionCode: Int, size: Int, sha256: String ->
      val activity = requireNotNull(appContext.currentActivity)
      val manager = activity.packageManager
      val packageName = activity.packageName
      val apk = File(activity.cacheDir, "client-updates/update.apk")
      check(apk.length() == size.toLong() && digest(apk) == sha256) { "Update checksum mismatch." }

      val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
        else PackageManager.GET_SIGNATURES
      @Suppress("DEPRECATION")
      val installed = manager.getPackageInfo(packageName, flags)
      @Suppress("DEPRECATION")
      val replacement = requireNotNull(manager.getPackageArchiveInfo(apk.path, flags))
      check(replacement.packageName == packageName &&
        versionOf(replacement) == versionCode.toLong() &&
        versionOf(replacement) > versionOf(installed) &&
        signerOf(replacement) == signerOf(installed)
      ) { "The APK is not a signed update for this app." }

      val uri = FileProvider.getUriForFile(activity, "$packageName.clientupdates", apk)
      activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
        setDataAndType(uri, "application/vnd.android.package-archive")
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
      })
    }
  }

  @Suppress("DEPRECATION")
  private fun versionOf(info: PackageInfo) =
    if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

  @Suppress("DEPRECATION")
  private fun signerOf(info: PackageInfo) =
    requireNotNull(if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else info.signatures)
      .toSet().also { check(it.isNotEmpty()) }

  private fun digest(file: File): String {
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().buffered().use { stream ->
      val buffer = ByteArray(64 * 1024)
      while (true) {
        val count = stream.read(buffer)
        if (count < 0) break
        digest.update(buffer, 0, count)
      }
    }
    return digest.digest().joinToString("") { "%02x".format(it) }
  }
}
