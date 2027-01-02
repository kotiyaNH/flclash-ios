import Foundation
import os

// MARK: - Concord C ABI 声明
//
// 与上游 concord-net/concord @ 7305c410cbba7d09e75aef7f9e74c8cf85f375c3 对齐：
// - bins/ios/src/abi.rs：concord_start / concord_memory_pressure（ConcordIosOptions）
// - crates/ffi/src/abi.rs：concord_open_callback / concord_send / concord_close /
//   concord_adopt_fd（concord_open 是 Dart port 版，iOS 宿主不用）
// 链接方式：扩展 target 链接 libconcord_ios.a（staticlib），符号用 @_silgen_name
// 直接声明，不需要 bridging header。Rust `bool` 即 C `_Bool`，`usize` 即 64 位 Int。

/// `ConcordIosOptions` 的 C 布局：u32 worker_threads（偏移 0）、
/// u64 memory_limit（偏移 8）、u64 memory_safety_margin（偏移 16），共 24 字节。
/// 字段为 0 表示用核心 iOS profile 的默认值（2 个 worker、内存上限 44 MiB、
/// 安全余量 6 MiB）。宿主显式传 worker（自动按核数封顶 4，见
/// PacketTunnelProvider.resolveWorkerThreads），内存上限仍 44 MiB 不放大——
/// 扩展约 50MB 杀线，加线程不加内存。Swift struct 布局不保证与 C 一致，
/// 故手工按偏移写缓冲。
struct ConcordIosOptions {
    var workerThreads: UInt32 = 0
    var memoryLimit: UInt64 = 0
    var memorySafetyMargin: UInt64 = 0

    /// 核心只在 concord_start 调用期间读 options，缓冲用完即释放。
    func withCBuffer<T>(_ body: (UnsafeRawPointer) throws -> T) rethrows -> T {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 24, alignment: 8)
        defer { buffer.deallocate() }
        _ = buffer.initializeMemory(as: UInt8.self, repeating: 0)
        buffer.storeBytes(of: workerThreads, toByteOffset: 0, as: UInt32.self)
        buffer.storeBytes(of: memoryLimit, toByteOffset: 8, as: UInt64.self)
        buffer.storeBytes(of: memorySafetyMargin, toByteOffset: 16, as: UInt64.self)
        return try body(UnsafeRawPointer(buffer.baseAddress!))
    }
}

/// 启动核心。进程内只真正启动一次，后续调用只报告是否在跑（options 被忽略）。
/// 返回 0 = 核心在跑，-1 = 启动失败。
@_silgen_name("concord_start")
private func concord_start(_ options: UnsafeRawPointer?) -> Int32

/// 系统内存压力：0 无、2 warning、3 critical（与 core.setPressure 同口径）。
/// 核心未启动时无操作。
@_silgen_name("concord_memory_pressure")
private func concord_memory_pressure(_ level: Int32)

/// 打开一个 JSON-RPC 会话，核心消息经 deliver 回调逐条送达（核心线程上串行调用，
/// 字节只在回调期间有效）。deliver 返回 false 表示宿主已消失，会话随之结束。
/// release 在核心不再持有会话时以 context 调用一次；核心未启动导致返回 0 时立即调用。
@_silgen_name("concord_open_callback")
private func concord_open_callback(
    _ deliver: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int) -> Bool,
    _ context: UnsafeMutableRawPointer?,
    _ release: (@convention(c) (UnsafeMutableRawPointer?) -> Void)?
) -> UInt64

/// 往会话送一条完整消息。返回 1 = 已收，0 = 会话不存在。
@_silgen_name("concord_send")
private func concord_send(_ session: UInt64, _ data: UnsafePointer<UInt8>?, _ len: Int) -> Int32

/// 结束会话，取消它发起的一切。重复关无害。
@_silgen_name("concord_close")
private func concord_close(_ session: UInt64)

/// 把 fd 交给核心，核心负责关闭它。返回句柄，tun.start 以
/// {"kind":"inherited","handle":…} 引用；返回 0 = 核心未启动，fd 已被关闭。
/// 注意：调用即转移所有权，宿主自己的 fd 必须先 dup 一份再交。
@_silgen_name("concord_adopt_fd")
private func concord_adopt_fd(_ fd: Int32) -> UInt64

