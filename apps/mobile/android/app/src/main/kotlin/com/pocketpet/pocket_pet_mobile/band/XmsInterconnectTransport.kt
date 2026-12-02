package com.pocketpet.pocket_pet_mobile.band

import android.content.Context
import android.util.Log
import com.pocketpet.pocket_pet_mobile.NativeFileLogger
import java.lang.reflect.Method
import java.lang.reflect.Proxy

/**
 * 小米官方穿戴互联 SDK（xms-wearable-lib）适配实现。
 *
 * 采用运行时类路径探测与动态代理封装 com.xiaomi.xms.wearable.Wearable：
 * 1. 当 libs/ 放入官方 xms-wearable-lib*.aar 时自动激活，调用 NodeApi / AuthApi / MessageApi；
 * 2. 兼容不同小版本 AAR 的 sendMessage 参数签名，并在单包超过 2048 字节时硬拦截防 BLE 断帧；
 * 3. 无 AAR 时由 XiaomiBandBridge 工厂降级为 StubBandTransport，同时本文件仍全程参与 Kotlin 编译校验。
 */
class XmsInterconnectTransport(private val appContext: Context) : BandTransport {

    override val isSdkAvailable: Boolean
        get() = isWearableSdkPresent()

    @Volatile
    private var inboundListener: BandInboundListener? = null

    @Volatile
    private var messageListenerProxy: Any? = null

    @Volatile
    private var subscribedNodeId: String? = null

    @Volatile
    private var state: BandConnectionSnapshot = BandConnectionSnapshot(
        status = if (isSdkAvailable) BandConnectionStatus.DISCONNECTED else BandConnectionStatus.SDK_UNAVAILABLE,
        sdkAvailable = isSdkAvailable
    )

    override fun getConnectionState(): BandConnectionSnapshot = state

    override fun start(listener: BandInboundListener) {
        inboundListener = listener
        if (!isSdkAvailable) {
            state = BandConnectionSnapshot(
                status = BandConnectionStatus.SDK_UNAVAILABLE,
                sdkAvailable = false,
                lastError = StubBandTransport.SDK_MISSING_HINT
            )
            return
        }
        refreshConnection(null)
    }

    override fun stop() {
        val prevNodeId = subscribedNodeId
        val prevProxy = messageListenerProxy
        subscribedNodeId = null
        messageListenerProxy = null
        inboundListener = null

        if (prevNodeId != null && prevProxy != null && isSdkAvailable) {
            runCatching {
                val messageApi = getWearableApi("getMessageApi") ?: return
                invokeOptionalMethod(messageApi, "removeListener", prevNodeId)
                    ?: invokeOptionalMethod(messageApi, "removeListener", prevNodeId, prevProxy)
                    ?: invokeOptionalMethod(messageApi, "removeListener", prevProxy)
            }
        }
    }

    override fun refreshConnection(onComplete: ((BandConnectionSnapshot) -> Unit)?) {
        if (!isSdkAvailable) {
            val unavailable = BandConnectionSnapshot(
                status = BandConnectionStatus.SDK_UNAVAILABLE,
                sdkAvailable = false,
                lastError = StubBandTransport.SDK_MISSING_HINT
            )
            state = unavailable
            onComplete?.invoke(unavailable)
            return
        }

        runCatching {
            val nodeApi = getWearableApi("getNodeApi")
                ?: error("无法获取 Wearable.getNodeApi")
            val task = nodeApi.javaClass.getMethod("getConnectedNodes").invoke(nodeApi)
                ?: error("getConnectedNodes 返回空 Task")
            attachTaskCallbacks(
                task = task,
                onSuccess = { rawNodes ->
                    handleConnectedNodes(rawNodes, requestPermissionIfNeeded = false, onComplete = onComplete)
                },
                onFailure = { err ->
                    updateState(
                        status = BandConnectionStatus.DISCONNECTED,
                        nodeId = null,
                        nodeName = null,
                        lastError = err.message ?: "未检测到已连接小米手环"
                    )
                    onComplete?.invoke(state)
                }
            )
        }.onFailure { err ->
            updateState(
                status = BandConnectionStatus.DISCONNECTED,
                nodeId = null,
                nodeName = null,
                lastError = err.message ?: "检测手环节点失败"
            )
            onComplete?.invoke(state)
        }
    }

