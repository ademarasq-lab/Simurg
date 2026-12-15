package com.simurg.app

import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private lateinit var meshTransport: SimurgNearbyTransport

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        meshTransport = SimurgNearbyTransport(
            context = applicationContext,
            onPeerConnected = { peerId ->
                mainHandler.post { eventSink?.success(mapOf("type" to "peer_connected", "peerId" to peerId)) }
            },
            onPeerDisconnected = { peerId ->
                mainHandler.post { eventSink?.success(mapOf("type" to "peer_disconnected", "peerId" to peerId)) }
            },
            onFrameReceived = { peerId, bytes ->
                mainHandler.post {
                    eventSink?.success(mapOf("type" to "frame", "peerId" to peerId, "frame" to bytes))
                }
            }
        )

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "simurg.native/mesh_frames")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "simurg.native/hardware")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "wrapKey" -> {
                            val key = call.arguments as ByteArray
                            result.success(SimurgStrongBoxVault.wrapKey(key))
                        }
                        "unwrapKey" -> {
                            val blob = call.arguments as ByteArray
                            result.success(SimurgStrongBoxVault.unwrapKey(blob))
                        }
                        "destroyHardwareKey" -> {
                            SimurgStrongBoxVault.destroyHardwareKey()
                            result.success(null)
                        }
                        "startMesh" -> {
                            val token = call.arguments as String
                            meshTransport.start(token)
                            result.success(null)
                        }
                        "sendMeshFrame" -> {
                            val peerId = call.argument<String>("peerId")!!
                            val frame = call.argument<ByteArray>("frame")!!
                            meshTransport.sendFrame(peerId, frame)
                            result.success(null)
                        }
                        "stopMesh" -> {
                            meshTransport.stop()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("NATIVE_HW_ERR", e.message, null)
                }
            }
    }

    override fun onDestroy() {
        if (::meshTransport.isInitialized) {
            meshTransport.stop()
        }
        super.onDestroy()
    }
}