private func concordDeliver(
    _ context: UnsafeMutableRawPointer?,
    _ data: UnsafePointer<UInt8>?,
    _ len: Int
) -> Bool {
    guard let context else { return false }
    let core = Unmanaged<ConcordCore>.fromOpaque(context).takeUnretainedValue()
    guard let data, len > 0 else { return true }
    core.handleIncoming(Data(bytes: data, count: len))
    return true
}

private func concordRelease(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    Unmanaged<ConcordCore>.fromOpaque(context).release()
}

enum ConcordError: LocalizedError {
    case coreNotStarted
    case sessionOpenFailed
    case sendFailed(method: String)
    case timeout(method: String)
    /// data 为 error.data 原样（kind/issues/fellBack 等），供调用方分支处理。
    case rpc(code: Int, message: String, kind: String?, data: [String: Any]?)
    case badResponse(method: String)
    case tooManyPending(method: String)

    var errorDescription: String? {
        switch self {
        case .coreNotStarted:
            return "Concord 核心启动失败（concord_start 返回 -1）"
        case .sessionOpenFailed:
            return "打开 Concord 会话失败（concord_open_callback 返回 0，核心未启动）"
        case .sendFailed(let method):
            return "向核心发送 \(method) 失败（会话已结束）"
        case .timeout(let method):
            return "核心调用 \(method) 超时"
        case .rpc(_, let message, let kind, let data):
            var text = message
            if let kind, !kind.isEmpty { text += "（\(kind)）" }
            if let issues = data?["issues"] as? [Any], !issues.isEmpty {
                // 带前 5 条 issues 原文：只报条数时真机无从定位是哪条配置坏了。
                text += "，共 \(issues.count) 处配置问题"
                var shown: [String] = []
                for issue in issues.prefix(5) {
                    if let issueText = issue as? String {
                        shown.append(issueText)
                    } else if let issueObject = issue as? [String: Any] {
                        // 常见形状 {path, message} / {code, message}：拼可读原文，
                        // 认不出的形状退回 JSON 原文，不猜字段。
                        var parts: [String] = []
                        if let path = issueObject["path"] as? String, !path.isEmpty {
                            parts.append(path)
                        }
                        if let code = issueObject["code"] as? String, !code.isEmpty {
                            parts.append(code)
                        }
                        if let issueMessage = issueObject["message"] as? String,
                           !issueMessage.isEmpty {
                            parts.append(issueMessage)
                        }
                        if parts.isEmpty,
                           let data = try? JSONSerialization.data(
                               withJSONObject: issueObject, options: [.sortedKeys]),
                           let json = String(data: data, encoding: .utf8) {
                            parts.append(json)
                        }
                        if !parts.isEmpty {
                            shown.append(parts.joined(separator: "："))
                        }
                    } else {
                        shown.append(String(describing: issue))
                    }
                }
                if !shown.isEmpty {
                    text += "：" + shown.joined(separator: "；")
                    if issues.count > shown.count {
                        text += "；…其余 \(issues.count - shown.count) 处略"
                    }
                }
            }
            return text
        case .badResponse(let method):
            return "核心对 \(method) 的响应无法解析"
        case .tooManyPending(let method):
            return "核心在途请求过多，拒绝 \(method)（保护扩展内存）"
        }
    }

    /// RPC 错误的 kind（如 rejected/conflict），非 RPC 错误为 nil。
    var rpcKind: String? {
        if case .rpc(_, _, let kind, _) = self { return kind }
        return nil
    }

    var rpcData: [String: Any]? {
        if case .rpc(_, _, _, let data) = self { return data }
        return nil
    }

    var isTimeout: Bool {
        if case .timeout = self { return true }
        return false
    }
}

/// Concord 核心的 Swift 封装：一个进程级核心 + 一个 JSON-RPC 会话。
///
/// 线程模型：deliver 回调在核心线程上串行到达；所有共享状态用一把 NSLock 保护，
/// continuation 在锁外 resume。call/callStream 可从任意队列并发调用。
final class ConcordCore: @unchecked Sendable {
    static let shared = ConcordCore()

