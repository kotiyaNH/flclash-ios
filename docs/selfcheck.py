#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""FlClash iOS 原型本地静态自查（不联网、不编译）。

用法：
    python3 docs/selfcheck.py              # 在仓根或任意目录跑均可
    python3 docs/selfcheck.py --strict     # 警告也算失败（退出码 1）
    python3 docs/selfcheck.py --json       # 机器可读输出
    python3 docs/selfcheck.py --root <仓根> # 指定仓根

查什么（逐项输出 过 / 不过 / 警告）：
  1. Swift 括号与字符串配平（懂 //、/* 嵌套 */、普通/多行/raw 字符串与 \\(...) 插值）
  2. project.yml 与 workflow 暂存文件 YAML 合法（有 PyYAML 用它，没有则粗查并警告）
  3. entitlements plist 合法 + 权限子集（packet-tunnel-provider/allow-vpn，无 App Group）
  4. Bundle ID 一致性（project.yml 双 ID、App 代码里 providerBundleIdentifier、
     全仓 com.lalve.* 只许已知集合、entitlements 路径与扩展主类对得上）
  5. 敏感信息 grep（Team ID 形态、UDID 形态、订阅链接形态、私钥/证书文件、
     硬编码 token/password）——只报位置与类别，不回显命中原文
  6. App <-> Tunnel 命令契约对齐：status/traffic/logs/proxies/select/mode/
     connections/closeConnection/closeAllConnections/delay/settings 两边都出现
     （App 侧认 TunnelCommand 枚举 case 或字符串字面量，Tunnel 侧认 switch
     分支或字符串字面量；只有弱证据时警告，完全缺失才不过）
  7. 未定义引用粗查：每 target 内大写类型名与已定义类型 + 常用框架白名单比对，
     查不到的列出来警告（粗查会有误报，人工确认；同 target 重复定义则不过）
  8. providerConfiguration 键（yaml/name）两边对齐、@main 唯一、RESULT.md 状态提示