    override fun requestAuth(onComplete: ((BandConnectionSnapshot) -> Unit)?) {
        if (!isSdkAvailable) {
            val unavailable = BandConnectionSnapshot(
                status = BandConnectionStatus.SDK_UNAVAILABLE,
                sdkAvailable = false,
                lastError = StubBandTransport.SDK_MISSING_HINT
            )
            state = unavailable
            onComplete?.invoke(unavailable)
            return
        }

        runCatching {
            val nodeApi = getWearableApi("getNodeApi")
                ?: error("无法获取 Wearable.getNodeApi")
            val task = nodeApi.javaClass.getMethod("getConnectedNodes").invoke(nodeApi)
                ?: error("getConnectedNodes 返回空 Task")
            attachTaskCallbacks(
                task = task,
                onSuccess = { rawNodes ->
                    handleConnectedNodes(rawNodes, requestPermissionIfNeeded = true, onComplete = onComplete)
                },
                onFailure = { err ->
                    updateState(
                        status = BandConnectionStatus.DISCONNECTED,
                        nodeId = null,
                        nodeName = null,
                        lastError = err.message ?: "请先在小米运动健康中连接小米手环"
                    )
                    onComplete?.invoke(state)
                }
            )
        }.onFailure { err ->
            updateState(
                status = BandConnectionStatus.DISCONNECTED,
                nodeId = null,
                nodeName = null,
                lastError = err.message ?: "申请手环互联授权失败"
            )
            onComplete?.invoke(state)
        }
    }

    override fun sendPacket(payloadJson: String): Boolean {
        val nodeId = state.nodeId
        if (!state.isConnected || nodeId.isNullOrBlank()) {
            return false
        }
        val bytes = payloadJson.toByteArray(Charsets.UTF_8)
        if (bytes.size > MAX_PACKET_BYTES) {
            updateState(
                status = state.status,
                nodeId = state.nodeId,
                nodeName = state.nodeName,
                lastError = "手环报文超过 ${MAX_PACKET_BYTES} B 上限（实际 ${bytes.size} B）"
            )
            return false
        }

        return runCatching {
            val messageApi = getWearableApi("getMessageApi")
                ?: error("无法获取 Wearable.getMessageApi")
            val sendTask = invokeOptionalMethod(messageApi, "sendMessage", nodeId, bytes)
                ?: invokeOptionalMethod(messageApi, "sendMessage", nodeId, DEFAULT_MESSAGE_PATH, bytes)
                ?: error("未匹配到 MessageApi.sendMessage 签名")
            attachTaskCallbacks(
                task = sendTask,
                onSuccess = {
                    logInfo("MessageApi.sendMessage 成功: nodeId=$nodeId bytes=${bytes.size}")
                    state = state.copy(
                        lastSyncAt = System.currentTimeMillis(),
                        lastError = null
                    )
                },
                onFailure = { err ->
                    logWarn("MessageApi.sendMessage 失败: nodeId=$nodeId err=${err.javaClass.simpleName}: ${err.message}")
                    state = state.copy(
                        lastError = formatXmsError(err, state.nodeName, "手环报文下发失败")
                    )
                }
            )
            true
        }.getOrElse { err ->
            state = state.copy(lastError = err.message ?: "手环报文下发异常")
            false
        }
    }

    private fun handleConnectedNodes(
        rawNodes: Any?,
        requestPermissionIfNeeded: Boolean,
        onComplete: ((BandConnectionSnapshot) -> Unit)?
    ) {
        val nodes = rawNodes as? List<*> ?: emptyList<Any>()
        val firstNode = nodes.firstOrNull()
        if (firstNode == null) {
            updateState(
                status = BandConnectionStatus.DISCONNECTED,
                nodeId = null,
                nodeName = null,
                lastError = "未发现已连接的小米手环节点"
            )
            onComplete?.invoke(state)
            return
        }

        val nodeId = readNodeProperty(firstNode, "id", "getId")?.trim()
        val nodeName = readNodeProperty(firstNode, "name", "getName")?.trim()?.takeIf { it.isNotEmpty() }
            ?: "小米手环"
        if (nodeId.isNullOrBlank()) {
            updateState(
                status = BandConnectionStatus.DISCONNECTED,
                nodeId = null,
                nodeName = null,
                lastError = "手环节点缺少有效 ID"
            )
            onComplete?.invoke(state)
            return
        }

        checkOrRequestPermission(
            nodeId = nodeId,
            nodeName = nodeName,
            requestIfMissing = requestPermissionIfNeeded,
            onComplete = onComplete
        )
    }

