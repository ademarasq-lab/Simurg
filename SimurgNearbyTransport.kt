package com.simurg.app

import android.content.Context
import com.google.android.gms.nearby.Nearby
import com.google.android.gms.nearby.connection.*
import java.util.concurrent.ConcurrentHashMap

class SimurgNearbyTransport(
    context: Context,
    private val onPeerConnected: (String) -> Unit,
    private val onPeerDisconnected: (String) -> Unit,
    private val onFrameReceived: (String, ByteArray) -> Unit
) {
    private val client: ConnectionsClient = Nearby.getConnectionsClient(context)
    private val serviceId = "com.simurg.mesh.v1"
    private val strategy = Strategy.P2P_CLUSTER

    private val connectedEndpoints = ConcurrentHashMap<String, String>()
    private val tokenToEndpoint = ConcurrentHashMap<String, String>()
    private var localTokenHex: String = ""

    private val payloadCallback = object : PayloadCallback() {
        override fun onPayloadReceived(endpointId: String, payload: Payload) {
            if (payload.type == Payload.Type.BYTES) {
                val bytes = payload.asBytes() ?: return
                val peerToken = connectedEndpoints[endpointId] ?: endpointId
                onFrameReceived(peerToken, bytes)
            }
        }
        override fun onPayloadTransferUpdate(endpointId: String, update: PayloadTransferUpdate) {}
    }

    private val connectionLifecycleCallback = object : ConnectionLifecycleCallback() {
        override fun onConnectionInitiated(endpointId: String, info: ConnectionInfo) {
            connectedEndpoints[endpointId] = info.endpointName
            tokenToEndpoint[info.endpointName] = endpointId
            client.acceptConnection(endpointId, payloadCallback)
        }

        override fun onConnectionResult(endpointId: String, resolution: ConnectionResolution) {
            val token = connectedEndpoints[endpointId] ?: return
            if (resolution.status.isSuccess) {
                onPeerConnected(token)
            } else {
                connectedEndpoints.remove(endpointId)
                tokenToEndpoint.remove(token)
            }
        }

        override fun onDisconnected(endpointId: String) {
            val token = connectedEndpoints.remove(endpointId) ?: return
            tokenToEndpoint.remove(token)
            onPeerDisconnected(token)
        }
    }

    private val endpointDiscoveryCallback = object : EndpointDiscoveryCallback() {
        override fun onEndpointFound(endpointId: String, info: DiscoveredEndpointInfo) {
            if (localTokenHex < info.endpointName) {
                client.requestConnection(localTokenHex, endpointId, connectionLifecycleCallback)
            }
        }
        override fun onEndpointLost(endpointId: String) {}
    }

    fun start(ephemeralTokenHex: String) {
        stop()
        localTokenHex = ephemeralTokenHex
        val advOptions = AdvertisingOptions.Builder().setStrategy(strategy).build()
        val discOptions = DiscoveryOptions.Builder().setStrategy(strategy).build()
        client.startAdvertising(localTokenHex, serviceId, connectionLifecycleCallback, advOptions)
        client.startDiscovery(serviceId, endpointDiscoveryCallback, discOptions)
    }

    fun sendFrame(peerTokenHex: String, frame: ByteArray) {
        val endpointId = tokenToEndpoint[peerTokenHex] ?: return
        client.sendPayload(endpointId, Payload.fromBytes(frame))
    }

    fun stop() {
        client.stopAdvertising()
        client.stopDiscovery()
        client.stopAllEndpoints()
        connectedEndpoints.clear()
        tokenToEndpoint.clear()
    }
}