退出码：有「不过」为 1；只有警告为 0（--strict 时为 1）；全过为 0。
注意：这是静态粗查，代替不了 CI 编译与真机验证。
"""

import argparse
import json
import plistlib
import re
import sys
from pathlib import Path

COMMANDS = [
    "status", "traffic", "logs", "proxies", "select", "mode",
    "connections", "closeConnection", "closeAllConnections",
    "delay", "settings",
]
EXPECTED_APP_ID = "app.ursamajor7300.green9845"
EXPECTED_TUNNEL_ID = "app.ursamajor7300.green9845.tunnel"
ALLOWED_ID_PREFIXES = {
    "app.ursamajor7300",
    EXPECTED_APP_ID,
    EXPECTED_TUNNEL_ID,
    "group.app.ursamajor7300.green9845",
}

# 常用框架类型白名单（未定义引用粗查用；宁可多列，误报比漏报烦人，
# 但真新类型若与框架同名会被放过——这是粗查的已知上限）。
KNOWN_TYPES = set("""
App Scene WindowGroup Window DocumentGroup Settings Commands CommandGroup
View ViewBuilder Text Label Button Toggle Picker Slider Stepper TextField
SecureField TextEditor List Form Section Group VStack HStack ZStack Grid
GridRow LazyVStack LazyHStack LazyVGrid LazyHGrid ScrollView ScrollViewReader
NavigationStack NavigationView NavigationLink TabView Tab Sheet Alert
ConfirmationDialog Menu ContextMenu Link Image AsyncImage Color Font Shape
Rectangle RoundedRectangle Circle Ellipse Capsule Path Divider Spacer
ProgressView Gauge Chart AxisMark BarMark LineMark PointMark AreaMark
State Binding StateObject ObservedObject EnvironmentObject Environment
Published AppStorage SceneStorage FocusState GestureState Namespace
FetchRequest SectionedFetchRequest GeometryReader GeometryProxy
AnyView EmptyView TupleView ModifiedContent ViewModifier
Animation Transaction Angle Alignment HorizontalAlignment VerticalAlignment
EdgeInsets UnitPoint LocalizedStringKey AttributedString
ObservableObject Identifiable Hashable Equatable Comparable Codable
Encodable Decodable CodingKey CodingKeys Sendable MainActor
Task TaskGroup CheckedContinuation UnsafeContinuation Actor
Result Optional Array Dictionary Set String Character Substring
Int Int8 Int16 Int32 Int64 UInt UInt8 UInt16 UInt32 UInt64
Double Float CGFloat Bool Void Never Any AnyObject AnyHashable
Date DateFormatter ISO8601DateFormatter NumberFormatter ByteCountFormatter
Calendar TimeZone Locale UUID URL URLComponents URLRequest URLResponse
URLSession URLSessionConfiguration URLSessionDataTask URLSessionTask
Data JSONSerialization JSONEncoder JSONDecoder PropertyListSerialization
FileManager FileHandle Bundle ProcessInfo UserDefaults NotificationCenter
Notification OperationQueue DispatchQueue DispatchGroup DispatchSemaphore
DispatchSource DispatchTime DispatchWorkItem Timer RunLoop Thread Lock
NSLock NSRecursiveLock NSCondition NSUUID NSNumber NSString NSArray
NSDictionary NSMutableDictionary NSMutableArray NSMutableString NSData
NSDate NSError NSRange NSRegularExpression NSIndexPath IndexPath IndexSet
CharacterSet Scanner InputStream OutputStream Stream
Observable PassthroughSubject CurrentValueSubject AnyCancellable Cancellable
Publisher Subscriber Subscription CombineLatest Publishers
NETunnelProviderManager NETunnelProviderProtocol NETunnelProviderSession
NEPacketTunnelProvider NEPacketTunnelNetworkSettings NEPacketTunnelFlow
NEIPv4Settings NEIPv6Settings NEIPv4Route NEIPv6Route NEDNSSettings
NEVPNManager NEVPNProtocol NEVPNConnection NEVPNStatus NEVPNError
NEFilterManager NEAppProxyProvider NENetworkRule NEHotspotConfiguration
NWPathMonitor NWPath NWInterface NWConnection NWListener NWEndpoint
NWParameters NWProtocolTCP NWError NWBrowser NWEndpointGroup
UIApplication UIScene UIWindow UIViewController UIView UILabel UIButton
UIColor UIFont UIImage UIScreen UIDevice UIImpactFeedbackGenerator
UINotificationFeedbackGenerator UISelectionFeedbackGenerator
UTType UTTypeReference UniformTypeIdentifiers
Logger OSLog OSLogType OSSignpostID
Decimal NSDecimalNumber Measurement UnitDuration UnitInformationStorage
FormatStyle DateFormatStyle IntegerFormatStyle FloatingPointFormatStyle
Regex RegexBuilder Capture OneOrMore ZeroOrMore Optionally ChoiceOf
Clock ContinuousClock SuspendingClock Duration Instant
CheckedSendable NonisolatedUnsafe Immutable
LocalizedError CustomStringConvertible CustomDebugStringConvertible
Error Foundation SwiftUI UIKit NetworkExtension Network Combine os
Self Type Protocol Extension AssociatedType
PreviewProvider Preview ContentUnavailableView LabeledContent
DisclosureGroup OutlineGroup Table TableColumn GridItem
SearchField ToolbarItem ToolbarItemGroup EditButton ShareLink
PhotosPicker FileImporter FileExporter DocumentPicker
WebView WKWebView SFSafariViewController ASWebAuthenticationSession
CLLocationManager MKMapView Map MapCameraPosition
CaseIterable ColorScheme ForEach HTTPURLResponse NSObject NSObjectProtocol
NEOnDemandRule NEOnDemandRuleConnect NEOnDemandRuleDisconnect
NEOnDemandRuleEvaluateConnection NEProviderStopReason NEAppProxyFlow
TimeInterval Unmanaged UnsafePointer UnsafeMutablePointer UnsafeRawPointer
UnsafeMutableRawPointer UnsafeBufferPointer UnsafeMutableBufferPointer
UnsafeRawBufferPointer UnsafeMutableRawBufferPointer OpaquePointer
DispatchSourceMemoryPressure DispatchSourceTimer DispatchSourceSignal
DispatchQoS DispatchPredicate AutoreleasingUnsafeMutablePointer
Int32Value Float32 Float64 CGFloatValue NSValue NSNull NSSet NSOrderedSet
CGPoint CGSize CGRect CGVector Canvas GraphicsContext StrokeStyle KeyPath
PartialKeyPath WritableKeyPath ReferenceWritableKeyPath Mirror
UIPasteboard UIActivityViewController UIDocumentPickerViewController
UIImagePickerController UIAlertController UIHostingController
""".split())


class Report:
    def __init__(self):
        self.items = []  # (status, title, [detail...]) status: pass/fail/warn/info

    def add(self, status, title, details=None):
        if isinstance(details, str):
            details = [details]
        self.items.append((status, title, details or []))

    @property
    def fails(self):
        return sum(1 for s, _, _ in self.items if s == "fail")

    @property
    def warns(self):
        return sum(1 for s, _, _ in self.items if s == "warn")

    @property
    def passes(self):
        return sum(1 for s, _, _ in self.items if s == "pass")


# ---------------------------------------------------------------- Swift 扫描

class SwiftScan:
    """单文件扫描：括号/字符串配平 + 提取字符串字面量 + 去注释/去字符串文本。"""

    def __init__(self, text):
        self.text = text
        self.errors = []
        self.literals = []          # 字符串字面量内容（不含插值代码）
        self.no_comments = []       # 注释抹掉、字符串保留
        self.no_strings = []        # 注释与字符串都抹掉、插值代码保留
        self._run()

    def _run(self):
        t = self.text
        n = len(t)
        i = 0
        line = 1
        # 帧栈：code / line_comment / block_comment(depth) / string(...)
        frames = [{"kind": "code"}]
        brackets = []  # (char, line, is_interpolation)

        def emit(ch, in_string=False):
            self.no_comments.append(ch)
            self.no_strings.append(" " if in_string and ch != "\n" else ch)

        while i < n:
            fr = frames[-1]
            ch = t[i]
            nxt = t[i + 1] if i + 1 < n else ""

            if fr["kind"] == "line_comment":
                if ch == "\n":
                    frames.pop()
                    line += 1
                    emit("\n")
                else:
                    emit(" ")
                i += 1
                continue

            if fr["kind"] == "block_comment":
                if ch == "/" and nxt == "*":
                    fr["depth"] += 1
                    emit(" "); emit(" "); i += 2; continue
                if ch == "*" and nxt == "/":
                    fr["depth"] -= 1
                    emit(" "); emit(" "); i += 2
                    if fr["depth"] == 0:
                        frames.pop()
                    continue
                if ch == "\n":
                    line += 1
                    emit("\n")
                else:
                    emit(" ")
                i += 1
                continue

            if fr["kind"] == "string":
                hashes = fr["hashes"]
                # 插值或转义：\ 后跟 hashes 个 # 再跟 ( 或其它字符
                if ch == "\\" and t[i + 1:i + 1 + hashes] == "#" * hashes:
                    after = t[i + 1 + hashes] if i + 1 + hashes < n else ""
                    if after == "(":
                        # 进插值代码；字面量记一段占位
                        fr["literal"].append("\x00")
                        for c in t[i:i + 2 + hashes]:
                            emit(c, in_string=True)
                        brackets.append(("(", line, True))
                        frames.append({"kind": "code"})
                        i += 2 + hashes
                        continue
                    # 普通转义，整段吞掉
                    seg = t[i:i + 2 + hashes]
                    fr["literal"].append(seg)
                    for c in seg:
                        if c == "\n":
                            line += 1
                        emit(c, in_string=True)
                    i += len(seg)
                    continue
                # 关闭定界符
                if fr["multiline"]:
                    if t[i:i + 3] == '"""' and t[i + 3:i + 3 + hashes] == "#" * hashes:
                        seg = t[i:i + 3 + hashes]
                        for c in seg:
                            emit(c, in_string=True)
                        self.literals.append("".join(fr["literal"]))
                        frames.pop()
                        i += len(seg)
                        continue
                else:
                    if ch == '"' and t[i + 1:i + 1 + hashes] == "#" * hashes:
                        seg = t[i:i + 1 + hashes]
                        for c in seg:
                            emit(c, in_string=True)
                        self.literals.append("".join(fr["literal"]))
                        frames.pop()
                        i += len(seg)
                        continue
                    if ch == "\n":
                        self.errors.append(
                            f"第 {fr['line']} 行开始的单行字符串未闭合（第 {line} 行换行）")
                        self.literals.append("".join(fr["literal"]))
                        frames.pop()
                        line += 1
                        emit("\n")
                        i += 1
                        continue
                if ch == "\n":
                    line += 1
                fr["literal"].append(ch)
                emit(ch, in_string=True)
                i += 1
                continue

            # ---- code 帧 ----
            if ch == "/" and nxt == "/":
                frames.append({"kind": "line_comment"})
                emit(" "); emit(" "); i += 2; continue
            if ch == "/" and nxt == "*":
                frames.append({"kind": "block_comment", "depth": 1, "line": line})
                emit(" "); emit(" "); i += 2; continue
            # 字符串开始：#+""" / #+" / """ / "
            m = re.match(r'(#+)("""|")|("""|")', t[i:])
            if m:
                hashes = len(m.group(1)) if m.group(1) else 0
                delim = m.group(2) or m.group(3)
                seg = m.group(0)
                for c in seg:
                    emit(c, in_string=True)
                frames.append({
                    "kind": "string", "hashes": hashes,
                    "multiline": delim == '"""', "line": line, "literal": [],
                })
                i += len(seg)
                continue
            if ch in "([{":
                brackets.append((ch, line, False))
                emit(ch); i += 1; continue
            if ch in ")]}":
                pairs = {")": "(", "]": "[", "}": "{"}
                if not brackets:
                    self.errors.append(f"第 {line} 行多出闭合括号 {ch!r}")
                elif brackets[-1][0] != pairs[ch]:
                    self.errors.append(
                        f"第 {line} 行闭合 {ch!r} 与第 {brackets[-1][1]} 行的 "
                        f"{brackets[-1][0]!r} 不配对")
                    brackets.pop()
                else:
                    _, _, is_interp = brackets.pop()
                    if is_interp and len(frames) > 1 and frames[-1]["kind"] == "code":
                        frames.pop()  # 回到字符串帧
                emit(ch); i += 1; continue
            if ch == "\n":
                line += 1
            emit(ch)
            i += 1

        # EOF 收尾
        for fr in frames[1:]:
            if fr["kind"] == "string":
                self.errors.append(f"第 {fr['line']} 行开始的字符串到文件尾未闭合")
                self.literals.append("".join(fr["literal"]))
            elif fr["kind"] == "block_comment":
                self.errors.append(f"第 {fr['line']} 行开始的块注释到文件尾未闭合")
        for ch, ln, is_interp in brackets:
            if not is_interp:
                self.errors.append(f"第 {ln} 行的 {ch!r} 到文件尾未闭合")
        self.no_comments = "".join(self.no_comments)
        self.no_strings = "".join(self.no_strings)


