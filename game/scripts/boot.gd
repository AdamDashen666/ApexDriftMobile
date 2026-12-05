extends Node
# 启动入口（main_scene）：有已下载的更新包就先验签、挂上，再进主场景 main.tscn。
# 这个脚本在更新包挂上之前就运行了，更新包里的新版改不了它：所以它不引用任何别的游戏脚本（否则那些脚本会先从安装包里载入，
# 挂上更新包后也还是旧的），验签代码和公钥在这里单独写一份（和 update.gd 同一套）。
# 规则（UE 工程 Tools/update/README.md）：user://update/state.json 记着更新包文件、它的签名清单；
#   每次启动都重新验清单签名、文件名、大小和 SHA-256，对不上就删掉（防止有人换掉下载好的包）；
#   清单的 native（引擎 + 导出设置）必须和安装包自带的一样、build 必须更新；
#   挂载之前删掉 user://update/ 里除了这次要挂的包以外的所有 *.pck 和 *.part（update.gd 自己从不删包：
#   本次运行正挂着的包被删掉的话，后面再读包内文件会失败）；state 里的包校验不过就一起删，什么都不挂；
#   挂上更新包后到进主菜单之前连续失败 MAX_FAILS 次（main.gd 进主菜单时调 Update.mark_booted() 把 fails 清零），
#   就丢掉更新包、用安装包自带的版本，并在 state.json 里记 dropped_build（update.gd 自动检查时不再提示这个 build）。

const DIR := "user://update/"
const MAX_FAILS := 3
const PUBKEY := """-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAvZzENrQIuVz8Sk+6j8Kt
xF9biaBlu+SHk+ivaLBEyhOAOCEg9n9bDn8GOuB2EIrFGsy2RfhUDLYSREogRMZP
cgP0zNnOknnD0XyJUptz5aMxgYLyS4HkcjeKs0P9E83kT2hCjrThhZX1Susx4OfI
DpDfBMumWkHmh9whwRhks4IC4DiklHnrsWpvWcieU6hasTysqSkh9kWPnbEb5YGt
AyX2QcDkGVV8TuCmvQDj1CrNK1fMRAGWQrpXC+XIfw8CdPvogu6kETDn9q8ptjkE
voEPJzwwrDheiHUnoHtauXCNx/4G7mB9/GBgvTXqs9RvsemITzuFjjUjBbd2ZnMQ
swIDAQAB
-----END PUBLIC KEY-----"""

var _keep := ""      # user://update/ 里这次留着的包（文件名）；其余 *.pck、*.part 挂载前删掉
var _use := false    # 这次挂不挂 _keep

func _ready() -> void:
	_render_guard()
	var why := _mount()
	if why != "":
		print("[APEX] 更新包未加载：", why)
	get_tree().change_scene_to_file.call_deferred("res://main.tscn")

# v2.15 极致档换 Forward+ 的防闪退（说明在 gfx.gd；这里不能引用它，三个路径另写一份）：每次用 Forward+ 启动先把次数加一，
# main 跑稳后删掉次数文件；已经连续两次没跑稳（次数 ≥ 2）就删掉覆盖文件（下次启动回到 Mobile 渲染器），写失败标记（以后不再提供，main 提示一次）
const RENDER_CFG := "user://apex_render.cfg"
const RENDER_TRY := "user://apex_render_try.txt"
const RENDER_FAIL := "user://apex_render_fail.txt"

func _render_guard() -> void:
	if RenderingServer.get_current_rendering_method() != "forward_plus" or not FileAccess.file_exists(RENDER_CFG):
		return
	var n := 0
	if FileAccess.file_exists(RENDER_TRY):
		n = FileAccess.get_file_as_string(RENDER_TRY).strip_edges().to_int()
	if n >= 2:
		DirAccess.remove_absolute(RENDER_CFG)
		DirAccess.remove_absolute(RENDER_TRY)
		var f := FileAccess.open(RENDER_FAIL, FileAccess.WRITE)
		if f != null:
			f.store_string("new")
		print("[APEX] Forward+ 连续 %d 次启动没跑稳：下次启动回到 Mobile 渲染器" % n)
		return
	var w := FileAccess.open(RENDER_TRY, FileAccess.WRITE)
	if w != null:
		w.store_string(str(n + 1))

