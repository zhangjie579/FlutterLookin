package dev.flutterlookin

import android.app.Activity
import android.app.Application
import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.ApplicationInfo
import android.graphics.Rect
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.view.ViewGroup
import fi.iki.elonen.NanoHTTPD
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterJNI
import java.util.UUID
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class FlutterLookinProvider : ContentProvider() {

    override fun onCreate(): Boolean {
        val app = context?.applicationContext as? Application ?: return false
        if (app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return false
        val views = VisibleEngines()
        app.registerActivityLifecycleCallbacks(views)
        Thread({
            runCatching {
                val server = try {
                    InspectorServer(app, views, 47176).also { it.startServer() }
                } catch (_: java.net.BindException) {
                    InspectorServer(app, views, 0).also { it.startServer() }
                }
                FlutterLookinPlugin.collect = server::collect
            }.onFailure { Log.w("FlutterLookin", "启动失败，请检查 47176 端口", it) }
        }, "FlutterLookin-init").start()
        return true
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?) = null
    override fun getType(uri: Uri) = null
    override fun insert(uri: Uri, values: ContentValues?) = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?,
        selectionArgs: Array<out String>?) = 0
}

internal fun <T> onMain(block: () -> T): T {
    val task = FutureTask(block)
    Handler(Looper.getMainLooper()).post(task)
    return task.get(4, TimeUnit.SECONDS)
}

internal data class Target(val view: FlutterView, val engine: FlutterEngine, val isolate: String, val uri: String, val covers: List<Rect>)

internal class VisibleEngines : Application.ActivityLifecycleCallbacks {
    private val resumed = linkedSetOf<Activity>()

    override fun onActivityResumed(activity: Activity) { resumed.add(activity) }
    override fun onActivityPaused(activity: Activity) { resumed.remove(activity) }
    override fun onActivityDestroyed(activity: Activity) { resumed.remove(activity) }
    override fun onActivityCreated(activity: Activity, state: Bundle?) {}
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}

    // Inspect the current window on demand. Do not retain cached/detached engines.
    fun current(): List<Target> {
        val activity = resumed.lastOrNull { it.hasWindowFocus() && !it.isFinishing }
            ?: return emptyList()
        val engines = linkedMapOf<FlutterEngine, FlutterView>()
        val covers = mutableListOf<Rect>()
        val masks = mutableMapOf<FlutterView,List<Rect>>()
        fun visit(view: View, opaqueAncestor: Boolean) {
            if (view.visibility != View.VISIBLE || view.alpha == 0f) return
            val bounds = Rect()
            if (!view.getGlobalVisibleRect(bounds)) return
            val opaque = opaqueAncestor && view.alpha == 1f
            if (view is FlutterView) {
                val remaining = android.graphics.Region(bounds)
                for (cover in covers) remaining.op(cover, android.graphics.Region.Op.DIFFERENCE)
                if (view.isAttachedToWindow && !remaining.isEmpty) {
                    val origin = IntArray(2)
                    view.getLocationInWindow(origin)
                    masks[view] = covers.filter { Rect.intersects(bounds, it) }
                        .map { Rect(it).apply { offset(-origin[0], -origin[1]) } }
                    view.attachedFlutterEngine?.let { engines[it] = view }
                }
            } else if (view is ViewGroup) {
                (0 until view.childCount).map(view::getChildAt).sortedBy { it.z }
                    .asReversed().forEach { visit(it, opaque) }
            }
            if (opaque && (view.isOpaque || view.background?.opacity == android.graphics.PixelFormat.OPAQUE)) {
                covers.add(bounds)
            }
        }
        visit(activity.window.decorView, true)
        if (engines.isEmpty()) return emptyList()
        val uri = FlutterJNI.getVMServiceUri() ?: error("VM Service 未就绪，请使用 Flutter Debug")
        return engines.mapNotNull { (engine, view) ->
            engine.dartExecutor.isolateServiceId?.let { Target(view, engine, it, uri, masks.getValue(view)) }
        }
    }
}

internal class InspectorServer(app: Application, private val views: VisibleEngines, port: Int) :
    NanoHTTPD("127.0.0.1", port) {
    private val path = "/${UUID.randomUUID()}/"
    private val busy = AtomicBoolean()
    private val html = app.assets.open("flutterlookin/index.html").bufferedReader().use { it.readText() }

    fun startServer() {
        start()
        Log.i("FlutterLookin", "adb forward tcp:$listeningPort tcp:$listeningPort")
        Log.i("FlutterLookin", "http://127.0.0.1:$listeningPort$path")
    }

    override fun serve(session: IHTTPSession): Response {
        val response = when {
            session.method != Method.GET || session.headers["host"]?.substringBefore(':') != "127.0.0.1" ->
                newFixedLengthResponse(Response.Status.FORBIDDEN, MIME_PLAINTEXT, "Forbidden")
            session.uri == path -> newFixedLengthResponse(Response.Status.OK, "text/html; charset=utf-8", html)
            session.uri == path + "snapshot" -> snapshot(session.parameters["engine"]?.firstOrNull())
            else -> newFixedLengthResponse(Response.Status.NOT_FOUND, MIME_PLAINTEXT, "Not found")
        }
        response.addHeader("Cache-Control", "no-store")
        response.addHeader("Referrer-Policy", "no-referrer")
        response.addHeader("X-Frame-Options", "DENY")
        return response
    }

    private fun snapshot(id: String?): Response {
        return try {
            newFixedLengthResponse(Response.Status.OK, "application/json; charset=utf-8", collect(id))
        } catch (e: Exception) {
            Log.w("FlutterLookin", "采集失败", e)
            unavailable(e.message ?: "采集失败，请刷新")
        }
    }

    fun collect(id: String?): String {
        check(busy.compareAndSet(false, true)) { "正在采集，请稍后刷新" }
        return try {
            val targets = onMain { views.current() }
            val target = targets.firstOrNull { it.isolate == id } ?: targets.firstOrNull()
                ?: error("未找到前台 FlutterView，请打开 Flutter 页面后刷新")
            val data = Inspector.capture(target)
            FlutterLookinPlugin.flutterRootNodeWidgetName?.trim()?.takeIf { it.isNotEmpty() }?.let {
                Inspector.selectRoot(data, it)
            }
            check(onMain { target in views.current() }) { "前台引擎已切换，请刷新" }
            data.put("engine", target.isolate)
            data.put("engines", org.json.JSONArray(targets.map { it.isolate }))
            data.toString()
        } finally {
            busy.set(false)
        }
    }

    private fun unavailable(message: String) =
        newFixedLengthResponse(Response.Status.SERVICE_UNAVAILABLE, "text/plain; charset=utf-8", message)
}