# ---------------------------------------------------------------- 各检查

def swift_files(root, sub):
    d = root / "prototype" / sub
    return sorted(d.glob("*.swift")) if d.is_dir() else []


def check_swift_balance(rep, root, scans):
    bad = []
    total = 0
    for sub in ("App", "Tunnel"):
        for f in swift_files(root, sub):
            total += 1
            scan = scans[f]
            for e in scan.errors:
                bad.append(f"{f.relative_to(root)}：{e}")
    if total == 0:
        rep.add("fail", "Swift 括号/字符串配平", "prototype/App 与 prototype/Tunnel 下没找到 .swift 文件")
    elif bad:
        rep.add("fail", f"Swift 括号/字符串配平（{total} 个文件）", bad)
    else:
        rep.add("pass", f"Swift 括号/字符串配平（{total} 个文件）")


def check_yaml(rep, root):
    targets = [
        root / "prototype" / "project.yml",
        root / "prototype" / "flclash-ios-prototype.yml.txt",
    ]
    try:
        import yaml  # type: ignore
        have_yaml = True
    except ImportError:
        have_yaml = False
    for f in targets:
        rel = f.relative_to(root)
        if not f.is_file():
            rep.add("fail", f"YAML 合法：{rel}", "文件不存在")
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        if "\t" in text:
            rep.add("warn", f"YAML 合法：{rel}", "含 Tab 字符（YAML 缩进禁用 Tab，确认只出现在字符串里）")
        if have_yaml:
            try:
                doc = yaml.safe_load(text)
                if not isinstance(doc, dict):
                    rep.add("fail", f"YAML 合法：{rel}", "顶层不是映射")
                else:
                    rep.add("pass", f"YAML 合法：{rel}")
            except Exception as e:  # yaml.YAMLError 等
                rep.add("fail", f"YAML 合法：{rel}", str(e).splitlines()[:4])
        else:
            rep.add("warn", f"YAML 合法：{rel}",
                    "本机没装 PyYAML，只做了存在性/Tab 粗查；装 pyyaml 后重跑得真校验")