    private let logger = Logger(subsystem: "app.ursamajor7300.green9845.tunnel", category: "concord")
    private let lock = NSLock()

    private var coreStarted = false
    /// 首次真正启动时生效的 worker 数（0 已归一为核心默认 2）。
    /// concord_start 进程内只生效一次，进程复用时后续请求不改变它，
    /// status 回读以此为准，避免把请求值假装成实际值。
    private var startedWorkerThreadsValue: Int?
    private var session: UInt64 = 0
    private var nextRequestID: UInt64 = 0
    /// 等待响应的 unary / stream 首响应，键为请求 id。值为 result 的原始 JSON。
    private var pending: [UInt64: CheckedContinuation<Data, Error>] = [:]
    /// 已发出、等首响应回来再绑 sub 的流 handler，键为请求 id。
    private var pendingStreams: [UInt64: @Sendable ([Data]) -> Void] = [:]
    /// 已绑定的流 handler，键为核心分配的 sub。
    private var streamHandlers: [UInt64: @Sendable ([Data]) -> Void] = [:]
    /// 流溢出 resync 时的回调（订阅已被核心结束），键为 sub。
    private var streamResyncHandlers: [UInt64: @Sendable () -> Void] = [:]
    /// 首响应回来前暂存的 resync 回调，键为请求 id。
    private var pendingResyncHandlers: [UInt64: @Sendable () -> Void] = [:]
    /// 在途请求上限：核心会话上限 200，宿主侧收紧到 64 保护扩展内存。
    private let maxPending = 64
    /// 最近日志（核心 log.watch 事件 + 宿主自己记的行），环形保留。
    /// 结构化存储（level/time/text/source）：logs 命令回 entries 给
    /// 主 App 按级过滤/去重，字符串行由 entries 派生保持旧口径，
    /// 不再把级别埋进文本里让主 App 猜。
    private struct LogEntry {
        /// 进程内单调递增序号（从 1 起，环淘汰不复用）：主 App 以
        /// sinceSeq 增量拉取/去重，seq 跳号即中间条目已被环淘汰。
        var seq: UInt64
        var level: String
        var timeMs: Int64
        var text: String
        var source: String // core / host
    }
    private var logEntries: [LogEntry] = []
    private var nextLogSeq: UInt64 = 0
    private let logCapacity = 500
    /// 单行日志上限（字符），防一条超长核心日志吃掉环形缓冲。
    private let logLineCapacity = 1024
    private var droppedLogBatches = 0

    private init() {}

    // MARK: 启动与会话

    /// 启动核心（幂等）。options 只在进程内第一次真正启动时生效。
    func startCore(options: ConcordIosOptions = ConcordIosOptions()) throws {
        lock.lock()
        let already = coreStarted
        lock.unlock()
        if already { return }
        let rc = options.withCBuffer { concord_start($0) }
        guard rc == 0 else { throw ConcordError.coreNotStarted }
        let effectiveWorkers = options.workerThreads == 0
            ? 2 : Int(options.workerThreads)
        lock.lock()
        coreStarted = true
        startedWorkerThreadsValue = effectiveWorkers
        lock.unlock()
        appendLog("concord_start 成功（worker \(effectiveWorkers)）")
    }

    /// 实际生效的 worker 数；核心未启动为 nil。
    var startedWorkerThreads: Int? {
        lock.lock()
        defer { lock.unlock() }
        return startedWorkerThreadsValue
    }

