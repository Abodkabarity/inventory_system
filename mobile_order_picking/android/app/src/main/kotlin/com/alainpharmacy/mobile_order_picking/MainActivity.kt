package com.alainpharmacy.mobile_order_picking

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var updater: AndroidAppUpdater? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        updater = AndroidAppUpdater(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onPostResume() {
        super.onPostResume()
        updater?.resume()
    }

    override fun onPause() {
        updater?.pause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updater?.close()
        updater = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