# 返回空串 = 没有更新包或已挂上；否则是没挂上的原因
func _mount() -> String:
	var st := _read_json(DIR + "state.json")
	var why := _pick(st)
	_clean()
	if why != "" or not _use:
		return why
	var path := DIR + _keep
	st["fails"] = int(st.get("fails", 0)) + 1
	_write_json(DIR + "state.json", st)
	if not ProjectSettings.load_resource_pack(path, true):
		st["fails"] = 99
		_write_json(DIR + "state.json", st)
		return "挂载失败"
	print("[APEX] 已加载更新包 %s" % _keep)
	return ""

# 决定这次挂哪个包（设 _keep / _use）；返回没挂的原因
func _pick(st: Dictionary) -> String:
	if not st.has("manifest"):
		return ""    # 没有下载好的更新包（可能只记着 dropped_build）
	var base := _read_json("res://build.json")
	var m := verify(String(st.get("manifest", "")))
	if m.is_empty():
		return _drop("清单签名不对", -1)
	if String(m.get("native", "")) != String(base.get("native", "")) or String(m.get("plat", "")) != String(base.get("plat", "")):
		return _drop("和安装包的引擎 / 平台不一致（装了新的完整包）", -1)
	var build := int(m.get("build", 0))
	if build <= int(base.get("build", 0)):
		return _drop("安装包已经是更新的版本", -1)
	var fname := "apex-%s-%d.pck" % [String(m.get("plat", "")), build]
	if String(st.get("file", "")) != fname:
		return _drop("更新包文件名和清单对不上", -1)
	if OS.get_cmdline_user_args().has("--no-patch"):
		_keep = fname    # 这次不挂，但留着
		return "命令行 --no-patch"
	if int(st.get("fails", 0)) >= MAX_FAILS:
		return _drop("更新包连续 %d 次没能进到主菜单" % MAX_FAILS, build)
	var pck: Dictionary = m.get("pck", {})
	var path := DIR + fname
	if not FileAccess.file_exists(path):
		return _drop("更新包文件不见了", -1)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() != int(pck.get("size", -1)):
		return _drop("更新包大小不对", -1)
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		hc.update(f.get_buffer(1 << 20))
	f.close()
	if hc.finish().hex_encode() != String(pck.get("sha256", "")).to_lower():
		return _drop("更新包内容被改过（SHA-256 不对）", -1)
	_keep = fname
	_use = true
	return ""

# 不用这个包：包文件由 _clean() 删；连续失败丢掉的记下 dropped_build，其他原因整个 state.json 删掉
func _drop(why: String, dropped_build: int) -> String:
	_keep = ""
	_use = false
	if dropped_build > 0:
		_write_json(DIR + "state.json", {"dropped_build": dropped_build})
	else:
		DirAccess.remove_absolute(DIR + "state.json")
	return why

# 挂载之前：删掉 user://update/ 里除了 _keep 以外的所有 *.pck 和 *.part（旧包、没下完的、校验不过的）
func _clean() -> void:
	if not DirAccess.dir_exists_absolute(DIR):
		return
	for fn in DirAccess.get_files_at(DIR):
		if (fn.ends_with(".pck") or fn.ends_with(".part")) and fn != _keep:
			DirAccess.remove_absolute(DIR + fn)

# 验签：latest.json = {"data": base64(清单 JSON), "sig": base64(RSA PKCS#1 v1.5 + SHA-256 签名)}；返回清单，不对返回空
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

# 先写临时文件再改名（写到一半被杀不会留下半个 state.json）
static func _write_json(path: String, d: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(d))
	f.close()
	if DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.remove_absolute(path)
		DirAccess.rename_absolute(tmp, path)


# 解析 JSON；坏数据返回 null，不在日志里打 ERROR（JSON.parse_string 遇到坏数据会打引擎错误，测试“坏清单验不过”时刷屏）
static func _json(s: String):
	var p := JSON.new()
	if p.parse(s) != OK:
		return null
	return p.data