def check_entitlements(rep, root):
    for sub in ("App", "Tunnel"):
        d = root / "prototype" / sub
        files = sorted(d.glob("*.entitlements")) if d.is_dir() else []
        if not files:
            rep.add("fail", f"entitlements：prototype/{sub}", "没有 .entitlements 文件")
            continue
        for f in files:
            rel = f.relative_to(root)
            try:
                with f.open("rb") as fh:
                    plist = plistlib.load(fh)
            except Exception as e:
                rep.add("fail", f"entitlements plist 合法：{rel}", str(e))
                continue
            problems, notes = [], []
            ne = plist.get("com.apple.developer.networking.networkextension", [])
            if "packet-tunnel-provider" not in ne:
                problems.append("缺 packet-tunnel-provider")
            vpn = plist.get("com.apple.developer.networking.vpn.api", [])
            if "allow-vpn" not in vpn:
                problems.append("缺 allow-vpn")
            if "com.apple.developer.application-groups" in plist:
                problems.append("声明了 application-groups（真机实测不生效，架构已弃用，应删）")
            extra = set(plist) - {
                "com.apple.developer.networking.networkextension",
                "com.apple.developer.networking.vpn.api",
                "com.apple.developer.kernel.increased-memory-limit",
            }
            if extra:
                notes.append(f"额外权限键：{', '.join(sorted(extra))}（确认描述文件已授权）")
            if problems:
                rep.add("fail", f"entitlements：{rel}", problems + notes)
            elif notes:
                rep.add("warn", f"entitlements：{rel}", notes)
            else:
                rep.add("pass", f"entitlements plist 合法且权限子集正确：{rel}")


