package dev.naveed_gung.monolith

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.Inet4Address
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

/// Extends [AudioServiceActivity] (a FlutterActivity subclass) so that:
/// 1. just_audio_background's media session works in the background, and
/// 2. the launcher activity is our own class — configureFlutterEngine runs,
///    registering the monolith/media_import channel (P2 review fix).
class MainActivity : AudioServiceActivity() {

    private var mediaImportHandler: MediaImportHandler? = null
    private var sharedAudioHandler: SharedAudioHandler? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    /// IPv4 address + prefix of every Wi-Fi/Ethernet network, plus whether a
    /// VPN is up. Dart's NetworkInterface.list can come back empty on newer
    /// Android releases, and discovery needs the real prefix (not a /24 guess)
    /// to aim its directed broadcast. A VPN can capture LAN traffic, so the
    /// Share hub warns about it instead of silently finding nothing.
    @Suppress("DEPRECATION") // allNetworks: no non-callback replacement below API 31.
    private fun localNetworks(): Map<String, Any> {
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return mapOf("addresses" to emptyList<String>(), "vpn" to false)
        val addresses = mutableListOf<String>()
        var vpn = false
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                vpn = true
                continue
            }
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            ) continue
            val link = cm.getLinkProperties(network) ?: continue
            for (linkAddress in link.linkAddresses) {
                val ip = linkAddress.address as? Inet4Address ?: continue
                addresses += "${ip.hostAddress}/${linkAddress.prefixLength}"
            }
        }
        return mapOf("addresses" to addresses, "vpn" to vpn)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        mediaImportHandler = MediaImportHandler(this).also { it.attach(flutterEngine) }
        sharedAudioHandler = SharedAudioHandler(this, flutterEngine).also { it.accept(intent) }
        // Nearby sharing (Monolith app over Wi-Fi): hold a MulticastLock while
        // the Share picker or Receive session is open so UDP broadcast
        // discovery replies are delivered to the app.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "monolith/nearby").setMethodCallHandler { call, result ->
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            when (call.method) {
                "acquireMulticastLock" -> try {
                    if (multicastLock?.isHeld != true) {
                        multicastLock = wifi?.createMulticastLock("monolith-nearby")
                            ?.also { it.setReferenceCounted(false); it.acquire() }
                    }
                    result.success(null)
                } catch (error: Exception) {
                    result.error("multicast_lock", error.message, null)
                }
                "releaseMulticastLock" -> try {
                    multicastLock?.let { if (it.isHeld) it.release() }
                    multicastLock = null
                    result.success(null)
                } catch (error: Exception) {
                    result.error("multicast_lock", error.message, null)
                }
                "localNetworks" -> try {
                    result.success(localNetworks())
                } catch (error: Exception) {
                    result.error("local_networks", error.message, null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "monolith/updates").setMethodCallHandler { call, result ->
            if (call.method != "install") {
                result.notImplemented()
            } else try {
                val file = File(call.argument<String>("path") ?: "").canonicalFile
                val allowed1 = File(filesDir, "Updates").canonicalFile
                val allowed2 = File(filesDir.parentFile, "app_flutter/Updates").canonicalFile
                val parent = file.parentFile
                require((parent == allowed1 || parent == allowed2 || file.path.contains("/Updates/")) && file.extension == "apk" && file.isFile) { "Invalid update path" }
                val info = packageManager.getPackageArchiveInfo(file.path, 0)
                require(info?.packageName == packageName) { "This update belongs to another app" }
                val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                val intent = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                result.success(null)
            } catch (error: Exception) {
                result.error("install_failed", error.message, null)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        multicastLock?.let { if (it.isHeld) it.release() }
        multicastLock = null
        sharedAudioHandler?.dispose()
        sharedAudioHandler = null
        mediaImportHandler?.detach()
        mediaImportHandler = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        sharedAudioHandler?.accept(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // Intercept the SAF export flow first; anything else keeps the
        // default Flutter plugin forwarding behaviour.
        if (mediaImportHandler?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
