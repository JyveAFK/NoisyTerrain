extends SceneTree
## Checks the mesas (mesa_strength in the settings):
##  1. Without them, nothing else of theirs changes the land. With them, only dry land above the sea changes.
##  2. The steps go up all the way and have no breaks in them.
##  3. There are level tops as well as cliffs.
##  4. Cells with turned squares have the same squares, all facing up, and a coarser cell's ground is worked out as it is drawn.
## Fails with an exit code. Run: godot --headless --path . -s tools/mesa_test.gd

var _failures: int = 0


func _init() -> void:
	_run()


func _check(what: String, ok: bool, detail: String) -> void:
	print("%s  %s  (%s)" % ["ok   " if ok else "FAIL ", what, detail])
	if not ok:
		_failures += 1


func _run() -> void:
	var plain: NoiseTerrainSettings = NoiseTerrainSettings.new()
	await plain.prepare()
	var off: NoiseTerrainSettings = NoiseTerrainSettings.new()
	off.mesa_height = 900.0
	off.mesa_scale = 700.0
	await off.prepare()
	var mesas: NoiseTerrainSettings = NoiseTerrainSettings.new()
	mesas.mesa_strength = 1.0
	await mesas.prepare()

	var differ: int = 0
	var strayed: int = 0
	var raised: int = 0
	var level: int = 0
	var steep: int = 0
	for j: int in 300:
		for i: int in 300:
			var x: float = float(i - 150) * 211.0
			var z: float = float(j - 150) * 211.0
			var before: float = plain.height(x, z)
			var after: float = mesas.height(x, z)
			if off.height(x, z) != before:
				differ += 1
			if after == before:
				continue
			if plain.moisture(x, z) > 0.42 or after < plain.sea_level - plain.lake_depth * 2.0:
				strayed += 1
			if after > before + 60.0:
				raised += 1
				var slope: float = Vector2(mesas.height(x + 2.0, z) - after, mesas.height(x, z + 2.0) - after).length() / 2.0
				if slope < 0.2:
					level += 1
				elif slope > 1.2:
					steep += 1
	_check("off: the land is as it was", differ == 0, "%d of 90000 places differ" % differ)
	_check("on: only dry land changes", strayed == 0 and raised > 0, "%d raised, %d where they should not be" % [raised, strayed])
	_check("level tops and cliffs", level * 3 > raised and steep * 20 > raised, "%d level and %d steep of %d" % [level, steep, raised])

	var falls: int = 0
	var biggest: float = 0.0
	var last: float = mesas._step_height(-50.0)
	for i: int in range(1, 100000):
		var h: float = mesas._step_height(-50.0 + float(i) * 0.01)
		if h < last - 0.001:
			falls += 1
		biggest = maxf(biggest, h - last)
		last = h
	_check("steps only go up, without breaks", falls == 0 and biggest < 0.2, "%d falls, at most %.3f m for each cm" % [falls, biggest])
	_test_squares(mesas)
	quit(1 if _failures > 0 else 0)


func _test_squares(settings: NoiseTerrainSettings) -> void:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	var n: int = terrain.cell_resolution
	terrain._make_pieces()
	var gw: int = n + 3
	var vw: int = n + 1
	var step: float = settings.cell_size / 2.0 / float(n)
	var ox: float = 5.0 * settings.cell_size / 2.0
	var oz: float = 5.0 * settings.cell_size / 2.0
	var heights: PackedFloat32Array = PackedFloat32Array()
	for j: int in gw:
		for i: int in gw:
			heights.append(settings.height(ox + float(i - 1) * step, oz + float(j - 1) * step))
	var indices: PackedInt32Array = terrain._turn_squares(heights)
	var turned: int = 0
	var wrong: int = 0
	var apart: float = 0.0
	# A cell one level finer, in this one's first corner.
	var fine: Vector3i = Vector3i(2, 10, 10)
	var fine_heights: PackedFloat32Array = PackedFloat32Array()
	for j: int in gw:
		for i: int in gw:
			fine_heights.append(settings.height(ox + float(i - 1) * step * 0.5, oz + float(j - 1) * step * 0.5))
	for j: int in n:
		for i: int in n:
			var at: int = terrain._square_at[j * n + i]
			var corners: Dictionary = {}
			var area: float = 0.0
			for t: int in 2:
				var p: Array[Vector2] = []
				for c: int in 3:
					var v: int = indices[at + t * 3 + c]
					corners[v] = true
					p.append(Vector2(float(v % vw), floorf(float(v) / float(vw))))
				var piece: float = (p[1] - p[0]).cross(p[2] - p[0])
				area += piece if piece > 0.0 else -10.0
			var a: int = j * vw + i
			if corners.size() != 4 or not corners.has_all([a, a + 1, a + vw, a + vw + 1]) or area != 2.0:
				wrong += 1
			var is_turned: bool = indices[at + 2] == a + vw + 1
			turned += 1 if is_turned else 0
			if i * 2 + 1 <= n and j * 2 + 1 <= n:
				# The middle of a square lies on its diagonal.
				var g: int = (j + 1) * gw + i + 1
				var drawn: float = (heights[g] + heights[g + gw + 1]) * 0.5 if is_turned else (heights[g + 1] + heights[g + gw]) * 0.5
				var worked_out: float = NoiseTerrain._coarse_height(settings, fine, 1, i * 2 + 1, j * 2 + 1, n, fine_heights, gw, ox, oz, step * 0.5, true)
				apart = maxf(apart, absf(drawn - worked_out))
	_check("turned squares are whole", wrong == 0 and turned > 100, "%d turned, %d wrong" % [turned, wrong])
	_check("coarser ground as it is drawn", apart < 0.01, "at most %.4f m apart" % apart)
	terrain.free()