    private fun checkOrRequestPermission(
        nodeId: String,
        nodeName: String,
        requestIfMissing: Boolean,
        onComplete: ((BandConnectionSnapshot) -> Unit)?
    ) {
        runCatching {
            val authApi = getWearableApi("getAuthApi")
            val deviceManagerPerm = resolveDeviceManagerPermission()
            if (authApi == null || deviceManagerPerm == null) {
                attachMessageListener(nodeId)
                updateState(
                    status = BandConnectionStatus.CONNECTED,
                    nodeId = nodeId,
                    nodeName = nodeName,
                    lastError = null
                )
                onComplete?.invoke(state)
                return
            }

            val checkTask = invokeOptionalMethod(authApi, "checkPermission", nodeId, deviceManagerPerm)
            if (checkTask == null) {
                attachMessageListener(nodeId)
                updateState(
                    status = BandConnectionStatus.CONNECTED,
                    nodeId = nodeId,
                    nodeName = nodeName,
                    lastError = null
                )
                onComplete?.invoke(state)
                return
            }

            attachTaskCallbacks(
                task = checkTask,
                onSuccess = { grantedObj ->
                    val granted = grantedObj as? Boolean ?: false
                    if (granted) {
                        attachMessageListener(nodeId)
                        updateState(
                            status = BandConnectionStatus.CONNECTED,
                            nodeId = nodeId,
                            nodeName = nodeName,
                            lastError = null
                        )
                        onComplete?.invoke(state)
                    } else if (requestIfMissing) {
                        requestDeviceManagerPermission(authApi, nodeId, nodeName, deviceManagerPerm, onComplete)
                    } else {
                        updateState(
                            status = BandConnectionStatus.UNAUTHORIZED,
                            nodeId = nodeId,
                            nodeName = nodeName,
                            lastError = "尚未授予小米手环互联权限（Permission.DEVICE_MANAGER）"
                        )
                        onComplete?.invoke(state)
                    }
                },
                onFailure = { err ->
                    updateState(
                        status = BandConnectionStatus.UNAUTHORIZED,
                        nodeId = nodeId,
                        nodeName = nodeName,
                        lastError = formatXmsError(err, nodeName, "检查手环互联权限失败")
                    )
                    onComplete?.invoke(state)
                }
            )
        }.onFailure { err ->
            updateState(
                status = BandConnectionStatus.UNAUTHORIZED,
                nodeId = nodeId,
                nodeName = nodeName,
                lastError = err.message ?: "手环权限校验异常"
            )
            onComplete?.invoke(state)
        }
    }

    private fun requestDeviceManagerPermission(
        authApi: Any,
        nodeId: String,
        nodeName: String,
        deviceManagerPerm: Any,
        onComplete: ((BandConnectionSnapshot) -> Unit)?
    ) {
        val permArray = java.lang.reflect.Array.newInstance(deviceManagerPerm.javaClass, 1)
        java.lang.reflect.Array.set(permArray, 0, deviceManagerPerm)
        val reqTask = invokeOptionalMethod(authApi, "requestPermission", nodeId, permArray)
            ?: invokeOptionalMethod(authApi, "requestPermission", nodeId, deviceManagerPerm)
        if (reqTask == null) {
            updateState(
                status = BandConnectionStatus.UNAUTHORIZED,
                nodeId = nodeId,
                nodeName = nodeName,
                lastError = "未匹配到 AuthApi.requestPermission 方法"
            )
            onComplete?.invoke(state)
            return
        }
        attachTaskCallbacks(
            task = reqTask,
            onSuccess = {
                attachMessageListener(nodeId)
                updateState(
                    status = BandConnectionStatus.CONNECTED,
                    nodeId = nodeId,
                    nodeName = nodeName,
                    lastError = null
                )
                onComplete?.invoke(state)
            },
            onFailure = { err ->
                updateState(
                    status = BandConnectionStatus.UNAUTHORIZED,
                    nodeId = nodeId,
                    nodeName = nodeName,
                    lastError = formatXmsError(err, nodeName, "用户未批准小米手环互联授权")
                )
                onComplete?.invoke(state)
            }
        )
    }