def check_bundle_ids(rep, root, scans):
    proj = root / "prototype" / "project.yml"
    text = proj.read_text(encoding="utf-8", errors="replace") if proj.is_file() else ""
    ids = re.findall(r"PRODUCT_BUNDLE_IDENTIFIER:\s*(\S+)", text)
    if ids == [EXPECTED_APP_ID, EXPECTED_TUNNEL_ID]:
        rep.add("pass", "Bundle ID：project.yml 双 ID",
                f"主 App {EXPECTED_APP_ID} / 扩展 {EXPECTED_TUNNEL_ID}")
    else:
        rep.add("fail", "Bundle ID：project.yml 双 ID",
                f"期望 [{EXPECTED_APP_ID}, {EXPECTED_TUNNEL_ID}]，实际 {ids or '未找到'}")

    # entitlements 路径指向真实文件
    for path in re.findall(r"CODE_SIGN_ENTITLEMENTS:\s*(\S+)", text):
        p = root / "prototype" / path
        if p.is_file():
            rep.add("pass", f"entitlements 路径存在：prototype/{path}")
        else:
            rep.add("fail", f"entitlements 路径存在：prototype/{path}", "project.yml 指向不存在的文件")

    # 扩展主类真实存在
    m = re.search(r"NSExtensionPrincipalClass:\s*\S*\.(\w+)", text)
    if m:
        cls = m.group(1)
        found = any(
            re.search(rf"\bclass\s+{re.escape(cls)}\s*:\s*NEPacketTunnelProvider\b",
                      scans[f].no_strings)
            for f in swift_files(root, "Tunnel"))
        rep.add("pass" if found else "fail",
                f"扩展主类 {cls} 在 Tunnel 源码中定义",
                None if found else "project.yml 指向的主类在 Tunnel/*.swift 里找不到")
    else:
        rep.add("warn", "扩展主类", "project.yml 里没解析到 NSExtensionPrincipalClass")

    # App 代码里 providerBundleIdentifier 应等于扩展 ID
    app_literals = [lit for f in swift_files(root, "App") for lit in scans[f].literals]
    if EXPECTED_TUNNEL_ID in app_literals:
        rep.add("pass", "Bundle ID：App 代码引用扩展 ID", EXPECTED_TUNNEL_ID)
    else:
        rep.add("fail", "Bundle ID：App 代码引用扩展 ID",
                f"App/*.swift 字符串里没有 {EXPECTED_TUNNEL_ID}（providerBundleIdentifier 对不上）")

    # 全仓 com.lalve.* 只许已知集合（防手滑写错 ID 散落文档/代码）
    stray = {}
    for base in ("prototype", "docs"):
        for f in sorted((root / base).rglob("*")):
            if not f.is_file() or f.suffix in (".a", ".ipa", ".mmdb", ".dat"):
                continue
            if f.name == "selfcheck.py":
                continue
            try:
                body = f.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            for hit in re.findall(r"com\.lalve[\w.]*", body):
                hit = hit.rstrip(".")
                if hit not in ALLOWED_ID_PREFIXES:
                    stray.setdefault(hit, []).append(str(f.relative_to(root)))
    handoff = root / "HANDOFF.md"
    if handoff.is_file():
        for hit in re.findall(r"com\.lalve[\w.]*", handoff.read_text(encoding="utf-8", errors="replace")):
            hit = hit.rstrip(".")
            if hit not in ALLOWED_ID_PREFIXES:
                stray.setdefault(hit, []).append("HANDOFF.md")
    if stray:
        rep.add("warn", "Bundle ID：全仓 com.lalve.* 无野 ID",
                [f"{k} 出现在 {', '.join(sorted(set(v)))}" for k, v in sorted(stray.items())])
    else:
        rep.add("pass", "Bundle ID：全仓 com.lalve.* 无野 ID")


