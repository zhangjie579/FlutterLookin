package dev.flutterlookin

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

class FlutterLookinPlugin : FlutterPlugin {
    companion object {
        @JvmStatic @Volatile var flutterRootNodeWidgetName: String? = null
        @Volatile internal var collect: ((String?) -> String)? = null
    }
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (binding.applicationContext.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE == 0) return
        channel = MethodChannel(binding.binaryMessenger, "dev.flutterlookin/coordinator").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "snapshot") {
                    result.notImplemented()
                } else {
                    val server = collect
                    if (server == null) {
                        result.error("unavailable", "FlutterLookin 尚未就绪", null)
                    } else {
                        Thread({
                            val reply = runCatching { server(call.arguments as? String) }
                            android.os.Handler(android.os.Looper.getMainLooper()).post {
                                reply.fold({ result.success(it) }, { result.error("snapshot", it.message, null) })
                            }
                        }, "FlutterLookin-snapshot").start()
                    }
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
