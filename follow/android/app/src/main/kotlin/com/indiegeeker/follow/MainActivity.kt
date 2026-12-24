package com.indiegeeker.follow

import android.graphics.drawable.ColorDrawable
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WINDOW_CHANNEL)
            .setMethodCallHandler { call, result ->
                val color = (call.arguments as? Number)?.toInt()
                if (call.method != "setBackgroundColor") {
                    result.notImplemented()
                } else if (color == null) {
                    result.error("invalid_color", "Expected an ARGB color", null)
                } else {
                    window.setBackgroundDrawable(ColorDrawable(color))
                    result.success(null)
                }
            }
    }

    private companion object {
        const val WINDOW_CHANNEL = "com.indiegeeker.follow/window"
    }
}
