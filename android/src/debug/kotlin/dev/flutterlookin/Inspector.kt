package dev.flutterlookin

import android.graphics.Bitmap
import io.flutter.plugin.common.MethodChannel
import android.util.Log
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.UUID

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

    private const val prefix = "ext.flutter.inspector."

    // A debugger (DDS) can own the VM connection. In that case use the
    // same read-only extension implementation on the selected engine.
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
        val data = try {
            VmSession(target).use { vm ->
                val isolate = vm.call("getIsolate")
                if (isolate.getJSONArray("extensionRPCs").toString().contains("ext.flutterlookin.layout")) {
                    vm.call("ext.flutterlookin.layout")
                } else {
                    standardTree(vm, isolate, target)
                }
            }
        } catch (error: Exception) {
            Log.d("FlutterLookin", "VM unavailable, using engine channel: " + error.javaClass.simpleName)
            channelLayout(target)
        }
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

    private fun standardTree(vm: VmSession, isolate: JSONObject, target: Target): JSONObject {
        val libraries = isolate.getJSONArray("libraries")
        val library = (0 until libraries.length()).map { libraries.getJSONObject(it) }
            .firstOrNull { it.optString("uri") == "package:flutter/src/widgets/widget_inspector.dart" }
            ?: error("此 Isolate 不包含 Flutter Inspector")
        val group = "flutterlookin-${UUID.randomUUID()}"
        return try {
            val root = vm.call(prefix + "getRootWidgetTree", "groupName" to group,
                "isSummaryTree" to "false", "withPreviews" to "true", "fullDetails" to "true")
                .getJSONObject("result")
            val layout = try {
                readLayout(vm, library.getString("id"), group)
            } catch (error: IllegalStateException) {
                // An independently installed APK may have no expression compiler.
                // Keep the Inspector tree and image, never invent global positions.
                if (!error.message.orEmpty().startsWith("evaluate:")) throw error
                null
            }
            val nodes = JSONArray()
            fun visit(item: JSONObject, parent: Int) {
                val node = if (layout == null) JSONObject()
                    else layout.optJSONObject(item.optString("valueId")) ?: return
                if (!node.has("name")) node.put("name", item.optString("description", "Widget"))
                node.put("parent", parent)
                node.put("source", item.optJSONObject("creationLocation"))
                node.put("local", item.optBoolean("createdByLocalProject"))
                if (item.has("textPreview")) node.put("text", item.optString("textPreview"))
                val index = nodes.length()
                nodes.put(node)
                val children = item.optJSONArray("children") ?: return
                for (i in 0 until children.length()) visit(children.getJSONObject(i), index)
            }
            visit(root, -1)
            val size = layout ?: onMain {
                val density = target.view.resources.displayMetrics.density
                JSONObject().put("width", target.view.width / density)
                    .put("height", target.view.height / density)
                    .put("warning", "仅层级与截图 · 精确布局请添加 Flutter 插件")
            }
            JSONObject().put("nodes", nodes).put("width", size.getDouble("width"))
                .put("height", size.getDouble("height")).put("warning",size.opt("warning"))
        } finally {
            runCatching { vm.call(prefix + "disposeGroup", "objectGroup" to group) }
        }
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

    // Layout Explorer lacks global bounds. Read them in one fixed, local VM
    // expression. The browser never supplies code, object IDs or VM methods.
    private fun readLayout(vm: VmSession, library: String, group: String): JSONObject {
        val expression = """
          (() {
            final service = WidgetInspectorService.instance;
            final renderIds = Map<Object,int>.identity();
            final view = WidgetsBinding.instance.renderViews.first;
            final result = <String,dynamic>{'width':view.size.width,'height':view.size.height};
            Map<String,String> props(Diagnosticable d) {
              final values = <String,String>{};
              try {
                for (final p in d.toDiagnosticsNode().getProperties()) {
                  if (!p.isFiltered(DiagnosticLevel.info)) {
                    final s = p.toDescription();
                    values[p.name ?? 'value'] = s.length > 400 ? s.substring(0,400) : s;
                  }
                }
              } catch (_) {}
              return values;
            }
            void visit(Element e) {
              final n = <String,dynamic>{
                'name':e.widget.runtimeType.toString(), 'element':e.runtimeType.toString(),
                'elementId':'vm-' + identityHashCode(e).toString(),
                'key':e.widget.key?.toString(), 'props':props(e.widget)
              };
              result[service.toId(e,'$group')!] = n;
              try {
                final r = e.findRenderObject();
                if (r != null && r.attached && r != view && r.owner == view.owner) {
                  n['render'] = r.runtimeType.toString();
                  n['renderId'] = renderIds.putIfAbsent(r, () => renderIds.length);
                  bool visible = true;
                  for (var c = r; c.parent != null; c = c.parent!) {
                    if (!c.parent!.paintsChild(c)) { visible = false; break; }
                  }
                  if (visible) {
                    final matrix = r.getTransformTo(null);
                    final local = r.paintBounds;
                    final b = MatrixUtils.transformRect(matrix,local);
                    final visibleBounds = b.isEmpty ? b.inflate(0.001) : b;
                    if (b.isFinite && visibleBounds.overlaps(Offset.zero & view.size)) {
                      n['rect'] = [b.left,b.top,b.width,b.height];
                      final corners = [local.topLeft,local.topRight,local.bottomRight,local.bottomLeft]
                          .map((p) => MatrixUtils.transformPoint(matrix,p)).toList();
                      if (matrix.storage.every((v) => v.isFinite) && corners.every((p) => p.isFinite)) {
                        n['matrix4'] = matrix.storage.toList();
                        n['localBounds'] = [local.left,local.top,local.width,local.height];
                        n['corners'] = corners.map((p) => [p.dx,p.dy]).toList();
                      }
                      n['layout'] = props(r);
                    }
                  }
                }
              } catch (_) {}
              e.debugVisitOnstageChildren(visit);
            }
            visit(WidgetsBinding.instance.rootElement!);
            return jsonEncode(result);
          })()
        """.trimIndent()
        val ref = vm.call("evaluate", "targetId" to library, "expression" to expression)
        check(ref.optString("kind") == "String") { ref.toString().take(400) }
        val value = if (ref.optBoolean("valueAsStringIsTruncated")) {
            vm.call("getObject", "objectId" to ref.getString("id"), "count" to ref.getInt("length"))
        } else ref
        return JSONObject(value.getString("valueAsString"))
    }
}
