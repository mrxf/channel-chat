package com.agentworkspace.agent_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val MSG_CHANNEL = "messages_v2"
        private const val LEGACY_MSG_CHANNEL = "messages"
        private const val REQ_RECORD_AUDIO = 4091
        private const val REQ_CALL_PERMS = 4092
        private const val REQ_PICK_TEXTS = 4093
        private const val MAX_TEXT_BYTES = 20 * 1024 * 1024
    }

    private var pendingPickResult: MethodChannel.Result? = null

    private var channel: MethodChannel? = null
    private var voiceChannel: MethodChannel? = null
    private var voiceEngine: VoiceEngine? = null
    private var pendingMicResult: MethodChannel.Result? = null
    private var pendingCallPermResult: MethodChannel.Result? = null
    private var netCallback: ConnectivityManager.NetworkCallback? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensureNotificationChannels()
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "agent/window")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                // FLAG_SECURE：截屏、录屏、最近任务缩略图里都是空白
                "setSecure" -> {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                // 返回键：退到后台，连接保持
                "moveToBack" -> result.success(moveTaskToBack(true))
                // 后台保持在线：参数是常驻通知的文字，null 表示停止
                "keepAlive" -> {
                    val text = call.arguments as? String
                    try {
                        if (text != null) KeepAliveService.start(applicationContext, text) else KeepAliveService.stop(applicationContext)
                        result.success(true)
                    } catch (_: Exception) {
                        // Android 12+ 不允许从后台启动前台服务；回到前台时会再同步一次
                        result.success(false)
                    }
                }
                "batteryExempt" -> result.success(batteryExempt())
                "requestBatteryExempt" -> result.success(requestBatteryExempt())
                "notificationsEnabled" -> result.success(notificationsEnabled(call.arguments == true))
                "openNotificationSettings" -> {
                    openNotificationSettings()
                    result.success(true)
                }
                "setBadge" -> {
                    val count = (call.arguments as? Number)?.toInt() ?: 0
                    setBadge(count)
                    result.success(null)
                }
                "romFamily" -> result.success(romFamily())
                "openBackgroundSettings" -> {
                    openBackgroundSettings()
                    result.success(true)
                }
                "openAppSettings" -> {
                    openAppDetails()
                    result.success(true)
                }
                "filesDir" -> result.success(filesDir.absolutePath)
                "pickTexts" -> pickTexts(result)
                else -> result.notImplemented()
            }
        }
        watchNetwork()

        val vch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "agent/voice")
        voiceChannel = vch
        val engine = VoiceEngine(applicationContext) { voiceChannel }
        voiceEngine = engine
        vch.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestMicPermission" -> requestMicPermission(result)
                "requestCallPermissions" -> requestCallPermissions(call.arguments == true, result)
                "startRecord" -> result.success(engine.startRecord())
                "stopRecord" -> result.success(engine.stopRecord())
                "cancelRecord" -> {
                    engine.cancelRecord()
                    result.success(null)
                }
                "playVoice" -> {
                    val id = call.argument<String>("id") ?: ""
                    val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                    val earpiece = call.argument<Boolean>("earpiece") ?: true
                    result.success(engine.playVoice(id, bytes, earpiece))
                }
                "setEarpiece" -> {
                    engine.setEarpiece(call.arguments == true)
                    result.success(null)
                }
                "stopPlay" -> {
                    engine.stopPlay(call.arguments as? String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requestMicPermission(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        pendingMicResult?.success(false)
        pendingMicResult = result
        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), REQ_RECORD_AUDIO)
    }

    private fun requestCallPermissions(needVideo: Boolean, result: MethodChannel.Result) {
        val perms = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (needVideo) perms.add(Manifest.permission.CAMERA)
        val missing = perms.filter { ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) {
            result.success(true)
            return
        }
        pendingCallPermResult?.success(false)
        pendingCallPermResult = result
        ActivityCompat.requestPermissions(this, missing.toTypedArray(), REQ_CALL_PERMS)
    }

    // 选择本地 txt / md：系统文件选择器（不需要存储权限），读出内容并自动识别编码
    private fun pickTexts(result: MethodChannel.Result) {
        pendingPickResult?.success(emptyList<Any>())
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            // 只是建议：有的文件管理器仍能选其他文件，所以 readText 里还会按扩展名和内容再检查一遍
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("text/plain", "text/markdown", "text/x-markdown", "application/x-markdown"))
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_TEXTS)
        } catch (_: Exception) {
            pendingPickResult = null
            result.success(emptyList<Any>())
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PICK_TEXTS) return
        val result = pendingPickResult ?: return
        pendingPickResult = null
        val uris = mutableListOf<Uri>()
        if (resultCode == RESULT_OK && data != null) {
            val clip = data.clipData
            if (clip != null) for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
            else data.data?.let { uris.add(it) }
        }
        Thread {
            val out = uris.take(30).mapNotNull { readText(it) }
            runOnUiThread { result.success(out) }
        }.start()
    }

    private fun readText(uri: Uri): Map<String, Any>? = try {
        var name = uri.lastPathSegment ?: "untitled.txt"
        contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) name = c.getString(0)
        }
        if (!Regex("""\.(txt|md|markdown)$""", RegexOption.IGNORE_CASE).containsMatchIn(name)) return mapOf("name" to name, "error" to "notText")
        val bytes = contentResolver.openInputStream(uri)?.use { s ->
            val buf = java.io.ByteArrayOutputStream()
            val chunk = ByteArray(64 * 1024)
            while (true) {
                val n = s.read(chunk)
                if (n < 0) break
                buf.write(chunk, 0, n)
                if (buf.size() > MAX_TEXT_BYTES) break
            }
            buf.toByteArray()
        }
        if (bytes == null) null
        else if (bytes.size > MAX_TEXT_BYTES) mapOf("name" to name, "error" to "tooLarge")
        else if (isBinary(bytes)) mapOf("name" to name, "error" to "notText")
        else mapOf("name" to name, "text" to decodeText(bytes))
    } catch (_: Exception) {
        null
    }

    /** 可执行文件 / 压缩包 / 图片 / PDF / Office 等二进制：已知文件头，或前 64KB 有 NUL 字节（带 BOM 的 UTF-16 除外） */
    private fun isBinary(b: ByteArray): Boolean {
        val magic = listOf(
            intArrayOf(0x4d, 0x5a), intArrayOf(0x7f, 0x45, 0x4c, 0x46),
            intArrayOf(0xcf, 0xfa, 0xed, 0xfe), intArrayOf(0xce, 0xfa, 0xed, 0xfe), intArrayOf(0xfe, 0xed, 0xfa, 0xcf), intArrayOf(0xfe, 0xed, 0xfa, 0xce),
            intArrayOf(0xca, 0xfe, 0xba, 0xbe), intArrayOf(0x50, 0x4b, 0x03, 0x04), intArrayOf(0x52, 0x61, 0x72, 0x21), intArrayOf(0x37, 0x7a, 0xbc, 0xaf),
            intArrayOf(0x1f, 0x8b), intArrayOf(0x25, 0x50, 0x44, 0x46), intArrayOf(0x89, 0x50, 0x4e, 0x47), intArrayOf(0xff, 0xd8, 0xff),
            intArrayOf(0x47, 0x49, 0x46, 0x38), intArrayOf(0xd0, 0xcf, 0x11, 0xe0), intArrayOf(0x23, 0x21),
        )
        if (magic.any { m -> b.size >= m.size && m.indices.all { (b[it].toInt() and 0xff) == m[it] } }) return true
        val utf16 = b.size >= 2 && ((b[0] == 0xFF.toByte() && b[1] == 0xFE.toByte()) || (b[0] == 0xFE.toByte() && b[1] == 0xFF.toByte()))
        if (!utf16) for (i in 0 until minOf(b.size, 65536)) if (b[i] == 0.toByte()) return true
        return false
    }

    /** BOM → UTF-8（严格校验）→ GB18030（兼容 GBK / GB2312）；中文 txt 小说常见 GBK */
    private fun decodeText(b: ByteArray): String {
        if (b.size >= 3 && b[0] == 0xEF.toByte() && b[1] == 0xBB.toByte() && b[2] == 0xBF.toByte()) return String(b, 3, b.size - 3, Charsets.UTF_8)
        if (b.size >= 2 && b[0] == 0xFF.toByte() && b[1] == 0xFE.toByte()) return String(b, 2, b.size - 2, Charsets.UTF_16LE)
        if (b.size >= 2 && b[0] == 0xFE.toByte() && b[1] == 0xFF.toByte()) return String(b, 2, b.size - 2, Charsets.UTF_16BE)
        return try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
                .decode(java.nio.ByteBuffer.wrap(b)).toString()
        } catch (_: java.nio.charset.CharacterCodingException) {
            String(b, java.nio.charset.Charset.forName("GB18030"))
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode == REQ_RECORD_AUDIO) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingMicResult?.success(granted)
            pendingMicResult = null
            return
        }
        if (requestCode == REQ_CALL_PERMS) {
            val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingCallPermResult?.success(granted)
            pendingCallPermResult = null
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        unwatchNetwork()
        voiceEngine?.release()
        voiceEngine = null
        voiceChannel?.setMethodCallHandler(null)
        voiceChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** 监听默认网络切换（锁屏走出门 Wi-Fi 切 5G、恢复信号等），通知 Dart 层立即探活或重连 */
    private fun watchNetwork() {
        unwatchNetwork()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        val cm = getSystemService(ConnectivityManager::class.java) ?: return
        var last: Network? = cm.activeNetwork
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (network == last) return
                last = network
                runOnUiThread { channel?.invokeMethod("networkChanged", null) }
            }

            override fun onLost(network: Network) {
                if (network == last) last = null
            }
        }
        try {
            cm.registerDefaultNetworkCallback(cb)
            netCallback = cb
        } catch (_: Exception) {
        }
    }

    private fun unwatchNetwork() {
        val cb = netCallback ?: return
        netCallback = null
        try {
            getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
        }
    }

    private fun batteryExempt(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)

    /** 系统弹窗「允许应用始终在后台运行？」；个别 ROM 没有这个弹窗，退回到电池优化列表 */
    @SuppressLint("BatteryLife")
    private fun requestBatteryExempt(): Boolean {
        if (batteryExempt()) return true
        val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
        val list = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
        for (intent in listOf(direct, list)) {
            try {
                startActivity(intent)
                return false
            } catch (_: Exception) {
            }
        }
        openAppDetails()
        return false
    }

    private fun romFamily(): String {
        val m = "${Build.MANUFACTURER} ${Build.BRAND}".lowercase()
        return when {
            "xiaomi" in m || "redmi" in m || "poco" in m -> "xiaomi"
            "huawei" in m -> "huawei"
            "honor" in m || "hihonor" in m -> "honor"
            "oppo" in m || "realme" in m || "oneplus" in m -> "oppo"
            "vivo" in m || "iqoo" in m -> "vivo"
            "meizu" in m -> "meizu"
            "samsung" in m -> "samsung"
            else -> "other"
        }
    }

    /**
     * 启动时即注册通知渠道并清理旧渠道：
     *   1. 删除旧版固化了 VISIBILITY_SECRET 的 messages 渠道，确保覆盖安装后锁屏通知与桌面角标立即生效；
     *   2. 预建新渠道，用户还未收到第一条后台消息前也能在系统「通知管理」里直接看到并配置它。
     */
    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        nm.deleteNotificationChannel(LEGACY_MSG_CHANNEL)
        if (nm.getNotificationChannel(MSG_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(MSG_CHANNEL, "新消息", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "后台收到新消息时在锁屏、横幅和桌面角标提醒（不显示内容和发送者）"
                    setShowBadge(true)
                    enableVibration(true)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
            )
        }
        KeepAliveService.ensureChannel(nm)
    }

    private fun notificationsEnabled(checkKeepAlive: Boolean): Boolean {
        val nm = getSystemService(NotificationManager::class.java) ?: return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !nm.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val msgCh = nm.getNotificationChannel(MSG_CHANNEL)
            if (msgCh != null && msgCh.importance == NotificationManager.IMPORTANCE_NONE) return false
            if (checkKeepAlive) {
                val connCh = nm.getNotificationChannel(KeepAliveService.CHANNEL)
                if (connCh != null && connCh.importance == NotificationManager.IMPORTANCE_NONE) return false
            }
        }
        return true
    }

    private fun openNotificationSettings() {
        val candidates = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                add(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
            }
            add(
                Intent("android.settings.APP_NOTIFICATION_SETTINGS")
                    .putExtra("app_package", packageName)
                    .putExtra("app_uid", applicationInfo.uid)
            )
        }
        for (intent in candidates) {
            try {
                startActivity(intent)
                return
            } catch (_: Exception) {
            }
        }
        openAppDetails()
    }

    /**
     * 同步桌面图标未读数字角标：
     *   - 原生 Android 8+ / 三星 OneUI / 小米澎湃等直接读取 Notification.number（由通知渠道驱动）
     *   - OPPO ColorOS / 华为 / 荣耀等额外尝试其桌面 Provider 接口（系统限制或未开放时静默忽略）
     */
    private fun setBadge(count: Int) {
        val n = count.coerceAtLeast(0)
        when (romFamily()) {
            "oppo" -> {
                try {
                    val extras = Bundle().apply { putInt("app_badge_count", n) }
                    contentResolver.call(Uri.parse("content://com.android.badge/badge"), "setAppBadgeCount", null, extras)
                } catch (_: Throwable) {
                }
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                    try {
                        val intent = Intent("com.oppo.unsettledevent")
                            .putExtra("pakeageName", packageName)
                            .putExtra("number", n)
                            .putExtra("upgradeNumber", n)
                        sendBroadcast(intent)
                    } catch (_: Throwable) {
                    }
                }
            }
            "huawei", "honor" -> {
                try {
                    val extras = Bundle().apply {
                        putString("package", packageName)
                        putString("class", MainActivity::class.java.name)
                        putInt("badgenumber", n)
                    }
                    contentResolver.call(Uri.parse("content://com.huawei.android.launcher.settings/badge/"), "change_badge", null, extras)
                } catch (_: Throwable) {
                }
            }
        }
    }

    /**
     * 国产系统除了原生 Doze 白名单外，还有各自的省电 / 后台冻结管理：
     * 优先直达对应厂商的后台配置页（小米「省电策略」、华为/荣耀「应用启动管理」、OPPO「耗电管理/自启动」、vivo「后台高耗电」、魅族权限页），
     * 目标页面不存在或未导出时回退到应用详情页（ColorOS 等系统的「耗电管理」就在应用详情页内）。
     */
    private fun openBackgroundSettings() {
        val label = applicationInfo.loadLabel(packageManager).toString()
        val candidates = when (romFamily()) {
            "xiaomi" -> listOf(
                Intent().apply {
                    component = ComponentName("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity")
                    putExtra("package_name", packageName)
                    putExtra("package_label", label)
                },
            )
            "huawei" -> listOf(
                Intent().setComponent(ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity")),
                Intent().setComponent(ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity")),
            )
            "honor" -> listOf(
                Intent().setComponent(ComponentName("com.hihonor.systemmanager", "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity")),
                Intent().setComponent(ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity")),
            )
            "oppo" -> listOf(
                Intent().setComponent(ComponentName("com.oplus.battery", "com.oplus.powermanager.fuelgaue.PowerConsumptionActivity")),
                Intent().setComponent(ComponentName("com.coloros.oppoguardelf", "com.coloros.powermanager.fuelgaue.PowerConsumptionActivity")),
                Intent().setComponent(ComponentName("com.oplus.safecenter", "com.oplus.safecenter.permission.startup.StartupAppListActivity")),
                Intent().setComponent(ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity")),
            )
            "vivo" -> listOf(
                Intent().setComponent(ComponentName("com.vivo.abe", "com.vivo.applicationbehaviorengine.ui.ExcessivePowerManagerActivity")),
                Intent().setComponent(ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity")),
            )
            "meizu" -> listOf(
                Intent("com.meizu.safe.security.SHOW_APPSEC").addCategory(Intent.CATEGORY_DEFAULT).putExtra("packageName", packageName),
            )
            else -> emptyList()
        }
        for (intent in candidates) {
            try {
                startActivity(intent)
                return
            } catch (_: Exception) {
            }
        }
        openAppDetails()
    }

    private fun openAppDetails() {
        try {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_SETTINGS))
        }
    }

    // Activity 销毁意味着它持有的 FlutterEngine 和内存会话都会一起销毁，常驻通知必须同步撤掉，避免出现“假在线”僵尸通知
    override fun onDestroy() {
        unwatchNetwork()
        voiceEngine?.release()
        voiceEngine = null
        KeepAliveService.stop(applicationContext)
        super.onDestroy()
    }
}