SENSITIVE_RULES = [
    ("Team ID 形态", re.compile(
        r"(?i)(DEVELOPMENT_TEAM|team[\s_-]?id)\s*[:=]\s*[\"']?[A-Z0-9]{10}\b")),
    ("UDID 形态（新式 8-16）", re.compile(r"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}\b")),
    ("UDID 形态（旧式 40 hex 带上下文）", re.compile(
        r"(?i)(udid|device[\s_-]?id)\s*[:=]\s*[\"']?[0-9a-f]{40}\b")),
    ("订阅链接形态（URL 带 token/subscribe 长参数）", re.compile(
        r"https?://[^\s\"'<>]+(?:token|subscribe|sub|key|auth)=[A-Za-z0-9_\-]{12,}")),
    ("订阅链接形态（clash 订阅路径）", re.compile(
        r"https?://[^\s\"'<>]+/(?:clash|subscribe|sub)/[A-Za-z0-9_\-]{12,}")),
    ("私钥内容", re.compile(r"-----BEGIN (?:RSA |EC )?PRIVATE KEY-----")),
    ("硬编码口令/token 赋值", re.compile(
        r"(?i)\b(password|passwd|secret|api[_-]?key|access[_-]?token)\s*[:=]\s*[\"'][^\"'\s]{8,}[\"']")),
]
SENSITIVE_FILE_SUFFIXES = {".p12", ".mobileprovision", ".pem", ".key", ".cer", ".der"}


def check_sensitive(rep, root):
    hits = []
    scan_roots = [root / "prototype", root / "docs", root / "HANDOFF.md", root / "README.md"]
    files = []
    for base in scan_roots:
        if base.is_dir():
            files += [f for f in sorted(base.rglob("*")) if f.is_file()]
        elif base.is_file():
            files.append(base)
    for f in files:
        if f.name == "selfcheck.py":
            continue  # 本脚本含检测正则本身
        if f.suffix.lower() in SENSITIVE_FILE_SUFFIXES:
            hits.append(f"{f.relative_to(root)}：证书/密钥类文件不应入仓")
            continue
        if f.suffix.lower() in (".a", ".ipa", ".mmdb", ".dat", ".png", ".jpg"):
            continue
        try:
            body = f.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for label, pat in SENSITIVE_RULES:
            for m in pat.finditer(body):
                line = body.count("\n", 0, m.start()) + 1
                hits.append(f"{f.relative_to(root)}:{line} 疑似{label}（原文不回显，人工确认）")
    if hits:
        rep.add("fail", "敏感信息 grep", hits)
    else:
        rep.add("pass", "敏感信息 grep（Team ID/UDID/订阅链接/私钥/硬编码口令）",
                "未命中；git commit 哈希与公开下载链接不在拦截口径内")


