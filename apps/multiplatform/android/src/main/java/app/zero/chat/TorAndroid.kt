package app.zero.chat

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ServiceConnection
import android.os.IBinder
import androidx.core.content.ContextCompat
import app.zero.core.common.model.ChatController
import app.zero.core.common.model.ChatController.appPrefs
import app.zero.core.common.platform.Log
import app.zero.core.network.TorRuntime
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.torproject.jni.TorService

object TorAndroid {
  private const val TAG = "TorAndroid"

  @Volatile
  private var serviceBoundOrStarted = false

  @Volatile
  private var receiverRegistered = false

  @Volatile
  private var torReady = false

  private val statusReceiver = object : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
      if (intent?.action != TorService.ACTION_STATUS) return
      val status = intent.getStringExtra(TorService.EXTRA_STATUS)
      val port = TorService.socksPort
      if (port in 1..65535) {
        syncDetectedPort(port)
      }
      when (status) {
        TorService.STATUS_ON -> {
          torReady = true
          Log.i(TAG, "Tor bootstrapped (SOCKS port=${TorRuntime.activePort})")
        }
        TorService.STATUS_OFF, TorService.STATUS_STOPPING -> {
          torReady = false
        }
      }
    }
  }

  private val connection = object : ServiceConnection {
    override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
      val port = TorService.socksPort
      if (port in 1..65535) {
        syncDetectedPort(port)
      }
      Log.i(TAG, "Bound to TorService")
    }

    override fun onServiceDisconnected(name: ComponentName?) {
      serviceBoundOrStarted = false
      torReady = false
      Log.w(TAG, "Disconnected from TorService")
    }
  }

  private fun syncDetectedPort(port: Int) {
    if (port !in 1..65535 || TorRuntime.activePort == port) return
    TorRuntime.activePort = port
    runCatching {
      val current = appPrefs.networkProxy.get()
      val host = TorRuntime.normalizeLoopbackHost(current.host)
      if (host == TorRuntime.SOCKS_HOST && current.port != port) {
        appPrefs.networkProxy.set(current.copy(host = TorRuntime.SOCKS_HOST, port = port))
        CoroutineScope(Dispatchers.IO).launch {
          runCatching { ChatController.apiSetNetworkConfig(ChatController.getNetCfg()) }
        }
      }
    }
  }

  fun register(context: Context) {
    val appCtx = context.applicationContext
    ensureStatusReceiver(appCtx)
    TorRuntime.starter = { startAndWait(appCtx) }
  }

  private fun ensureStatusReceiver(appCtx: Context) {
    if (receiverRegistered) return
    synchronized(this) {
      if (receiverRegistered) return
      runCatching {
        ContextCompat.registerReceiver(
          appCtx,
          statusReceiver,
          IntentFilter(TorService.ACTION_STATUS),
          ContextCompat.RECEIVER_NOT_EXPORTED
        )
        receiverRegistered = true
      }.onFailure {
        Log.e(TAG, "Failed registering Tor status receiver: ${it.message}")
      }
    }
  }

  fun startAsync(context: Context) {
    val appCtx = context.applicationContext
    ensureStatusReceiver(appCtx)
    runCatching {
      writeTorrc(appCtx)
      val bindIntent = Intent(appCtx, TorService::class.java).apply {
        action = TorService.ACTION_START
      }
      val bound = appCtx.bindService(bindIntent, connection, Context.BIND_AUTO_CREATE)
      runCatching { appCtx.startService(bindIntent) }
      serviceBoundOrStarted = bound || serviceBoundOrStarted
    }.onFailure {
      Log.e(TAG, "Failed to start TorService: ${it.message}")
    }
  }

  private fun writeTorrc(context: Context) {
    val torrc = TorService.getTorrc(context)
    torrc.parentFile?.mkdirs()
    // Let TorService's torrc-defaults manage SOCKSPort (9050 when free, dynamic fallback if occupied)
    torrc.writeText(
      """
      ClientOnly 1
      AvoidDiskWrites 1
      """.trimIndent() + "\n"
    )
  }

  private suspend fun startAndWait(context: Context): Boolean {
    val detectedPort = TorService.socksPort
    if (detectedPort in 1..65535) {
      syncDetectedPort(detectedPort)
    }
    if (torReady && TorRuntime.isProxyUp()) return true
    if (!serviceBoundOrStarted || !TorRuntime.isProxyUp()) {
      startAsync(context)
    }
    // Wait up to ~25s on cold start for TorService to bind SOCKS and bootstrap circuits
    var proxySeenTicks = 0
    repeat(165) {
      val p = TorService.socksPort
      if (p in 1..65535) {
        syncDetectedPort(p)
      }
      val up = TorRuntime.isProxyUp()
      if (torReady && up) return true
      if (up) {
        proxySeenTicks += 1
        // Once SOCKS5 listener is open, allow SOCKS5h CONNECT itself to wait on circuit completion
        if (proxySeenTicks >= 12) return true
      }
      delay(150)
    }
    return TorRuntime.isProxyUp()
  }
}
