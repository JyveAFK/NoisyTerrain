extends SceneTree
## Checks the canyons (canyon_strength in the settings), with and without mesas:
##  1. Without them, their other settings change nothing.
##  2. They only ever lower the ground, only in dry land, and leave the water and the sea bed alone.
##  3. Their floors stay above the water.
##  4. No breaks: the ground is never steeper than a cliff should be.
##  5. A canyon can be followed: its floor goes on for a long way.
## Fails with an exit code. Run: godot --headless --path . -s tools/canyon_test.gd

var _failures: int = 0


func _init() -> void:
	_run()


func _check(what: String, ok: bool, detail: String) -> void:
	print("%s  %s  (%s)" % ["ok   " if ok else "FAIL ", what, detail])
	if not ok:
		_failures += 1


func _make(mesas: float, canyons: float) -> NoiseTerrainSettings:
	var settings: NoiseTerrainSettings = NoiseTerrainSettings.new()
	settings.mesa_strength = mesas
	settings.canyon_strength = canyons
	settings.dune_height = 0.0 # Canyons take dunes away, which can lower or raise the ground a little.
	await settings.prepare()
	return settings


func _run() -> void:
	var plain: NoiseTerrainSettings = await _make(0.0, 0.0)
	var off: NoiseTerrainSettings = NoiseTerrainSettings.new()
	off.dune_height = 0.0
	off.canyon_scale = 900.0
	off.canyon_width = 400.0
	off.canyon_depth = 900.0
	await off.prepare()
	var differ: int = 0
	for i: int in 40000:
		var x: float = float(i % 200 - 100) * 311.0
		var z: float = (floorf(float(i) / 200.0) - 100.0) * 311.0
		if plain.height(x, z) != off.height(x, z):
			differ += 1
	_check("off: the land is as it was", differ == 0, "%d of 40000 places differ" % differ)
	for mesas: float in [0.0, 1.0]:
		var name: String = "with mesas" if mesas > 0.0 else "alone"
		await _test_land(name, await _make(mesas, 0.0), await _make(mesas, 1.0))
	quit(1 if _failures > 0 else 0)


func _test_land(name: String, before: NoiseTerrainSettings, after: NoiseTerrainSettings) -> void:
	var raised: int = 0
	var strayed: int = 0
	var cut: int = 0
	var deepest: float = 0.0
	var wet: int = 0
	var steepest: float = 0.0
	for j: int in 300:
		for i: int in 300:
			var x: float = float(i - 150) * 211.0
			var z: float = float(j - 150) * 211.0
			var old: float = before.height(x, z)
			var new: float = after.height(x, z)
			if new > old + 0.001:
				raised += 1
			if new >= old:
				continue
			cut += 1
			deepest = maxf(deepest, old - new)
			if before.moisture(x, z) > 0.42 or old < before.sea_level:
				strayed += 1
			if new < before.sea_level + 1.0:
				wet += 1
			steepest = maxf(steepest, absf(after.height(x + 0.25, z) - new) * 4.0)
			steepest = maxf(steepest, absf(after.height(x, z + 0.25) - new) * 4.0)
	_check(name + ": only lowers dry land", raised == 0 and strayed == 0 and cut > 500, "%d places cut, up to %.0f m, %d raised, %d strayed" % [cut, deepest, raised, strayed])
	_check(name + ": dry floors", wet == 0, "%d under water" % wet)
	_check(name + ": no breaks", steepest < 25.0, "at most %.1f m up for each metre" % steepest)
	# Follow the floor from place to place, over a grid of 40 m squares.
	var side: int = 250
	var floor_here: PackedByteArray = PackedByteArray()
	floor_here.resize(side * side)
	for j: int in side:
		for i: int in side:
			var x: float = 7000.0 + float(i) * 40.0
			var z: float = 7000.0 + float(j) * 40.0
			var line: float = absf(after._canyon.get_noise_2d(x, z)) * after.canyon_scale
			floor_here[j * side + i] = 1 if line < 160.0 and after.height(x, z) < before.height(x, z) - 5.0 else 0
	var longest: int = 0
	for start: int in side * side:
		if floor_here[start] == 0:
			continue
		var open: Array[int] = [start]
		floor_here[start] = 0
		var low: Vector2i = Vector2i(side, side)
		var high: Vector2i = Vector2i.ZERO
		while not open.is_empty():
			var at: int = open.pop_back()
			var spot: Vector2i = Vector2i(at % side, floori(float(at) / float(side)))
			low = low.min(spot)
			high = high.max(spot)
			for step: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var next: Vector2i = spot + step
				if next.x < 0 or next.y < 0 or next.x >= side or next.y >= side or floor_here[next.y * side + next.x] == 0:
					continue
				floor_here[next.y * side + next.x] = 0
				open.append(next.y * side + next.x)
		longest = maxi(longest, maxi(high.x - low.x, high.y - low.y))
	_check(name + ": can be followed", longest * 40 >= 2500, "the longest is %d m from end to end" % (longest * 40))
