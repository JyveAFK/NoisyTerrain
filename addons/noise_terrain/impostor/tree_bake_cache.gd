class_name TreeBakeCache
extends RefCounted
## Keeps baked trees (flat cards, impostors and how they shade themselves) on disk, so the next start loads them instead of
## rendering them again. A bake is filed under a hash of everything that shapes it: the model, its
## materials and textures, the bake settings, the renderer and the Godot version. Change any of them and
## the name no longer matches, so the tree is baked afresh. A damaged file counts as missing.

## Raise this after changing how a card or an impostor is baked: older files are then ignored.
const VERSION: int = 1
const _MAGIC: String = "NTBK"
const _ENDING: String = ".bake"
# What is kept of a TreeImpostor just as it is.
const _PLAIN: Array[String] = ["views", "tile_size", "center", "radius", "height", "slices", "triangles", "opaque"]

## Where the files go. Safe to delete at any time.
var folder: String = "user://noise_terrain_cache"
## The oldest files are deleted once they take more than this in all.
var max_mb: float = 100.0


## The file name for a bake of this model with these settings. Empty = it can't be told whether the model
## has changed (it has a shader of your own, for example), so its bake must not be kept.
func key(kind: String, mesh: Mesh, bake_settings: Dictionary) -> String:
	var hashing: HashingContext = HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	var about: Array = [VERSION, kind, bake_settings, Engine.get_version_info().string, NoiseTerrain.is_compatibility_renderer()]
	about.append(mesh.get_aabb())
	hashing.update(var_to_bytes(about))
	for s: int in mesh.get_surface_count():
		hashing.update(var_to_bytes(mesh.surface_get_arrays(s)))
		var material: Material = mesh.surface_get_material(s)
		if material == null and mesh is PrimitiveMesh:
			material = (mesh as PrimitiveMesh).material
		if not _add_material(hashing, material):
			return ""
	return hashing.finish().hex_encode()


## Adds every saved property of a material to the hash. False if one can't be read.
static func _add_material(hashing: HashingContext, material: Material) -> bool:
	if material == null:
		hashing.update(var_to_bytes("no material"))
		return true
	if not material is BaseMaterial3D:
		return false
	hashing.update(var_to_bytes(material.get_class()))
	for property: Dictionary in material.get_property_list():
		var title: String = property.name
		if not (int(property.usage) & PROPERTY_USAGE_STORAGE) or title.begins_with("resource_"):
			continue
		var value: Variant = material.get(title)
		hashing.update(var_to_bytes(title))
		if not value is Object:
			hashing.update(var_to_bytes(value))
		elif value is Material:
			if not _add_material(hashing, value as Material):
				return false
		elif value is Texture2D:
			var image: Image = (value as Texture2D).get_image()
			if image == null or image.is_empty():
				return false
			hashing.update(var_to_bytes([image.get_width(), image.get_height(), image.get_format()]))
			hashing.update(image.get_data())
		else:
			return false
	return true


func load_card(name: String) -> Image:
	return _unpack_image(_read(name).get("card"))


func save_card(name: String, image: Image) -> void:
	_write(name, {"card": _pack_image(image)})


func load_impostor(name: String) -> TreeImpostor:
	var started: int = Time.get_ticks_msec()
	var data: Dictionary = _read(name)
	var atlas: Image = _unpack_image(data.get("atlas"))
	if atlas == null:
		return null
	var imp: TreeImpostor = TreeImpostor.new()
	imp.atlas = ImageTexture.create_from_image(atlas)
	var normals: Image = _unpack_image(data.normal_atlas)
	if normals != null:
		imp.normal_atlas = ImageTexture.create_from_image(normals)
	var sun: Image = _unpack_image(data.get("sun_atlas"))
	if sun != null:
		imp.sun_atlas = ImageTexture.create_from_image(sun)
	for property: String in _PLAIN:
		imp.set(property, data[property])
	for layout: Dictionary in data.layouts:
		layout.texture = ImageTexture.create_from_image(_unpack_image(layout.texture))
		imp.layouts.append(layout)
	imp.bake_seconds = float(Time.get_ticks_msec() - started) / 1000.0
	return imp


