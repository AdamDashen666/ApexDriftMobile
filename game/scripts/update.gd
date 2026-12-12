class_name Update
extends Node
# 联网更新：从用户自己的国内服务器（阿里云广州 8.148.152.154）下载新版本。服务器布局、发布脚本见 UE 工程 Tools/update/README.md。
#   <SERVER><平台>/latest.json = {"data": base64(清单 JSON), "sig": base64(RSA-SHA256 签名)}，验签公钥和 boot.gd 同一个；
#   清单 {"plat","content","build","native","notes","pck":{"url","size","sha256"},"full":{"url","size"}}（url 相对平台目录）。
#   - native 一样（同一个引擎和导出设置）：只下 pck（游戏脚本 + 素材），存到 user://update/，验过大小和 SHA-256 后记进 state.json，
#     下次启动由 boot.gd 再验一遍签名和内容后挂上（iOS 不用重新签名安装）；
#   - native 不一样：要装完整新包（Mac / 安卓给下载链接；iOS 只能用电脑重新签名安装）。
# 这里从不删 pck：本次运行正挂着的旧更新包如果被删，后面再读包内文件（换图、换车、换天气）会失败；旧包和没下完的 *.part 由下次启动的 boot.gd 清理。
# boot.gd 丢掉的更新包（连续几次没能进主菜单）记在 state.json 的 dropped_build：自动检查不再提示这个 build，只有用户手动“检查更新”才提示。
# 下载内容的真假只看签名和 SHA-256，所以 TLS 证书校验失败（IP 证书、老系统）时可以退回不校验证书的 HTTPS 再试（latest.json 和 pck 都是）。

signal changed

const SERVER := "https://8.148.152.154/apexdrift/"
const DIR := "user://update/"
const PckUpdate := preload("res://scripts/pck_update.gd")
const TMP := "download.part"      # 下载中的临时文件
const CHECK_TIMEOUT := 20.0       # latest.json 很小：整次请求最多 20 秒
const STALL_MS := 30000           # pck 约 100MB 不设总时长（HTTPRequest.timeout 是整次请求的总时长，慢网必超），30 秒没有进度才算卡住
enum S { IDLE, CHECKING, LATEST, AVAILABLE, NEED_FULL, DOWNLOADING, VERIFYING, READY, ERROR }

var state: int = S.IDLE
var info := {}                # 现在跑的版本（res://build.json，挂了更新包时是更新包里的）
var base := {}                # 安装包自带的版本（boot.gd 挂包前读的那份由 state.json 判断；这里只用来显示）
var latest := {}              # 服务器上的清单（已验签）
var _latest_raw := ""
var msg := ""
var progress := 0.0
var plat := ""
var _http: HTTPRequest
var _unsafe := false          # 证书校验失败后退回不校验证书
var _mode := ""               # "check" / "pck" / "range"
var _task := -1
var _task_ok := false
var _reuse_plan: Dictionary = {}
var _ranges: Array[Vector2i] = []
var _patch_file := ""
var _patch_retries := 0
var _range_i := 0
var _delta_total := 0
var _delta_got := 0
var _user_asked := false
var _stall_bytes := -1        # 卡住检测：上次看到的已下载字节数和时间
var _stall_t := 0

func _ready() -> void:
	info = _read_json("res://build.json")
	plat = String(info.get("plat", ""))
	_http = HTTPRequest.new()
	_http.timeout = CHECK_TIMEOUT
	_http.use_threads = true
	add_child(_http)
	_http.request_completed.connect(_on_done)

# 版本号格式和 UE 主菜单右下角一样：v<内容版本> · <build>（ui_parity H1）
func version_text() -> String:
	var t := "v%s" % String(info.get("content", "?"))
	if int(info.get("build", 0)) > 0:
		t += " · %d" % int(info.get("build", 0))
	return t

# 正式包才检查（CI 写进 build.json 的平台是 mac / ios / android）
func supported() -> bool:
	return plat in ["mac", "ios", "android"]

