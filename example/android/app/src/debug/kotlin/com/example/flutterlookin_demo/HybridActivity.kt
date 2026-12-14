package com.example.flutterlookin_demo

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Debug fixture: two live engines, a cached detach/reattach and native occlusion. */
class HybridActivity : Activity() {
    private val engines = mutableListOf<FlutterEngine>()
    private val views = mutableListOf<FlutterView>()

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val frame = FrameLayout(this)
        val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val controls = LinearLayout(this)
        column.addView(controls)
        frame.addView(column)
        setContentView(frame)
        for (label in listOf("A","B")) {
            val engine = FlutterEngine(this)
            engines.add(engine)
            FlutterEngineCache.getInstance().put("demo-$label", engine)
            engine.platformViewsControllerDelegator.attach(this, engine.renderer, engine.dartExecutor)
            engine.platformViewsController.registry.registerViewFactory("demo/native", BadgeFactory())
            engine.navigationChannel.setInitialRoute("/$label")
            val view = FlutterView(this)
            views.add(view)
            column.addView(view, LinearLayout.LayoutParams(-1,0,1f))
            view.attachToFlutterEngine(engine)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
        controls.addView(Button(this).apply {
            text = "Cache B"
            setOnClickListener {
                val b = views.last()
                if (b.attachedFlutterEngine != null) {
                    b.detachFromFlutterEngine()
                    b.visibility = View.GONE
                } else {
                    b.visibility = View.VISIBLE
                    b.attachToFlutterEngine(FlutterEngineCache.getInstance().get("demo-B")!!)
                }
            }
        })
        controls.addView(Button(this).apply {
            text = "Native cover"
            setOnClickListener {
                frame.addView(TextView(this@HybridActivity).apply {
                    text = "Native page · tap to return"
                    setBackgroundColor(Color.WHITE)
                    gravity = Gravity.CENTER
                    setOnClickListener { frame.removeView(this) }
                }, FrameLayout.LayoutParams(-1,-1))
            }
        })
        controls.addView(Button(this).apply {
            text = "Partial"
            setOnClickListener {
                frame.addView(TextView(this@HybridActivity).apply {
                    setBackgroundColor(Color.WHITE)
                    setOnClickListener { frame.removeView(this) }
                }, FrameLayout.LayoutParams(frame.width / 3, -1, Gravity.START))
            }
        })
    }

    override fun onResume() {
        super.onResume()
        engines.forEach { it.lifecycleChannel.appIsResumed() }
    }

    override fun onPause() {
        engines.forEach { it.lifecycleChannel.appIsInactive() }
        super.onPause()
    }

    override fun onDestroy() {
        views.forEach { if (it.attachedFlutterEngine != null) it.detachFromFlutterEngine() }
        for (label in listOf("A","B")) FlutterEngineCache.getInstance().remove("demo-$label")
        engines.forEach { it.platformViewsController.detach(); it.platformViewsController2.detach(); it.destroy() }
        super.onDestroy()
    }
}

private class BadgeFactory : PlatformViewFactory(null) {
    override fun create(context: Context, id: Int, args: Any?) = object : PlatformView {
        private val badge = TextView(context).apply {
            text = "Android PlatformView"
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.rgb(12, 122, 106))
        }
        override fun getView(): View = badge
        override fun dispose() {}
    }
}