    private fun attachMessageListener(nodeId: String) {
        if (subscribedNodeId == nodeId && messageListenerProxy != null) return
        val messageApi = getWearableApi("getMessageApi") ?: return
        val listenerClass = runCatching {
            Class.forName(CLASS_ON_MESSAGE_RECEIVED_LISTENER)
        }.getOrNull() ?: return

        val proxy = Proxy.newProxyInstance(
            listenerClass.classLoader,
            arrayOf(listenerClass)
        ) { _, method, args ->
            if (method.name == "onMessageReceived" && args != null) {
                val (fromNode, rawBytes) = extractMessageArgs(nodeId, args)
                if (rawBytes != null && rawBytes.isNotEmpty()) {
                    logInfo("收到手环上行报文: fromNode=$fromNode bytes=${rawBytes.size}")
                    inboundListener?.onInboundMessage(fromNode, String(rawBytes, Charsets.UTF_8))
                }
            }
            null
        }

        val addTask = invokeOptionalMethod(messageApi, "addListener", nodeId, proxy)
            ?: invokeOptionalMethod(messageApi, "addListener", proxy)
        if (addTask != null) {
            subscribedNodeId = nodeId
            messageListenerProxy = proxy
            attachTaskCallbacks(
                task = addTask,
                onSuccess = {
                    logInfo("MessageApi.addListener 成功: nodeId=$nodeId")
                },
                onFailure = { err ->
                    logWarn("MessageApi.addListener 失败: nodeId=$nodeId, err=${err.javaClass.simpleName}: ${err.message}")
                    if (subscribedNodeId == nodeId) {
                        subscribedNodeId = null
                        messageListenerProxy = null
                    }
                    state = state.copy(lastError = formatXmsError(err, state.nodeName, "手环消息监听注册失败"))
                }
            )
        }
    }

    private fun extractMessageArgs(fallbackNodeId: String, args: Array<Any?>): Pair<String, ByteArray?> {
        if (args.size >= 2 && args[0] is String && args[1] is ByteArray) {
            return (args[0] as String) to (args[1] as ByteArray)
        }
        val first = args.firstOrNull() ?: return fallbackNodeId to null
        if (first is ByteArray) {
            return fallbackNodeId to first
        }
        val eventNode = readNodeProperty(first, "sourceNodeId", "getSourceNodeId") ?: fallbackNodeId
        val data = runCatching { first.javaClass.getMethod("getData").invoke(first) as? ByteArray }
            .getOrNull()
        return eventNode to data
    }

    private fun updateState(
        status: String,
        nodeId: String?,
        nodeName: String?,
        lastError: String?
    ) {
        logInfo("手环连接状态变更: status=$status node=${nodeName ?: "-"} id=${nodeId ?: "-"} err=${lastError ?: "none"}")
        state = state.copy(
            status = status,
            sdkAvailable = true,
            nodeId = nodeId,
            nodeName = nodeName,
            lastError = lastError
        )
    }

    private fun logInfo(message: String) {
        runCatching { Log.i(TAG, message) }
        NativeFileLogger.info("band", message)
    }

    private fun logWarn(message: String) {
        runCatching { Log.w(TAG, message) }
        NativeFileLogger.warn("band", message)
    }

    /** 将小米官方 XMS SDK 英文异常映射为清晰可操作的中文诊断提示 */
    private fun formatXmsError(err: Throwable, nodeName: String?, fallback: String): String {
        val simpleName = err.javaClass.simpleName
        val raw = err.message.orEmpty()
        val label = nodeName?.takeIf { it.isNotBlank() } ?: "小米手环"
        return when {
            simpleName.contains("AppNotInstalled") || raw.contains("app not installed", ignoreCase = true) ->
                "已发现$label，但手环端尚未安装「口袋桌宠」快应用（.rpk），请先侧载 pocket-pet-band.rpk 到手环后再重试。"
            simpleName.contains("SignatureVerifyFailed") || raw.contains("signature", ignoreCase = true) ->
                "手环端快应用与手机端签名证书不一致，请用同源签名重新打包并安装 pocket-pet-band.rpk。"
            simpleName.contains("PermissionDenied") || raw.contains("permission denied", ignoreCase = true) ->
                "尚未授予$label 互联权限（DEVICE_MANAGER），请点「检测并授权手环」并在小米运动健康中允许。"
            simpleName.contains("DeviceDisconnected") || raw.contains("disconnect", ignoreCase = true) ->
                "$label 已断开蓝牙连接，请确认小米运动健康中设备在线。"
            raw.isNotBlank() -> raw
            else -> fallback
        }
    }