func check(user := false) -> void:
	_user_asked = user
	if not supported():
		state = S.LATEST if user else S.IDLE
		msg = "开发版不检查更新"
		changed.emit()
		return
	if state == S.DOWNLOADING or state == S.VERIFYING or state == S.CHECKING:
		return
	state = S.CHECKING
	msg = ""
	changed.emit()
	_fetch("check", SERVER + plat + "/latest.json", "")

func _fetch(mode: String, url: String, to_file: String) -> void:
	_mode = mode
	_http.cancel_request()
	_http.download_file = to_file
	var ranged := mode in ["range", "patch"]
	var request_headers := PackedStringArray()
	_http.body_size_limit = -1
	if ranged:
		var span := _ranges[_range_i]
		request_headers = PackedStringArray(["Range: bytes=%d-%d" % [span.x, span.x + span.y - 1], "Accept-Encoding: identity"])
		_http.body_size_limit = span.y
	_http.accept_gzip = not ranged
	_http.timeout = CHECK_TIMEOUT if mode == "check" else 0.0
	_http.set_tls_options(TLSOptions.client_unsafe() if _unsafe else TLSOptions.client())
	_stall_bytes = -1
	_stall_t = Time.get_ticks_msec()
	var err := _http.request(url, request_headers)
	if err != OK and mode == "patch":
		_retry_patch()
	elif err != OK:
		_fail("连不上更新服务器（%d）" % err)

