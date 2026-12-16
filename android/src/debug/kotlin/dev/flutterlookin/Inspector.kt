package dev.flutterlookin

import android.graphics.Bitmap
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream

internal object Inspector {
    // Trees arrive in depth-first order. The selected subtree needs new parent
    // indices while geometry remains in the original screenshot coordinates.
    fun selectRoot(frame: JSONObject, name: String) {
        val nodes = frame.getJSONArray("nodes")
        val last = IntArray(nodes.length()) { -1 }
        for (i in 0 until nodes.length()) {
            val parent = nodes.getJSONObject(i).getInt("parent")
            if (parent >= 0) last[parent] = i
        }
        val match = last.indices.reversed().firstOrNull {
            last[it] >= 0 && nodes.getJSONObject(it).optString("name").substringBefore('<') == name
        } ?: return
        val root = last[match]
        val result = JSONArray()
        for (i in root until nodes.length()) {
            val node = nodes.getJSONObject(i)
            val parent = node.getInt("parent")
            if (i != root && parent < root) break
            result.put(node.put("parent", if (i == root) -1 else parent - root))
        }
        frame.put("nodes", result)
    }

    private fun channelLayout(target: Target): JSONObject {
        val result = CompletableFuture<String>()
        onMain {
            MethodChannel(target.engine.dartExecutor.binaryMessenger, "dev.flutterlookin/coordinator")
                .invokeMethod("layout", null, object : MethodChannel.Result {
                    override fun success(value: Any?) {
                        if (value is String) result.complete(value) else notImplemented()
                    }
                    override fun error(code: String, message: String?, details: Any?) {
                        result.completeExceptionally(IllegalStateException(message ?: code))
                    }
                    override fun notImplemented() {
                        error("missing", "请在 Flutter 模块添加 FlutterLookin 插件并重新构建", null)
                    }
                })
        }
        return JSONObject(result.get(7, TimeUnit.SECONDS))
    }

    fun capture(target: Target): JSONObject {
        val data = channelLayout(target)
        if (target.covers.isNotEmpty()) {
            val scale = target.view.resources.displayMetrics.density
            // RegionIterator emits disjoint masks, including overlapping native
            // siblings. Send logical coordinates for independent Mac layers.
            val covered = android.graphics.Region()
            target.covers.forEach { covered.op(it, android.graphics.Region.Op.UNION) }
            val iterator = android.graphics.RegionIterator(covered)
            val rect = android.graphics.Rect()
            val masks = JSONArray()
            while (iterator.next(rect)) {
                masks.put(JSONArray(listOf(rect.left / scale, rect.top / scale,
                    rect.width() / scale, rect.height() / scale)))
            }
            data.put("nativeMasks", masks)
            val nodes = data.getJSONArray("nodes")
            for (index in 0 until nodes.length()) {
                val node = nodes.getJSONObject(index)
                val r = node.optJSONArray("rect") ?: continue
                if (target.covers.any { mask ->
                    mask.left <= r.getDouble(0)*scale && mask.top <= r.getDouble(1)*scale &&
                    mask.right >= (r.getDouble(0)+r.getDouble(2))*scale &&
                    mask.bottom >= (r.getDouble(1)+r.getDouble(3))*scale
                }) {
                    node.remove("rect")
                    node.put("occluded", true)
                }
            }
        }
        return data.put("image", screenshot(target))
    }

    private fun screenshot(target: Target): String {
        val bitmap = onMain { Screen.capture(target) } ?: error("Flutter 尚未绘制")
        val bytes = ByteArrayOutputStream()
        try {
            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, bytes))
        } finally {
            bitmap.recycle()
        }
        return Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP)
    }
}
