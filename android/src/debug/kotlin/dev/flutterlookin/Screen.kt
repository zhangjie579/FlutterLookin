package dev.flutterlookin

import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.SurfaceView
import io.flutter.embedding.android.FlutterImageView
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.android.FlutterTextureView

internal object Screen {
    fun capture(target: Target): Bitmap? {
        val view = target.view
        check(view.attachedFlutterEngine === target.engine && view.isShown)
        val base = target.engine.renderer.bitmap ?: return null
        val children = (0 until view.childCount).map(view::getChildAt)
        // Texture-layer platform views already appear in the renderer. Hybrid
        // composition inserts native wrappers and Flutter overlays in z order.
        if (target.covers.isEmpty() && children.none { it.isShown && it !is FlutterSurfaceView &&
                    it !is FlutterTextureView && it !is FlutterImageView }) return base
        val result = base.copy(Bitmap.Config.ARGB_8888, true)
        base.recycle()
        val canvas = Canvas(result)
        canvas.scale(result.width.toFloat()/view.width, result.height.toFloat()/view.height)
        for (child in children) {
            if (!child.isShown || child is SurfaceView || child is FlutterTextureView) continue
            canvas.save()
            canvas.translate(child.left.toFloat(), child.top.toFloat())
            canvas.concat(child.matrix)
            child.draw(canvas)
            canvas.restore()
        }
        val mask = android.graphics.Paint().apply { color = android.graphics.Color.DKGRAY }
        for (rect in target.covers) canvas.drawRect(rect, mask)
        return result
    }
}