    var isCoreStarted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return coreStarted
    }

    /// 打开会话并完成 core.hello 握手（协议版本 1）。已有会话时直接复用。
    /// 返回 hello 的 result 对象（server/platform/methods/engine 等）。
    @discardableResult
    func openSession(clientName: String, clientVersion: String) async throws -> [String: Any] {
        lock.lock()
        let existing = session
        lock.unlock()
        if existing != 0 {
            // 会话复用时仍问一次 hello 拿最新 engine 状态；hello 由 RPC 层直接应答，
            // 重复调用只更新 debug 能力标记，无副作用。
            return try await hello(clientName: clientName, clientVersion: clientVersion)
        }
        // passRetained 与 concordRelease 配对：核心持有会话期间保住 self。
        // open 失败（返回 0）时核心会立即调 release，引用随之平衡。
        let context = Unmanaged.passRetained(self).toOpaque()
        let opened = concord_open_callback(concordDeliver, context, concordRelease)
        guard opened != 0 else { throw ConcordError.sessionOpenFailed }
        lock.lock()
        session = opened
        lock.unlock()
        appendLog("concord 会话已打开（session=\(opened)）")
        return try await hello(clientName: clientName, clientVersion: clientVersion)
    }

    private func hello(clientName: String, clientVersion: String) async throws -> [String: Any] {
        let result = try await call(
            method: "core.hello",
            params: [
                "protocol": ["min": 1, "max": 1],
                "client": ["name": clientName, "version": clientVersion],
            ],
            timeout: 10
        )
        return (try? JSONSerialization.jsonObject(with: result) as? [String: Any]) ?? [:]
    }

    /// 关闭会话：取消全部订阅与在途请求。核心进程本身没有停止 API，
    /// concord_start 进程内只启动一次；扩展进程被系统回收后自然归零。
    func closeSession() {
        lock.lock()
        let current = session
        session = 0
        let waiting = pending
        pending.removeAll()
        pendingStreams.removeAll()
        pendingResyncHandlers.removeAll()
        streamHandlers.removeAll()
        streamResyncHandlers.removeAll()
        lock.unlock()
        if current != 0 {
            concord_close(current)
        }
        for (_, continuation) in waiting {
            continuation.resume(throwing: ConcordError.sendFailed(method: "session.close"))
        }
    }

    // MARK: fd 与内存压力

    /// 把 fd 交给核心并返回 tun.start 要用的句柄。调用即转移所有权：
    /// 传进来的 fd 之后由核心关闭，调用方不得再用（宿主自己的 fd 先 dup）。
    func adoptFD(_ fd: Int32) -> UInt64 {
        concord_adopt_fd(fd)
    }

    /// 转发系统内存压力：0 无、2 warning、3 critical。
    func setMemoryPressure(level: Int32) {
        concord_memory_pressure(level)
    }

    // MARK: JSON-RPC 调用

    /// unary 调用，返回 result 的原始 JSON Data。
    func call(method: String, params: [String: Any], timeout: TimeInterval = 30) async throws -> Data {
        try await sendRequest(method: method, params: params, timeout: timeout)
    }

    /// stream 调用（log.watch / traffic.watch / engine.state 等）：
    /// 首响应 result 为 {"sub":N,"snapshot":…?}，之后事件以 $/event 通知到达，
    /// 每批事件的 data 数组逐个以原始 JSON Data 交给 onEvent。
    /// 返回 (请求 id, sub, snapshot 原始 JSON?)；取消用 cancelStream(requestID:)。
    /// params 里可带 WatchOptions 字段（credit/maxBatchMs/maxBatchBytes，扁平合并）；
    /// 本封装每收到一批事件自动回 $/credit 补 1 个额度。
    func callStream(
        method: String,
        params: [String: Any],
        timeout: TimeInterval = 30,
        onResync: (@Sendable () -> Void)? = nil,
        onEvent: @escaping @Sendable ([Data]) -> Void
    ) async throws -> (requestID: UInt64, sub: UInt64, snapshot: Data?) {
        // 先占请求 id 并登记 handler，首响应在 deliver 里绑 sub，
        // 保证事件到达时 handler 已就位（deliver 串行，首响应必先于事件）。
        let requestID = reserveRequestID()
        lock.lock()
        pendingStreams[requestID] = onEvent
        if let onResync { pendingResyncHandlers[requestID] = onResync }
        lock.unlock()
        do {
            let result = try await sendRequest(
                method: method, params: params, timeout: timeout,
                reservedID: requestID
            )
            let object = (try? JSONSerialization.jsonObject(with: result) as? [String: Any]) ?? [:]
            let sub = (object["sub"] as? NSNumber)?.uint64Value ?? 0
            var snapshot: Data?
            if let raw = object["snapshot"] {
                snapshot = try? JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed])
            }
            return (requestID, sub, snapshot)
        } catch {
            lock.lock()
            pendingStreams.removeValue(forKey: requestID)
            pendingResyncHandlers.removeValue(forKey: requestID)
            lock.unlock()
            throw error
        }
    }

    /// 取消一个 stream 订阅（$/cancel 以原请求 id 命名）。
    func cancelStream(requestID: UInt64) {
        sendNotification(method: "$/cancel", params: ["id": NSNumber(value: requestID)])
    }

    private func reserveRequestID() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        nextRequestID += 1
        return nextRequestID
    }

    private func sendRequest(
        method: String,
        params: [String: Any],
        timeout: TimeInterval,
        reservedID: UInt64? = nil
    ) async throws -> Data {
        let requestID = reservedID ?? reserveRequestID()
        let envelope: [String: Any] = [
            "jsonrpc": "2.0",
            "id": NSNumber(value: requestID),
            "method": method,
            "params": params,
        ]
        let payload = try JSONSerialization.data(withJSONObject: envelope)

        lock.lock()
        let currentSession = session
        lock.unlock()
        guard currentSession != 0 else { throw ConcordError.sendFailed(method: method) }

        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if pending.count >= maxPending {
                lock.unlock()
                continuation.resume(throwing: ConcordError.tooManyPending(method: method))
                return
            }
            pending[requestID] = continuation
            lock.unlock()

            let sent = payload.withUnsafeBytes { raw -> Int32 in
                concord_send(currentSession, raw.baseAddress?.assumingMemoryBound(to: UInt8.self), raw.count)
            }
            if sent == 0 {
                if let waiting = takePending(requestID) {
                    waiting.resume(throwing: ConcordError.sendFailed(method: method))
                }
                return
            }
            // 超时兜底：谁先从 pending 取走 continuation 谁 resume，不会重复。
            // 同时发 $/cancel 让核心放弃该请求——serial 方法（config.apply 等）
            // 若不取消会继续占队，后续 tun.start/config.patch 全部排在它后面。
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, let waiting = self.takePending(requestID) else { return }
                self.lock.lock()
                self.pendingStreams.removeValue(forKey: requestID)
                self.pendingResyncHandlers.removeValue(forKey: requestID)
                self.lock.unlock()
                self.sendNotification(method: "$/cancel", params: ["id": NSNumber(value: requestID)])
                waiting.resume(throwing: ConcordError.timeout(method: method))
            }
        }
    }

    private func sendNotification(method: String, params: [String: Any]) {
        let envelope: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        guard let payload = try? JSONSerialization.data(withJSONObject: envelope) else { return }
        lock.lock()
        let currentSession = session
        lock.unlock()
        guard currentSession != 0 else { return }
        _ = payload.withUnsafeBytes { raw -> Int32 in
            concord_send(currentSession, raw.baseAddress?.assumingMemoryBound(to: UInt8.self), raw.count)
        }
    }

    private func takePending(_ requestID: UInt64) -> CheckedContinuation<Data, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return pending.removeValue(forKey: requestID)
    }

    // MARK: 入站消息（核心线程串行回调）

    fileprivate func handleIncoming(_ data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            logger.error("核心送来无法解析的消息（\(data.count) 字节）")
            return
        }
        if let method = object["method"] as? String {
            if method == "$/event" {
                handleEvent(params: object["params"] as? [String: Any] ?? [:])
            }
            return
        }
        guard let requestID = (object["id"] as? NSNumber)?.uint64Value else {
            // id 为 null 的错误响应（如 payload_too_large）无从对应到请求，记日志。
            if let error = object["error"] as? [String: Any] {
                appendLog("核心错误（无请求 id）：\(error["message"] as? String ?? "未知")")
            }
            return
        }
        guard let continuation = takePending(requestID) else { return }
        if let error = object["error"] as? [String: Any] {
            lock.lock()
            pendingStreams.removeValue(forKey: requestID)
            pendingResyncHandlers.removeValue(forKey: requestID)
            lock.unlock()
            let code = (error["code"] as? NSNumber)?.intValue ?? -32603
            let message = error["message"] as? String ?? "核心返回未知错误"
            let data = error["data"] as? [String: Any]
            continuation.resume(throwing: ConcordError.rpc(
                code: code, message: message,
                kind: data?["kind"] as? String, data: data
            ))
            return
        }
        guard let result = object["result"] else {
            continuation.resume(throwing: ConcordError.badResponse(method: "id=\(requestID)"))
            return
        }
        // stream 首响应：把 handler 从请求 id 迁到 sub 名下，事件随后到达。
        lock.lock()
        if let handler = pendingStreams.removeValue(forKey: requestID),
           let resultObject = result as? [String: Any],
           let sub = (resultObject["sub"] as? NSNumber)?.uint64Value {
            streamHandlers[sub] = handler
            if let onResync = pendingResyncHandlers.removeValue(forKey: requestID) {
                streamResyncHandlers[sub] = onResync
            }
        } else {
            // 首响应无 sub（形状异常）：handler 没迁走也要摘掉，
            // 否则 pendingStreams 里永久泄漏一条。
            pendingStreams.removeValue(forKey: requestID)
            pendingResyncHandlers.removeValue(forKey: requestID)
        }
        lock.unlock()
        let resultData = (try? JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed])) ?? Data("{}".utf8)
        continuation.resume(returning: resultData)
    }

    private func handleEvent(params: [String: Any]) {
        guard let sub = (params["sub"] as? NSNumber)?.uint64Value else { return }
        if (params["resync"] as? NSNumber)?.boolValue == true {
            // resync 策略流溢出：核心已结束该订阅，不再补 credit，
            // 摘掉 handler 并通知宿主重订拿新快照。
            lock.lock()
            streamHandlers.removeValue(forKey: sub)
            let onResync = streamResyncHandlers.removeValue(forKey: sub)
            lock.unlock()
            appendLog("核心流 sub=\(sub) 事件溢出要求 resync，将重新订阅")
            onResync?()
            return
        }
        // 补额度：每批回 1 个 credit，与初始 credit 叠加成滑动窗口。
        sendNotification(method: "$/credit", params: ["sub": NSNumber(value: sub), "n": 1])
        if let dropped = (params["dropped"] as? NSNumber)?.intValue, dropped > 0 {
            // drop_oldest 流丢条：只计数、偶尔记一行，防日志被丢弃提示刷满。
            lock.lock()
            droppedLogBatches += 1
            let batches = droppedLogBatches
            lock.unlock()
            if batches == 1 || batches % 100 == 0 {
                appendLog("核心流 sub=\(sub) 已丢弃旧事件（本批 \(dropped) 条）")
            }
        }
        // 单批事件数设上限，防异常大批把扩展内存打满（credit/maxBatchBytes
        // 本应先拦住，这里是第二道闸）。data 形状容错：文档口径是数组，
        // 但 latest 类流（traffic/engine）若发单对象，旧版直接丢弃表现为
        // 流量恒 0；单对象/标量一律包成一条事件交给 handler 归一化。
        let rawEvents: [Any]
        if let array = params["data"] as? [Any] {
            rawEvents = array
        } else if let single = params["data"] {
            rawEvents = [single]
        } else {
            rawEvents = []
        }
        let events = rawEvents.prefix(512).compactMap {
            try? JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed])
        }
        lock.lock()
        let handler = streamHandlers[sub]
        lock.unlock()
        handler?(events)
    }

    // MARK: 日志环形缓冲

    /// 复用的时间戳格式化器，只在 lock 内使用（Formatter 非线程安全）。
    /// 旧版每行新建 ISO8601DateFormatter，info 日志洪流下是纯浪费。
    private let logStampFormatter = ISO8601DateFormatter()

    func appendLog(
        _ line: String,
        level: String = "info",
        source: String = "host",
        timeMs: Int64? = nil
    ) {
        let trimmed = line.count > logLineCapacity
            ? String(line.prefix(logLineCapacity)) + "…（截断）"
            : line
        lock.lock()
        nextLogSeq += 1
        logEntries.append(LogEntry(
            seq: nextLogSeq,
            level: Self.normalizeLogLevel(level),
            timeMs: timeMs ?? Int64(Date().timeIntervalSince1970 * 1000),
            text: trimmed,
            source: source
        ))
        if logEntries.count > logCapacity {
            logEntries.removeFirst(logEntries.count - logCapacity)
        }
        lock.unlock()
        logger.info("\(trimmed, privacy: .public)")
    }

    /// 级别归一：warn→warning、err/fatal→error、trace→debug，
    /// 未知级别原样小写保留（不冒充 info，主 App 过滤时保留未知级）。
    static func normalizeLogLevel(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "", "info", "information": return "info"
        case "warn", "warning": return "warning"
        case "err", "error", "fatal", "panic", "critical": return "error"
        case "trace", "debug": return "debug"
        case "silent", "off", "none": return "silent"
        case let other: return other
        }
    }

    /// 级别严重度：debug 0 / info 1 / warning 2 / error 3 / silent 4，
    /// 未知级别 nil（过滤时保留，免得把没见过的错误级滤掉）。
    static func logSeverity(_ level: String) -> Int? {
        switch normalizeLogLevel(level) {
        case "debug": return 0
        case "info": return 1
        case "warning": return 2
        case "error": return 3
        case "silent": return 4
        default: return nil
        }
    }

    /// 最近日志：字符串行（旧口径 "ISO [level] text"，宿主行无级别
    /// 前缀）与结构化 entries 同序同长，minSeverity 非 nil 时按级
    /// 过滤（未知级保留，silent 阈值全滤）。sinceSeq 非 nil 时只回
    /// seq 大于它的条目（增量拉取）；gap=true 表示 sinceSeq 与环内
    /// 最旧条目之间已有条目被淘汰，调用方须全量重拉。latestSeq 为
    /// 当前最大 seq（无日志为 0），下次以它作 sinceSeq。
    func recentLogs(
        limit: Int = 200, minSeverity: Int? = nil, sinceSeq: UInt64? = nil
    ) -> (lines: [String], entries: [[String: Any]],
          latestSeq: UInt64, gap: Bool, hasMore: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let latestSeq = nextLogSeq
        var gap = false
        var selected = logEntries
        if let sinceSeq {
            if let oldest = logEntries.first, oldest.seq > sinceSeq + 1 {
                gap = true
            }
            selected = selected.filter { $0.seq > sinceSeq }
        }
        if let minSeverity {
            selected = selected.filter { entry in
                if minSeverity >= 4 { return false }
                guard let severity = Self.logSeverity(entry.level) else {
                    return true
                }
                return severity >= minSeverity
            }
        }
        // 增量模式取最早 limit 条（顺序续拉不跳条）；全量取最新 limit 条。
        let cap = min(max(0, limit), logCapacity)
        let tail = sinceSeq == nil
            ? Array(selected.suffix(cap)) : Array(selected.prefix(cap))
        let lines = tail.map { entry -> String in
            let stamp = logStampFormatter.string(
                from: Date(timeIntervalSince1970: Double(entry.timeMs) / 1000))
            return entry.source == "core"
                ? "\(stamp) [\(entry.level)] \(entry.text)"
                : "\(stamp) \(entry.text)"
        }
        let entries: [[String: Any]] = tail.map { entry in
            [
                "seq": NSNumber(value: entry.seq),
                "level": entry.level,
                "time": NSNumber(value: entry.timeMs),
                "text": entry.text,
                "source": entry.source,
            ]
        }
        // hasMore：增量被 limit 截断时为 true，调用方以本批最后
        // 一条 seq 为 sinceSeq 续拉，不要直接跳 latestSeq（会跳条）。
        return (lines, entries, latestSeq, gap,
                sinceSeq != nil && selected.count > tail.count)
    }

    /// 当前最大日志 seq（status/logs 增量游标）。
    var latestLogSeq: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return nextLogSeq
    }

    /// 内存压力时主动瘦身日志缓冲，只留最近 keep 行。
    func trimLogs(keep: Int) {
        lock.lock()
        if logEntries.count > keep {
            logEntries.removeFirst(logEntries.count - max(0, keep))
        }
        lock.unlock()
    }
}