def command_evidence(root, scans, sub, cmd):
    """返回 (等级, 说明)：2=强证据 1=弱证据(仅字面量) 0=无。"""
    files = swift_files(root, sub)
    if sub == "App":
        for f in files:
            code = scans[f].no_strings
            # TunnelCommand 枚举 case
            m = re.search(r"enum\s+TunnelCommand[^{]*\{(.*?)\n\}", code, re.S)
            if m and re.search(rf"\bcase\s+{re.escape(cmd)}\b", m.group(1)):
                return 2, f"{f.name} TunnelCommand.{cmd}"
    else:
        for f in files:
            code = scans[f].no_comments
            if re.search(rf'\bcase\s+"{re.escape(cmd)}"\s*:', code):
                return 2, f"{f.name} switch 分支"
            if re.search(rf'==\s*"{re.escape(cmd)}"', code):
                return 2, f"{f.name} cmd 比较分支"
    for f in files:
        if cmd in scans[f].literals:
            return 1, f"{f.name} 仅字符串字面量"
    return 0, "无"


def check_contract(rep, root, scans):
    for cmd in COMMANDS:
        app_lv, app_ev = command_evidence(root, scans, "App", cmd)
        tun_lv, tun_ev = command_evidence(root, scans, "Tunnel", cmd)
        title = f"命令契约 {cmd}"
        detail = f"App：{app_ev}；Tunnel：{tun_ev}"
        if app_lv == 0 or tun_lv == 0:
            missing = "App" if app_lv == 0 else "Tunnel"
            if app_lv == 0 and tun_lv == 0:
                missing = "两边"
            rep.add("fail", title, f"{detail}（{missing}缺失）")
        elif app_lv == 1 or tun_lv == 1:
            rep.add("warn", title, f"{detail}（有一边只有弱证据，确认真是命令而非同名字段）")
        else:
            rep.add("pass", title, detail)

    # providerConfiguration 键对齐
    for key in ("yaml", "name"):
        sides = []
        for sub in ("App", "Tunnel"):
            ok = any(key in scans[f].literals for f in swift_files(root, sub))
            sides.append(ok)
        if all(sides):
            rep.add("pass", f"providerConfiguration 键 {key!r} 两边对齐")
        else:
            rep.add("fail", f"providerConfiguration 键 {key!r} 两边对齐",
                    f"App={'有' if sides[0] else '无'} Tunnel={'有' if sides[1] else '无'}")


