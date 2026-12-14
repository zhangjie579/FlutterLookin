package dev.flutterlookin

import org.java_websocket.client.WebSocketClient
import org.java_websocket.handshake.ServerHandshake
import org.json.JSONObject
import java.io.Closeable
import java.net.URI
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** One in-flight RPC at a time, scoped to a single snapshot and isolate. */
internal class VmSession(target: Target) : Closeable {
    private val isolate = target.isolate
    private val replies = LinkedBlockingQueue<JSONObject>()
    private var serial = 0
    private val socket: WebSocketClient

    init {
        val base = URI(target.uri)
        require(base.host in listOf("127.0.0.1", "localhost", "[::1]")) { "仅支持本机 VM Service" }
        val endpoint = URI("ws", base.authority, base.path.trimEnd('/') + "/ws", null, null)
        socket = object : WebSocketClient(endpoint) {
            override fun onOpen(handshake: ServerHandshake) {}
            override fun onMessage(message: String) {
                val reply = JSONObject(message)
                if (reply.has("id")) replies.offer(reply)
            }
            override fun onClose(code: Int, reason: String, remote: Boolean) {
                replies.offer(JSONObject().put("failure", "VM 连接已关闭 ($code)"))
            }
            override fun onError(error: Exception) {
                replies.offer(JSONObject().put("failure", error.javaClass.simpleName))
            }
        }
        if (!socket.connectBlocking(5, TimeUnit.SECONDS)) {
            socket.close()
            error("无法连接本机 VM Service")
        }
    }

    fun call(method: String, vararg args: Pair<String, Any>): JSONObject {
        val params = JSONObject().put("isolateId", isolate)
        for ((key, value) in args) params.put(key, value)
        socket.send(JSONObject().put("jsonrpc", "2.0").put("id", ++serial)
            .put("method", method).put("params", params).toString())
        val reply = replies.poll(12, TimeUnit.SECONDS) ?: error("$method 请求超时")
        if (reply.has("failure")) error(reply.getString("failure"))
        check(reply.getInt("id") == serial) { "VM 响应序号不匹配" }
        if (reply.has("error")) error("$method: " + reply.getJSONObject("error").toString().take(500))
        return reply.getJSONObject("result")
    }

    override fun close() { socket.close() }
}
