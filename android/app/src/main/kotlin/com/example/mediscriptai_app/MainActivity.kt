package com.example.mediscriptai_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException

class MainActivity : FlutterActivity() {
    private data class PendingExport(val bytes: ByteArray, val result: MethodChannel.Result)

    private val exportRequestCode = 6063
    private var pendingExport: PendingExport? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mediscript/report_export")
            .setMethodCallHandler { call, result ->
                if (call.method != "save") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.argument<ByteArray>("bytes")
                val filename = call.argument<String>("filename")
                if (bytes == null || filename == null || pendingExport != null) {
                    result.error("export_unavailable", "Cannot start the PDF export.", null)
                    return@setMethodCallHandler
                }
                pendingExport = PendingExport(bytes, result)
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/pdf"
                    putExtra(Intent.EXTRA_TITLE, filename)
                }
                try {
                    startActivityForResult(intent, exportRequestCode)
                } catch (_: ActivityNotFoundException) {
                    pendingExport = null
                    result.error("picker_unavailable", "No PDF destination is available.", null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != exportRequestCode) return
        val export = pendingExport ?: return
        pendingExport = null
        if (resultCode != Activity.RESULT_OK) {
            export.result.success(false)
            return
        }
        val destination = data?.data
        if (destination == null) {
            export.result.error("save_failed", "Could not open the PDF destination.", null)
            return
        }
        saveReport(destination, export)
    }

    private fun saveReport(destination: Uri, export: PendingExport) {
        Thread {
            try {
                val stream = contentResolver.openOutputStream(destination)
                    ?: throw IOException("Unable to open export destination")
                stream.use { it.write(export.bytes) }
                runOnUiThread { export.result.success(true) }
            } catch (_: IOException) {
                runOnUiThread {
                    export.result.error("save_failed", "Could not write the PDF.", null)
                }
            } catch (_: SecurityException) {
                runOnUiThread {
                    export.result.error("save_failed", "Could not write the PDF.", null)
                }
            }
        }.start()
    }
}
