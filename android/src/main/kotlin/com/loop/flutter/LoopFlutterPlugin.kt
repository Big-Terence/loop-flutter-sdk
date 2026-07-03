package com.loop.flutter

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.util.TimeZone

/**
 * LoopFlutterPlugin — Android side.
 *
 * Answers `context` method calls from `platform_context.dart` with:
 *   - `os`: "Android"
 *   - `osVersion`: e.g. "14"
 *   - `appVersion`: marketing version name from PackageInfo
 *   - `installSource`: "appstore" (Play Store) or "development"
 *   - `pushEnvironment`: always "production" (FCM has no sandbox)
 *   - `tzIana`: IANA timezone id (e.g. "Europe/Paris")
 */
class LoopFlutterPlugin : FlutterPlugin, MethodCallHandler {

    private lateinit var channel: MethodChannel
    private lateinit var applicationContext: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "loop_flutter/platform")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "context" -> result.success(buildContext())
            else -> result.notImplemented()
        }
    }

    private fun buildContext(): Map<String, String> {
        val map = mutableMapOf<String, String>()

        map["os"] = "Android"
        map["osVersion"] = Build.VERSION.RELEASE

        // Marketing version name (e.g. "1.4.2").
        try {
            val pkgInfo = applicationContext.packageManager
                .getPackageInfo(applicationContext.packageName, 0)
            val versionName = pkgInfo.versionName
            if (!versionName.isNullOrEmpty()) {
                map["appVersion"] = versionName
            }
        } catch (_: PackageManager.NameNotFoundException) {
            // Omit appVersion when unavailable.
        }

        // installSource: "appstore" when installed from Play Store; "development" otherwise.
        try {
            val installer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                applicationContext.packageManager
                    .getInstallSourceInfo(applicationContext.packageName)
                    .installingPackageName
            } else {
                @Suppress("DEPRECATION")
                applicationContext.packageManager
                    .getInstallerPackageName(applicationContext.packageName)
            }
            map["installSource"] = when (installer) {
                "com.android.vending" -> "appstore"
                else -> "development"
            }
        } catch (_: Exception) {
            map["installSource"] = "development"
        }

        // FCM has no sandbox/production split.
        map["pushEnvironment"] = "production"

        // IANA timezone id (e.g. "Europe/Paris").
        map["tzIana"] = TimeZone.getDefault().id

        return map
    }
}
