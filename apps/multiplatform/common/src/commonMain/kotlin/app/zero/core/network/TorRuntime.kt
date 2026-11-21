package app.zero.core.network

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Platform-neutral hook for the embedded Tor client.
 * Each platform registers a [starter] that launches its bundled Tor and returns true once
 * a SOCKS5 listener is reachable on [SOCKS_HOST]:[activePort].
 * Zero never silently falls back to a direct connection: if Tor is not up, callers fail closed.
 */
object TorRuntime {
  const val SOCKS_HOST = "127.0.0.1"
  const val SOCKS_PORT = 9050

  @Volatile
  var activePort: Int = SOCKS_PORT

  @Volatile
  var starter: (suspend () -> Boolean)? = null

  fun normalizeLoopbackHost(host: String): String {
    val trimmed = host.trim()
    return if (trimmed.isEmpty() || trimmed.equals("localhost", ignoreCase = true)) {
      SOCKS_HOST
    } else {
      trimmed
    }
  }

  fun isProxyUp(
    host: String = SOCKS_HOST,
    port: Int = activePort,
    timeoutMs: Int = 500
  ): Boolean {
    val resolvedHost = normalizeLoopbackHost(host)
    return runCatching {
      Socket().use {
        it.connect(InetSocketAddress(resolvedHost, port), timeoutMs)
        true
      }
    }.getOrDefault(false)
  }

  /** Starts the embedded Tor if needed. Returns true when a SOCKS proxy is reachable. */
  suspend fun ensureStarted(): Boolean = withContext(Dispatchers.IO) {
    val s = starter
    if (s != null) {
      return@withContext runCatching { s() }.getOrDefault(false) || isProxyUp()
    }
    isProxyUp()
  }
}