def check_undefined(rep, root, scans):
    for sub in ("App", "Tunnel"):
        files = swift_files(root, sub)
        defined = {}
        real_defined = {}
        for f in files:
            code = scans[f].no_strings
            for m in re.finditer(
                    r"\b(?:class|struct|enum|actor|protocol|typealias)\s+([A-Z]\w*)", code):
                name = m.group(1)
                if name in real_defined and real_defined[name] != f.name:
                    rep.add("fail", f"重复定义（{sub}）：{name}",
                            f"{real_defined[name]} 与 {f.name} 各定义一次（同 target 编译不过）")
                real_defined.setdefault(name, f.name)
                defined.setdefault(name, f.name)
            # extension 目标与泛型参数视为已知（不算定义，不触发重复定义；
            # 泛型只认声明处 struct Foo<T> / func foo<T>，不认 Array<T> 用法）
            for m in re.finditer(r"\bextension\s+([A-Z]\w*)", code):
                defined.setdefault(m.group(1), f.name + "(extension)")
            for m in re.finditer(
                    r"\b(?:struct|class|enum|actor|protocol|func)\s+\w+\s*<\s*([A-Z]\w*)",
                    code):
                defined.setdefault(m.group(1), f.name + "(generic)")
            for m in re.finditer(r"\bassociatedtype\s+([A-Z]\w*)", code):
                defined.setdefault(m.group(1), f.name)
        unknown = {}
        for f in files:
            code = scans[f].no_strings
            for m in re.finditer(r"(?<![\w.])([A-Z][A-Za-z0-9_]*)\b", code):
                name = m.group(1)
                if len(name) == 1 or name in defined or name in KNOWN_TYPES:
                    continue
                if re.fullmatch(r"[A-Z][A-Z0-9_]*", name):
                    continue  # 全大写常量（C 宏/环境变量形态）
                if name not in unknown:
                    line = code.count("\n", 0, m.start()) + 1
                    unknown[name] = f"{f.name}:{line}"
        if unknown:
            rep.add("warn", f"未定义引用粗查（{sub}）",
                    [f"{k}（首见 {v}）" for k, v in sorted(unknown.items())] +
                    ["粗查口径：不在本 target 定义、也不在框架白名单的大写类型名；"
                     "逐个确认是框架类型（补白名单）还是真未定义"])
        else:
            rep.add("pass", f"未定义引用粗查（{sub}）",
                    f"已定义 {len(defined)} 个类型，无白名单外引用")


def check_misc(rep, root, scans):
    mains = []
    for f in swift_files(root, "App"):
        if "@main" in scans[f].no_strings:
            mains.append(f.name)
    if len(mains) == 1:
        rep.add("pass", "@main 入口唯一", mains[0])
    else:
        rep.add("fail", "@main 入口唯一", f"实际 {mains or '无'}")

    result = root / "prototype" / "RESULT.md"
    if result.is_file():
        head = result.read_text(encoding="utf-8", errors="replace").splitlines()[:6]
        rep.add("info", "prototype/RESULT.md 已存在（CI 已回写）", head)
    else:
        rep.add("info", "prototype/RESULT.md 不存在",
                "CI 尚未回写结果（排队中/未跑完/未触发），构建结论以 RESULT.md 出现为准")


def main(argv=None):
    ap = argparse.ArgumentParser(description="FlClash iOS 原型本地静态自查")
    ap.add_argument("--root", default=None, help="仓根（默认脚本所在目录的上一级）")
    ap.add_argument("--strict", action="store_true", help="警告也算失败")
    ap.add_argument("--json", action="store_true", help="JSON 输出")
    args = ap.parse_args(argv)

    root = Path(args.root).resolve() if args.root else Path(__file__).resolve().parent.parent
    scans = {}
    for sub in ("App", "Tunnel"):
        for f in swift_files(root, sub):
            scans[f] = SwiftScan(f.read_text(encoding="utf-8", errors="replace"))

    rep = Report()
    check_swift_balance(rep, root, scans)
    check_yaml(rep, root)
    check_entitlements(rep, root)
    check_bundle_ids(rep, root, scans)
    check_sensitive(rep, root)
    check_contract(rep, root, scans)
    check_undefined(rep, root, scans)
    check_misc(rep, root, scans)

    if args.json:
        print(json.dumps({
            "root": str(root),
            "pass": rep.passes, "fail": rep.fails, "warn": rep.warns,
            "items": [{"status": s, "title": t, "details": d}
                      for s, t, d in rep.items],
        }, ensure_ascii=False, indent=2))
    else:
        mark = {"pass": "[过]  ", "fail": "[不过]", "warn": "[警告]", "info": "[信息]"}
        print(f"FlClash iOS 本地静态自查（仓根 {root}）")
        for status, title, details in rep.items:
            print(f"{mark[status]} {title}")
            for d in details:
                print(f"       {d}")
        print(f"汇总：过 {rep.passes} / 不过 {rep.fails} / 警告 {rep.warns}")
        if rep.fails:
            print("结论：有不过项，修完再推（推 prototype/** 会触发 CI 构建）。")
        elif rep.warns:
            print("结论：无不过项；警告逐条人工确认后再推。")
        else:
            print("结论：全过（静态粗查不代替 CI 编译与真机验证）。")

    if rep.fails or (args.strict and rep.warns):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