## Keeps an impostor, unless a view of it came out blank: a bad render must not come back at every start.
func save_impostor(name: String, imp: TreeImpostor) -> void:
	if name.is_empty():
		return
	var atlas: Image = imp.atlas.get_image()
	var normals: Image = imp.normal_atlas.get_image() if imp.normal_atlas != null else null
	var sun: Image = imp.sun_atlas.get_image() if imp.sun_atlas != null else null
	if _has_blank_view(atlas, imp) or (normals != null and _has_blank_view(normals, imp)) or (sun != null and _has_blank_view(sun, imp)):
		print("[NoiseTerrain] tree cache: a view came out blank, so this bake is not kept")
		return
	var data: Dictionary = {"atlas": _pack_image(atlas), "normal_atlas": _pack_image(normals), "sun_atlas": _pack_image(sun)}
	for property: String in _PLAIN:
		data[property] = imp.get(property)
	var layouts: Array[Dictionary] = []
	for layout: Dictionary in imp.layouts:
		var copy: Dictionary = layout.duplicate()
		copy.texture = _pack_image((layout.texture as Texture2D).get_image())
		layouts.append(copy)
	data.layouts = layouts
	_write(name, data)


## The numbers of TreeSunShade. Empty = there are none.
func load_sun_shade(name: String) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = []
	out.assign(_read(name).get("sun_shade", []) as Array)
	return out


func save_sun_shade(name: String, shade: Array[PackedFloat32Array]) -> void:
	_write(name, {"sun_shade": Array(shade)})


static func _has_blank_view(atlas: Image, imp: TreeImpostor) -> bool:
	var size: Vector2i = Vector2i(imp.tile_size, imp.tile_size)
	for y: int in imp.views:
		for x: int in imp.views:
			if atlas.get_region(Rect2i(Vector2i(x, y) * imp.tile_size, size)).is_invisible():
				return true
	return false


## No image packs to an empty Dictionary, and unpacks to null.
static func _pack_image(image: Image) -> Dictionary:
	if image == null:
		return {}
	return {"width": image.get_width(), "height": image.get_height(), "mipmaps": image.has_mipmaps(),
		"format": image.get_format(), "data": image.get_data()}


static func _unpack_image(packed: Variant) -> Image:
	if not packed is Dictionary or (packed as Dictionary).is_empty():
		return null
	return Image.create_from_data(packed.width, packed.height, packed.mipmaps, packed.format, packed.data)


func _path(name: String) -> String:
	return folder.path_join(name + _ENDING)


## A file is: _MAGIC, the unpacked size, a hash of what follows, then the compressed data.
func _read(name: String) -> Dictionary:
	if name.is_empty() or not FileAccess.file_exists(_path(name)):
		return {}
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(_path(name))
	if bytes.size() <= 44 or bytes.slice(0, 4).get_string_from_ascii() != _MAGIC:
		return {}
	var packed: PackedByteArray = bytes.slice(44)
	if _sha256(packed) != bytes.slice(12, 44):
		return {}
	var data: Variant = bytes_to_var(packed.decompress(bytes.decode_s64(4), FileAccess.COMPRESSION_ZSTD))
	return data if data is Dictionary else {}


func _write(name: String, data: Dictionary) -> void:
	if name.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(folder)
	var raw: PackedByteArray = var_to_bytes(data)
	var packed: PackedByteArray = raw.compress(FileAccess.COMPRESSION_ZSTD)
	var head: PackedByteArray = _MAGIC.to_ascii_buffer()
	head.resize(12)
	head.encode_s64(4, raw.size())
	# Written beside it first, then renamed, so that quitting half way can't leave half a file.
	var draft: String = "%s.%d.tmp" % [_path(name), OS.get_process_id()]
	var file: FileAccess = FileAccess.open(draft, FileAccess.WRITE)
	if file == null:
		push_warning("NoiseTerrain: can't write %s, so trees are baked again next time." % draft)
		return
	file.store_buffer(head + _sha256(packed) + packed)
	var written: bool = file.get_error() == OK
	file.close()
	if not written or DirAccess.rename_absolute(draft, _path(name)) != OK:
		DirAccess.remove_absolute(draft)
		push_warning("NoiseTerrain: can't write %s, so trees are baked again next time." % _path(name))
		return
	_trim(name + _ENDING)


static func _sha256(bytes: PackedByteArray) -> PackedByteArray:
	var hashing: HashingContext = HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(bytes)
	return hashing.finish()


## Deletes the oldest bakes until the rest fit in max_mb. Never the one just written.
func _trim(newest: String) -> void:
	var files: Array[Dictionary] = []
	var total: int = 0
	for file_name: String in DirAccess.get_files_at(folder):
		if not file_name.ends_with(_ENDING):
			continue
		var path: String = folder.path_join(file_name)
		var size: int = FileAccess.get_size(path)
		total += size
		if file_name != newest:
			files.append({"path": path, "size": size, "time": FileAccess.get_modified_time(path)})
	files.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.time < b.time)
	for file: Dictionary in files:
		if float(total) <= max_mb * 1048576.0:
			return
		if DirAccess.remove_absolute(file.path) == OK:
			total -= int(file.size)
