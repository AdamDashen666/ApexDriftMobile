extends RefCounted

const MAX_FILES := 10000
const IO_BYTES := 1 << 20
const REQUEST_BYTES := 4 << 20


static func prepare(layout: Dictionary, size: int, target_path: String) -> Dictionary:
	if int(layout.get("v", 0)) != 1 or size <= 0 or size > 0x7fffffff:
		return {}
	var files: Variant = layout.get("files")
	var fetch: Variant = layout.get("fetch")
	if not (files is Array and fetch is Array) or files.is_empty() or files.size() > MAX_FILES or fetch.size() > MAX_FILES:
		return {}
	var target := FileAccess.open(target_path, FileAccess.WRITE)
	if target == null or target.resize(size) != OK:
		return {"error": "无法创建更新文件，请检查可用空间"}
	var missing: Array[Vector2i] = []
	var reused_bytes := 0
	for span in fetch:
		if not _valid_span(span, 2, size):
			return {}
		missing.append(Vector2i(int(span[0]), int(span[1])))
	for resource in files:
		if not _valid_span(resource, 4, size) or not (resource[2] is String and resource[3] is String):
			return {}
		var offset := int(resource[0])
		var count := int(resource[1])
		var path: String = resource[2]
		var digest: String = resource[3]
		if not _valid_resource(path) or digest.length() != 64 or not digest.is_valid_hex_number(false):
			return {}
		var source := FileAccess.open("res://" + path, FileAccess.READ)
		if source == null or source.get_length() != count:
			missing.append(Vector2i(offset, count))
			continue
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		target.seek(offset)
		var copied := 0
		while copied < count:
			var block := source.get_buffer(mini(IO_BYTES, count - copied))
			if block.is_empty():
				break
			if not target.store_buffer(block):
				return {"error": "保存更新失败，请检查可用空间"}
			hash.update(block)
			copied += block.size()
		if copied != count or hash.finish().hex_encode() != digest:
			missing.append(Vector2i(offset, count))
		else:
			reused_bytes += count
	target.close()
	if reused_bytes == 0:
		return {}
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x)
	var runs: Array[Vector2i] = []
	var total := 0
	for span in missing:
		total += span.y
		if not runs.is_empty():
			var end := runs[-1].x + runs[-1].y
			if span.x < end:
				return {}
			if end == span.x:
				runs[-1].y += span.y
				continue
		runs.append(span)
	if total >= size:
		return {}
	var requests: Array[Vector2i] = []
	for run in runs:
		var offset := run.x
		while offset < run.x + run.y:
			var count := mini(REQUEST_BYTES, run.x + run.y - offset)
			requests.append(Vector2i(offset, count))
			offset += count
	return {"ranges": requests, "bytes": total}


static func _valid_span(entry: Variant, columns: int, size: int) -> bool:
	if not (entry is Array) or entry.size() != columns:
		return false
	if not ((entry[0] is float or entry[0] is int) and (entry[1] is float or entry[1] is int)):
		return false
	return entry[0] >= 0 and entry[1] > 0 and entry[0] + entry[1] <= size and entry[0] == int(entry[0]) and entry[1] == int(entry[1])


static func _valid_resource(path: String) -> bool:
	if path.contains(":") or path.contains("\\"):
		return false
	for part in path.split("/"):
		if part in ["", ".", ".."]:
			return false
	return true


# APD1：按新清单布局复制同名资源，再覆盖变化的数据块。最终仍校验完整包。
static func apply_patch(pack: Dictionary, patch_path: String, target_path: String) -> bool:
	if FileAccess.get_sha256(patch_path) != pack["patch"]["sha256"]:
		return false
	var patch := FileAccess.open(patch_path, FileAccess.READ)
	var size := int(pack["size"])
	if patch == null or patch.get_buffer(4).get_string_from_ascii() != "APD1" or size <= 0 or size > 0x7fffffff:
		return false
	var target := FileAccess.open(target_path, FileAccess.WRITE)
	if target == null or target.resize(size) != OK:
		return false
	for resource in pack["reuse"]["files"]:
		if not _valid_span(resource, 4, size) or not _valid_resource(resource[2]):
			return false
		var source := FileAccess.open("res://" + resource[2], FileAccess.READ)
		if source == null:
			continue
		target.seek(int(resource[0]))
		var count := mini(source.get_length(), int(resource[1]))
		while count > 0:
			var block := source.get_buffer(mini(IO_BYTES, count))
			if block.is_empty() or not target.store_buffer(block):
				return false
			count -= block.size()
	while patch.get_position() < patch.get_length():
		if patch.get_length() - patch.get_position() < 8:
			return false
		var offset := patch.get_32()
		var length := patch.get_32()
		if length <= 0 or offset + length > size or length > patch.get_length() - patch.get_position():
			return false
		target.seek(offset)
		while length > 0:
			var block := patch.get_buffer(mini(IO_BYTES, length))
			if block.is_empty() or not target.store_buffer(block):
				return false
			length -= block.size()
	target.close()
	return FileAccess.get_sha256(target_path) == pack["sha256"]