    private fun getWearableApi(methodName: String): Any? {
        val wearableClass = Class.forName(CLASS_WEARABLE)
        val method = wearableClass.getMethod(methodName, Context::class.java)
        return method.invoke(null, appContext)
    }

    private fun resolveDeviceManagerPermission(): Any? {
        return runCatching {
            val permClass = Class.forName(CLASS_PERMISSION)
            permClass.getField("DEVICE_MANAGER").get(null)
        }.getOrNull()
    }

    private fun readNodeProperty(target: Any, fieldName: String, getterName: String): String? {
        val getterVal = runCatching { target.javaClass.getMethod(getterName).invoke(target) as? String }
            .getOrNull()
        if (!getterVal.isNullOrBlank()) return getterVal
        return runCatching {
            val field = target.javaClass.getField(fieldName)
            field.get(target) as? String
        }.getOrNull()
    }

    private fun attachTaskCallbacks(
        task: Any,
        onSuccess: (Any?) -> Unit,
        onFailure: (Throwable) -> Unit
    ) {
        val successClass = runCatching { Class.forName(CLASS_ON_SUCCESS_LISTENER) }.getOrNull()
        val failureClass = runCatching { Class.forName(CLASS_ON_FAILURE_LISTENER) }.getOrNull()
        if (successClass != null) {
            val successProxy = Proxy.newProxyInstance(
                successClass.classLoader,
                arrayOf(successClass)
            ) { _, method, args ->
                if (method.name == "onSuccess") {
                    onSuccess(args?.firstOrNull())
                }
                null
            }
            invokeOptionalMethod(task, "addOnSuccessListener", successProxy)
        }
        if (failureClass != null) {
            val failureProxy = Proxy.newProxyInstance(
                failureClass.classLoader,
                arrayOf(failureClass)
            ) { _, method, args ->
                if (method.name == "onFailure") {
                    val err = args?.firstOrNull() as? Throwable ?: RuntimeException("XMS Task 失败")
                    onFailure(err)
                }
                null
            }
            invokeOptionalMethod(task, "addOnFailureListener", failureProxy)
        }
    }

    private fun invokeOptionalMethod(target: Any, name: String, vararg args: Any): Any? {
        val candidate: Method = target.javaClass.methods.firstOrNull { method ->
            method.name == name &&
                method.parameterTypes.size == args.size &&
                method.parameterTypes.indices.all { idx ->
                    isAssignable(method.parameterTypes[idx], args[idx].javaClass)
                }
        } ?: return null
        return candidate.invoke(target, *args)
    }

    private fun isAssignable(paramType: Class<*>, argType: Class<*>): Boolean {
        if (paramType.isAssignableFrom(argType)) return true
        return when (paramType) {
            java.lang.Boolean.TYPE -> argType == java.lang.Boolean::class.java
            java.lang.Integer.TYPE -> argType == java.lang.Integer::class.java
            java.lang.Long.TYPE -> argType == java.lang.Long::class.java
            else -> false
        }
    }

    companion object {
        private const val TAG = "PocketPetBand"
        const val MAX_PACKET_BYTES = 2048
        private const val DEFAULT_MESSAGE_PATH = "/pocketpet/band"
        private const val CLASS_WEARABLE = "com.xiaomi.xms.wearable.Wearable"
        private const val CLASS_PERMISSION = "com.xiaomi.xms.wearable.auth.Permission"
        private const val CLASS_ON_MESSAGE_RECEIVED_LISTENER =
            "com.xiaomi.xms.wearable.message.OnMessageReceivedListener"
        private const val CLASS_ON_SUCCESS_LISTENER = "com.xiaomi.xms.wearable.tasks.OnSuccessListener"
        private const val CLASS_ON_FAILURE_LISTENER = "com.xiaomi.xms.wearable.tasks.OnFailureListener"

        fun isWearableSdkPresent(): Boolean {
            return runCatching {
                Class.forName(CLASS_WEARABLE)
                true
            }.getOrDefault(false)
        }
    }
}