func _on_done(result: int, code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	# 卡住被取消、或已经失败之后才到的结果：不管
	if (_mode == "check" and state != S.CHECKING) or (_mode != "check" and state != S.DOWNLOADING):
		return
	if result == HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR and not _unsafe:
		# IP 地址证书在部分系统上验不过：内容靠签名保证，换不校验证书的 HTTPS 再试一次（latest.json 和 pck 都一样）
		_unsafe = true
		if _mode == "check":
			_fetch("check", SERVER + plat + "/latest.json", "")
		elif _mode == "patch":
			_next_patch()
		elif _mode == "range":
			_fetch("range", _pck_url(), "")
		else:
			_fetch("pck", _pck_url(), DIR + TMP)
		return
	if _mode in ["range", "patch"]:
		_range_done(result, code, headers, body)
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail("更新服务器没有响应（%d / HTTP %d）" % [result, code])
		return
	if _mode == "check":
		_on_manifest(body.get_string_from_utf8())
	else:
		_verify_download()

func _on_manifest(raw: String) -> void:
	var m := verify(raw)
	if m.is_empty():
		_fail("更新清单签名不对，已忽略")
		return
	if String(m.get("plat", "")) != plat:
		_fail("更新清单平台不对")
		return
	latest = m
	_latest_raw = raw
	var b := int(m.get("build", 0))
	var have := int(info.get("build", 0))
	var st := _read_json(DIR + "state.json")
	var st_build := int(st.get("build", 0)) if st.has("file") else 0
	var dropped := int(st.get("dropped_build", -1))
	if b <= have or st_build >= b:
		state = S.READY if st_build > have else S.LATEST
		msg = "已是最新版本" if state == S.LATEST else "更新已下好，重开游戏生效"
	elif b == dropped and not _user_asked:
		# 这个 build 上次挂上后连续几次没能进主菜单（boot.gd 丢掉了）：自动检查不再提示
		state = S.IDLE
		msg = ""
	elif String(m.get("native", "")) != String(info.get("native", "")) or _pck_url() == "":
		state = S.NEED_FULL
		msg = "新版本 v%s 需要重新安装" % String(m.get("content", ""))
	else:
		state = S.AVAILABLE
		msg = "发现新版本 v%s（build %d）%s" % [String(m.get("content", "")), b, "（这个版本上次没能正常启动）" if b == dropped else ""]
	changed.emit()

# 清单里 pck 的地址：只能是平台目录下 pck/ 里的文件
func _pck_url() -> String:
	var p: Dictionary = latest.get("pck", {})
	var u := String(p.get("url", ""))
	if not u.begins_with("pck/") or u.contains("..") or u.contains("\\") or u.contains("://"):
		return ""
	return SERVER + plat + "/" + u

func offers_delta() -> bool:
	var layout: Variant = latest.get("pck", {}).get("reuse")
	return layout is Dictionary and int(layout.get("v", 0)) == 1

func size_mb() -> float:
	var p: Dictionary = latest.get("pck", {})
	return float(p.get("size", 0)) / 1048576.0

func _patch_url() -> String:
	var patch: Dictionary = latest.get("pck", {}).get("patch", {})
	var sha := String(patch.get("sha256", ""))
	if not offers_delta() or patch.get("kind", "") != "apd1" or int(patch.get("build", -1)) != int(info.get("build", 0)):
		return ""
	if sha.length() != 64 or not sha.is_valid_hex_number(false) or patch.get("url", "") != "patch/" + sha:
		return ""
	var size := int(patch.get("size", 0))
	if size <= 4 or size >= int(latest["pck"]["size"]):
		return ""
	return SERVER + plat + "/patch/" + sha

func download_text() -> String:
	var bytes := _delta_total
	if state == S.AVAILABLE and _patch_url() != "":
		bytes = int(latest["pck"]["patch"]["size"])
	if bytes <= 0:
		return "正在下载更新 %d%%" % int(progress * 100.0)
	var amount := bytes / 1048576.0
	var prefix := "差异更新" if state == S.AVAILABLE else "已下载 %d%%" % int(progress * 100.0)
	return "%s · %.2f MiB · 节省 %.1f MiB" % [prefix, amount, size_mb() - amount]

func _start_patch() -> void:
	var patch: Dictionary = latest["pck"]["patch"]
	_patch_file = DIR + String(patch["sha256"]) + ".resume"
	for entry in DirAccess.get_files_at(DIR):
		if entry.ends_with(".resume") and DIR + entry != _patch_file:
			DirAccess.remove_absolute(DIR + entry)
	_delta_total = int(patch["size"])
	var saved := FileAccess.open(_patch_file, FileAccess.READ_WRITE if FileAccess.file_exists(_patch_file) else FileAccess.WRITE_READ)
	if saved == null:
		_fallback_patch()
		return
	_delta_got = saved.get_length()
	saved.close()
	if _delta_got > _delta_total:
		_fallback_patch()
		return
	msg = ""
	_patch_retries = 0
	_next_patch()

func _next_patch() -> void:
	if _delta_got < _delta_total:
		_ranges.clear()
		_ranges.append(Vector2i(_delta_got, mini(PckUpdate.REQUEST_BYTES, _delta_total - _delta_got)))
		_fetch("patch", _patch_url(), "")
		return
	_mode = "patch"
	state = S.VERIFYING
	changed.emit()
	_task = WorkerThreadPool.add_task(func():
		_task_ok = PckUpdate.apply_patch(latest["pck"], _patch_file, DIR + TMP))

func _fallback_patch() -> void:
	DirAccess.remove_absolute(_patch_file)
	state = S.DOWNLOADING
	_delta_total = 0
	_delta_got = 0
	_ranges.clear()
	progress = 0.0
	_start_resources()

func _retry_patch() -> void:
	_patch_retries += 1
	if _patch_retries <= 2:
		_next_patch()
	else:
		_fallback_patch()

func start() -> void:
	if state != S.AVAILABLE and state != S.ERROR:
		return
	var url := _pck_url()
	if latest.is_empty() or url == "":
		return
	DirAccess.make_dir_recursive_absolute(DIR)
	state = S.DOWNLOADING
	progress = 0.0
	_delta_total = 0
	_delta_got = 0
	_range_i = 0
	_ranges.clear()
	if _patch_url() != "":
		_start_patch()
	else:
		_start_resources()

func _start_resources() -> void:
	if offers_delta():
		msg = "正在比对本地资源…"
		_mode = "range"
		var pack: Dictionary = latest["pck"]
		_reuse_plan = {}
		_task = WorkerThreadPool.add_task(func():
			_reuse_plan = PckUpdate.prepare(pack["reuse"], int(pack["size"]), DIR + TMP))
		changed.emit()
	else:
		_start_full()

func _start_full() -> void:
	_delta_total = 0
	msg = ""
	progress = 0.0
	changed.emit()
	_fetch("pck", _pck_url(), DIR + TMP)

func _begin_delta() -> void:
	if _reuse_plan.has("error"):
		_fail(String(_reuse_plan["error"]))
		return
	if _reuse_plan.is_empty():
		_start_full()
		return
	_ranges = _reuse_plan["ranges"]
	_delta_total = _reuse_plan["bytes"]
	_reuse_plan.clear()
	if _ranges.is_empty():
		_verify_download()
		return
	msg = ""
	changed.emit()
	print("[APEX] 差异更新：%d 字节，整包 %d 字节" % [_delta_total, int(latest["pck"]["size"])])
	_fetch("range", _pck_url(), "")

func _range_done(result: int, code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	if _mode == "patch" and code in [200, 404, 416]:
		_fallback_patch()
		return
	if code == 200 or code == 416:
		_start_full()
		return
	var span := _ranges[_range_i]
	var size := _delta_total if _mode == "patch" else int(latest["pck"]["size"])
	var wanted := "bytes %d-%d/%d" % [span.x, span.x + span.y - 1, size]
	var content_range := ""
	for header in headers:
		if header.to_lower().begins_with("content-range:"):
			content_range = header.substr(14).strip_edges()
			break
	if result != HTTPRequest.RESULT_SUCCESS or code != 206 or body.size() != span.y or content_range != wanted:
		if _mode == "patch":
			_retry_patch()
			return
		_fail("下载差异数据失败（%d / HTTP %d）" % [result, code])
		return
	var f := FileAccess.open(_patch_file if _mode == "patch" else DIR + TMP, FileAccess.READ_WRITE)
	if f == null:
		_fail("无法打开更新文件")
		return
	f.seek(span.x)
	if not f.store_buffer(body):
		_fail("保存差异数据失败，请检查可用空间")
		return
	f.close()
	_delta_got += span.y
	if _mode == "patch":
		_patch_retries = 0
		_next_patch()
		return
	_range_i += 1
	if _range_i == _ranges.size():
		_verify_download()
	else:
		_fetch("range", _pck_url(), "")

func _process(_dt: float) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if state == S.DOWNLOADING:
			_begin_delta()
		elif state == S.VERIFYING:
			if _mode == "patch":
				if not _task_ok:
					_fallback_patch()
					return
				DirAccess.remove_absolute(_patch_file)
			_finish_verify()
		return
	if state == S.DOWNLOADING:
		var got := _http.get_downloaded_bytes()
		var now := Time.get_ticks_msec()
		if got != _stall_bytes:
			_stall_bytes = got
			_stall_t = now
		elif now - _stall_t > STALL_MS:
			_http.cancel_request()
			if _mode == "patch":
				_retry_patch()
				return
			_fail("下载卡住（30 秒没有进度），请稍后重试")
			return
		var total := _http.get_body_size()
		if _mode in ["range", "patch"]:
			got += _delta_got
			total = _delta_total
		if total <= 0:
			total = int(latest.get("pck", {}).get("size", 0))
		var p := float(got) / maxf(1.0, float(total))
		if absf(p - progress) > 0.004:
			progress = clampf(p, 0.0, 1.0)
			changed.emit()

# 校验放到工作线程（100 MB 的 SHA-256 在手机上要零点几秒，不卡画面）
func _verify_download() -> void:
	state = S.VERIFYING
	changed.emit()
	_task_ok = false
	_task = WorkerThreadPool.add_task(_hash_task)

func _hash_task() -> void:
	var p: Dictionary = latest["pck"]
	var f := FileAccess.open(DIR + TMP, FileAccess.READ)
	if f == null or f.get_length() != int(p.get("size", -1)):
		return
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		hc.update(f.get_buffer(1 << 20))
	_task_ok = hc.finish().hex_encode() == String(p.get("sha256", "")).to_lower()

func _finish_verify() -> void:
	if not _task_ok:
		DirAccess.remove_absolute(DIR + TMP)
		_fail("下载的更新包校验不对，已删除")
		return
	var b := int(latest.get("build", 0))
	var fname := "apex-%s-%d.pck" % [plat, b]
	# 不删任何旧包（可能正挂着）；新包改好名、写好 state.json，下次启动由 boot.gd 挂上并清掉别的
	if DirAccess.rename_absolute(DIR + TMP, DIR + fname) != OK:
		DirAccess.remove_absolute(DIR + TMP)
		_fail("保存更新包失败")
		return
	if not _write_json(DIR + "state.json", {"build": b, "file": fname, "manifest": _latest_raw, "fails": 0}):
		_fail("写不了更新记录")
		return
	state = S.READY
	msg = "更新已下好"
	changed.emit()

func can_restart() -> bool:
	return OS.get_name() in ["macOS", "Windows", "Linux"]

# 桌面上直接重启生效；手机上要用户自己关掉再开
func restart() -> void:
	if not can_restart():
		return
	OS.set_restart_on_exit(true, OS.get_cmdline_args())
	get_tree().quit()

# 完整安装包的地址：只能是平台目录下 full/ 里的文件
func full_url() -> String:
	var fu: Dictionary = latest.get("full", {})
	var u := String(fu.get("url", ""))
	if not u.begins_with("full/") or u.contains("..") or u.contains("\\") or u.contains("://"):
		return ""
	return SERVER + plat + "/" + u

func _fail(why: String) -> void:
	state = S.ERROR if _user_asked or _mode != "check" else S.IDLE
	msg = why
	print("[APEX] 更新：", why)
	changed.emit()

# 进到主菜单：更新包（如果挂了）能用，清掉 boot.gd 的失败计数
static func mark_booted() -> void:
	var st := _read_json(DIR + "state.json")
	if st.is_empty() or int(st.get("fails", 0)) == 0:
		return
	st["fails"] = 0
	_write_json(DIR + "state.json", st)

# 和 boot.gd 同一套验签
static func verify(raw: String) -> Dictionary:
	var j = _json(raw)
	if not (j is Dictionary):
		return {}
	var data := Marshalls.base64_to_raw(String(j.get("data", "")))
	var sig := Marshalls.base64_to_raw(String(j.get("sig", "")))
	if data.is_empty() or sig.is_empty():
		return {}
	var key := CryptoKey.new()
	if key.load_from_string(PUBKEY, true) != OK:
		return {}
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(data)
	if not Crypto.new().verify(HashingContext.HASH_SHA256, hc.finish(), sig, key):
		return {}
	var m = _json(data.get_string_from_utf8())
	return m if m is Dictionary else {}

static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v = _json(FileAccess.get_file_as_string(path))
	return v if v is Dictionary else {}

# 先写临时文件再改名（和 boot.gd 一样，写到一半被杀不会留下半个 state.json）
static func _write_json(path: String, d: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(DIR)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(d))
	f.close()
	if DirAccess.rename_absolute(tmp, path) == OK:
		return true
	DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(tmp, path) == OK

const PUBKEY := """-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAvZzENrQIuVz8Sk+6j8Kt
xF9biaBlu+SHk+ivaLBEyhOAOCEg9n9bDn8GOuB2EIrFGsy2RfhUDLYSREogRMZP
cgP0zNnOknnD0XyJUptz5aMxgYLyS4HkcjeKs0P9E83kT2hCjrThhZX1Susx4OfI
DpDfBMumWkHmh9whwRhks4IC4DiklHnrsWpvWcieU6hasTysqSkh9kWPnbEb5YGt
AyX2QcDkGVV8TuCmvQDj1CrNK1fMRAGWQrpXC+XIfw8CdPvogu6kETDn9q8ptjkE
voEPJzwwrDheiHUnoHtauXCNx/4G7mB9/GBgvTXqs9RvsemITzuFjjUjBbd2ZnMQ
swIDAQAB
-----END PUBLIC KEY-----"""


# 解析 JSON；坏数据返回 null，不在日志里打 ERROR（JSON.parse_string 遇到坏数据会打引擎错误，测试“坏清单验不过”时刷屏）
static func _json(s: String):
	var p := JSON.new()
	if p.parse(s) != OK:
		return null
	return p.data
