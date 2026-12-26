extends SceneTree
## Checks the detailed ground on real hills: what a tile is told about the ground (surface_fields.gd), and which tiles are
## asked for (surface_pages.gd), against the land recipe itself. Fails with an exit code.
## Run: godot --headless --path . -s tools/surface_terrain_test.gd

const PIXEL: float = 0.00107 # 1080p, 60 degrees.
const TOP: int = 8
const ATLAS: int = 32 # The default of atlas_slots.

var _intFailures: int = 0
var _resSettings: NoiseTerrainSettings
var _objFields: SurfaceFields = SurfaceFields.new()
var _dicShapes: Dictionary[Vector3i, SurfaceFields.Shape] = {}


func _init() -> void:
	_run.call_deferred()


func _expect(bolGood: bool, strWhat: String) -> void:
	print("%s: %s" % ["ok" if bolGood else "WRONG", strWhat])
	if not bolGood:
		_intFailures += 1


func _run() -> void:
	_resSettings = load("res://demo/terrain_settings.tres")
	await _resSettings.prepare()
	_objFields.setup(load("res://demo/terrain_surfaces.tres"), _resSettings)
	_test_fields("the demo's land", [Vector2(-4780.0, -12000.0), Vector2(3000.0, -11600.0), Vector2(-3000.0, 60.0)])
	_test_fields("a cell override", [Vector2(2048.0, -2048.0), Vector2(1500.0, -1700.0)])
	_test_shapes()
	# Metres over the ground, pitch, yaw. Places picked for steep, rolling and nearly level ground.
	_test_view(Vector3(-3000.0, 2.0, -12000.0), 14.0, 20.0)
	_test_view(Vector3(-4780.0, 4.0, -12000.0), 18.0, 60.0)
	_test_view(Vector3(3000.0, 3.0, -11600.0), 15.0, 120.0)
	_test_view(Vector3(-7400.0, 1.7, -12000.0), 8.0, 0.0)
	_test_view(Vector3(-3000.0, 60.0, -12000.0), 20.0, 20.0)
	_test_circles(Vector3(-3000.0, 2.0, -12000.0), 14.0)
	_test_circles(Vector3(3000.0, 3.0, -11600.0), 15.0)
	_test_circles(Vector3(-3000.0, 60.0, -12000.0), 20.0)
	_test_flight(120.0, 15.0)
	_test_flight(916.0, 80.0)
	print("all good" if _intFailures == 0 else "%d checks failed" % _intFailures)
	quit(mini(_intFailures, 1))


## What the baker reads at a place on a page (0 to 1): patch noise, height, steepness, moisture.
func _read(imgFields: Image, fltX: float, fltZ: float) -> Color:
	var intSteps: int = imgFields.get_width() - 3
	var vc2At: Vector2 = Vector2(fltX, fltZ) * float(intSteps) + Vector2.ONE
	var vc2i: Vector2i = Vector2i(vc2At.floor())
	var vc2Part: Vector2 = vc2At - vc2At.floor()
	return imgFields.get_pixelv(vc2i).lerp(imgFields.get_pixelv(vc2i + Vector2i(1, 0)), vc2Part.x).lerp(
			imgFields.get_pixelv(vc2i + Vector2i(0, 1)).lerp(imgFields.get_pixelv(vc2i + Vector2i(1, 1)), vc2Part.x), vc2Part.y)


func _test_fields(strWhere: String, vc2PlaceArray: Array[Vector2]) -> void:
	var fltHeightOff: float = 0.0
	var fltMoistOff: float = 0.0
	var fltSteepOff: float = 0.0
	var fltEdgeOff: float = 0.0
	for vc2Place: Vector2 in vc2PlaceArray:
		for intLevel: int in TOP + 1:
			var fltSize: float = float(1 << intLevel)
			var vc3Page: Vector3i = Vector3i(intLevel, floori(vc2Place.x / fltSize), floori(vc2Place.y / fltSize))
			var imgHere: Image = _objFields.make(vc3Page)[0]
			var imgNext: Image = _objFields.make(vc3Page + Vector3i(0, 1, 0))[0]
			for fltAlong: float in [0.0, 0.25, 0.5, 0.75]:
				var colHere: Color = _read(imgHere, 0.5, fltAlong)
				var fltX: float = (float(vc3Page.y) + 0.5) * fltSize
				var fltZ: float = (float(vc3Page.z) + fltAlong) * fltSize
				# Half floats hold heights over 1024 m in steps of 1 m, over 512 m in half metres.
				fltHeightOff = maxf(fltHeightOff, absf(colHere.g - _resSettings.height(fltX, fltZ)))
				fltMoistOff = maxf(fltMoistOff, absf(colHere.a - _resSettings.moisture(fltX, fltZ)))
				fltSteepOff = maxf(fltSteepOff, absf(colHere.b - _steepness(fltX, fltZ)))
				var colEdge: Color = _read(imgHere, 1.0, fltAlong) - _read(imgNext, 0.0, fltAlong)
				fltEdgeOff = maxf(fltEdgeOff, maxf(maxf(absf(colEdge.r), absf(colEdge.g)), maxf(absf(colEdge.b), absf(colEdge.a))))
	_expect(fltHeightOff < 1.0 and fltMoistOff < 0.01, "%s: tiles know its height (%.2f m off at most) and moisture (%.3f)" % [strWhere, fltHeightOff, fltMoistOff])
	_expect(fltSteepOff < 3.0, "   and how steep it is, the same on every level (%.1f degrees off at most)" % fltSteepOff)
	_expect(fltEdgeOff < 0.0001, "   and tiles agree along their edges")


func _steepness(fltX: float, fltZ: float) -> float:
	var fltReach: float = SurfaceFields.STEEP_REACH
	return rad_to_deg(atan(Vector2(_resSettings.height(fltX + fltReach, fltZ) - _resSettings.height(fltX - fltReach, fltZ),
		_resSettings.height(fltX, fltZ + fltReach) - _resSettings.height(fltX, fltZ - fltReach)).length() / (2.0 * fltReach)))


func _get_shape(vc3Page: Vector3i) -> SurfaceFields.Shape:
	if not _dicShapes.has(vc3Page):
		_dicShapes[vc3Page] = _objFields.make(vc3Page, true)[1]
	return _dicShapes[vc3Page]


func _test_shapes() -> void:
	var fltWorst: float = 0.0
	for intPoint: int in 400:
		var fltX: float = -5000.0 + 13.7 * float(intPoint % 20)
		var fltZ: float = -12100.0 + 12.9 * float(floori(float(intPoint) / 20.0))
		var fltHeight: float = _resSettings.height(fltX, fltZ)
		var objShape: SurfaceFields.Shape = _get_shape(Vector3i(TOP, floori(fltX / 256.0), floori(fltZ / 256.0)))
		for intLevel: int in TOP + 1:
			var fltSize: float = float(1 << intLevel)
			var intAt: int = objShape.find(intLevel, floori(fltX / fltSize), floori(fltZ / fltSize))
			fltWorst = maxf(fltWorst, maxf(objShape.fltSquareArray[intAt] - fltHeight, fltHeight - objShape.fltSquareArray[intAt + 1]))
	_expect(fltWorst < 1.0, "the land lies within the heights kept for each square (%.2f m outside at most)" % fltWorst)


## Asks for tiles, telling it the shape of the land first.
func _pick(objPages: SurfacePages, vc3Camera: Vector3, basLook: Basis, fltNow: float) -> void:
	var plnViewArray: Array[Plane] = []
	var fltTall: float = deg_to_rad(30.0)
	var fltWide: float = atan(tan(fltTall) * 16.0 / 9.0)
	for vc3Normal: Vector3 in [Vector3(cos(fltWide), 0.0, sin(fltWide)), Vector3(-cos(fltWide), 0.0, sin(fltWide)),
			Vector3(0.0, cos(fltTall), sin(fltTall)), Vector3(0.0, -cos(fltTall), sin(fltTall))]:
		plnViewArray.append(Plane(basLook * vc3Normal, vc3Camera))
	objPages.pick(vc3Camera, -basLook.z, plnViewArray, PIXEL, 4.0, fltNow)


## Where a ray meets the ground, or INF beyond the reach.
func _hit(vc3Camera: Vector3, vc3Along: Vector3) -> Vector3:
	var fltAlong: float = 0.3
	while fltAlong < 1000.0:
		var vc3At: Vector3 = vc3Camera + vc3Along * fltAlong
		var fltGap: float = vc3At.y - _resSettings.height(vc3At.x, vc3At.z)
		if fltGap < 0.01 + 0.001 * fltAlong:
			return vc3At if Vector2(vc3At.x - vc3Camera.x, vc3At.z - vc3Camera.z).length() < 850.0 else Vector3.INF
		fltAlong += maxf(fltGap * 0.5, 0.004 * fltAlong)
	return Vector3.INF


## Looks along rays through the picture, works out as the shader does which tile each needs, and counts those not asked for.
func _test_view(vc3Place: Vector3, fltDown: float, fltTurn: float) -> void:
	var vc3Camera: Vector3 = Vector3(vc3Place.x, _resSettings.height(vc3Place.x, vc3Place.z) + vc3Place.y, vc3Place.z)
	var basLook: Basis = Basis.from_euler(Vector3(deg_to_rad(-fltDown), deg_to_rad(fltTurn), 0.0))
	var objPages: SurfacePages = SurfacePages.new()
	objPages.setup(40) # Room for everything, so that nothing gets coarser.
	objPages.bolLand = true
	objPages.fltReach = 932.0
	_pick(objPages, vc3Camera, basLook, 0.0)
	for intMissing: int in objPages.get_missing_count():
		objPages.dicShapes[objPages.get_missing_page(intMissing)] = _get_shape(objPages.get_missing_page(intMissing))
	var intStarted: int = Time.get_ticks_usec()
	_pick(objPages, vc3Camera, basLook, 0.0)
	var fltMs: float = float(Time.get_ticks_usec() - intStarted) / 1000.0
	var dicAsked: Dictionary[Vector3i, bool] = {}
	for intMissing: int in objPages.get_missing_count():
		dicAsked[objPages.get_missing_page(intMissing)] = true
	var intRays: int = 0
	var intMissed: int = 0
	for intRow: int in 36:
		for intColumn: int in 64:
			var vc3Along: Vector3 = basLook * Vector3((float(intColumn) / 63.0 * 2.0 - 1.0) * tan(deg_to_rad(30.0)) * 16.0 / 9.0,
					(1.0 - float(intRow) / 35.0 * 2.0) * tan(deg_to_rad(30.0)), -1.0)
			var vc3Hit: Vector3 = _hit(vc3Camera, vc3Along)
			if vc3Hit == Vector3.INF:
				continue
			# Where the two pixels next to it meet the same slope.
			var vc3Normal: Vector3 = Vector3(_resSettings.height(vc3Hit.x - 4.0, vc3Hit.z) - _resSettings.height(vc3Hit.x + 4.0, vc3Hit.z), 8.0,
					_resSettings.height(vc3Hit.x, vc3Hit.z - 4.0) - _resSettings.height(vc3Hit.x, vc3Hit.z + 4.0))
			var fltAcrossArray: Array[float] = []
			for vc3Beside: Vector3 in [vc3Along + basLook.x * PIXEL, vc3Along + basLook.y * PIXEL]:
				var vc3Next: Vector3 = vc3Camera + vc3Beside * vc3Normal.dot(vc3Hit - vc3Camera) / vc3Normal.dot(vc3Beside)
				fltAcrossArray.append(Vector2(vc3Next.x - vc3Hit.x, vc3Next.z - vc3Hit.z).length())
			var fltPixels: float = maxf(fltAcrossArray.min(), fltAcrossArray.max() * 0.25) * 256.0
			var fltAway: float = maxf(absf(vc3Hit.x - vc3Camera.x), absf(vc3Hit.z - vc3Camera.z)) / SurfacePages.NEAR_PAGES
			var intLevel: int = clampi(floori(log(maxf(maxf(fltPixels, fltAway), 0.001)) / log(2.0)), 0, TOP)
			intRays += 1
			var fltSize: float = float(1 << intLevel)
			if not dicAsked.has(Vector3i(intLevel, floori(vc3Hit.x / fltSize), floori(vc3Hit.z / fltSize))):
				intMissed += 1
	var fltShare: float = 100.0 * float(intMissed) / maxf(float(intRays), 1.0)
	_expect(intRays > 500 and fltShare < 6.0, "from %s, %.1f%% of what is seen lacks its own tile (%d asked for, %.1f ms)" % [vc3Place, fltShare, dicAsked.size(), fltMs])


## Flies at 60 frames a second with 4 tiles a frame. The workers are taken to look at 4 pages a frame, 5 frames late.
func _test_flight(fltSpeed: float, fltOver: float) -> void:
	var objPages: SurfacePages = SurfacePages.new()
	objPages.setup(16)
	objPages.bolLand = true
	objPages.fltReach = 932.0
	var basLook: Basis = Basis.from_euler(Vector3(deg_to_rad(-12.0), deg_to_rad(-60.0), 0.0))
	var vc3Camera: Vector3 = Vector3(-6000.0, 0.0, -11000.0)
	var dicReady: Dictionary[Vector3i, bool] = {}
	var dicAsked: Dictionary[Vector3i, int] = {}
	var intHoles: int = 0
	var intSeen: int = 0
	for intFrame: int in 420:
		if intFrame > 180: # Start-up first.
			vc3Camera += Vector3(-basLook.z.x, 0.0, -basLook.z.z).normalized() * fltSpeed / 60.0
		vc3Camera.y = _resSettings.height(vc3Camera.x, vc3Camera.z) + fltOver
		if intFrame % 6 == 0:
			_pick(objPages, vc3Camera, basLook, float(intFrame) / 60.0)
		for vc3Page: Vector3i in dicAsked.keys():
			if dicAsked[vc3Page] <= intFrame:
				dicAsked.erase(vc3Page)
				dicReady[vc3Page] = true
				if vc3Page.x == TOP:
					objPages.dicShapes[vc3Page] = _get_shape(vc3Page)
		var intGiven: int = 0
		for intMissing: int in objPages.get_missing_count():
			var vc3Page: Vector3i = objPages.get_missing_page(intMissing)
			if intGiven < 4 and not dicReady.has(vc3Page) and not dicAsked.has(vc3Page):
				dicAsked[vc3Page] = intFrame + 5
				intGiven += 1
		for varTaken: Array in objPages.take_pages(4, true, dicReady):
			dicReady.erase(varTaken[1])
		if intFrame > 180 and intFrame % 20 == 0:
			for intColumn: int in 16:
				var vc3Hit: Vector3 = _hit(vc3Camera, basLook * Vector3((float(intColumn) / 15.0 * 2.0 - 1.0), -0.25 + 0.02 * float(intFrame % 7), -1.0))
				if vc3Hit == Vector3.INF or Vector2(vc3Hit.x - vc3Camera.x, vc3Hit.z - vc3Camera.z).length() > 800.0:
					continue
				intSeen += 1
				if objPages.get_drawn_level(Vector3i(TOP, floori(vc3Hit.x / 256.0), floori(vc3Hit.z / 256.0))) < 0:
					intHoles += 1
	_expect(intSeen > 50 and intHoles == 0, "4 s at %.0f m/s over the hills: %d holes in %d places looked at" % [fltSpeed, intHoles, intSeen])


## Turns round on the spot three times, stopping eight times a round. Once all tiles are there, none may be made again.
func _test_circles(vc3Place: Vector3, fltDown: float) -> void:
	var vc3Camera: Vector3 = Vector3(vc3Place.x, _resSettings.height(vc3Place.x, vc3Place.z) + vc3Place.y, vc3Place.z)
	var objPages: SurfacePages = SurfacePages.new()
	objPages.setup(ATLAS)
	objPages.bolLand = true
	objPages.fltReach = 932.0
	var fltNow: float = 0.0
	var intBakedArray: Array[int] = []
	for intRound: int in 3:
		var intBefore: int = objPages.intBaked
		for intStep: int in 32:
			var basLook: Basis = Basis.from_euler(Vector3(deg_to_rad(-fltDown), TAU * float(intStep) / 32.0, 0.0))
			for intPick: int in (20 if intStep % 4 == 0 else 1): # Ten a second.
				_pick(objPages, vc3Camera, basLook, fltNow)
				fltNow += 0.1
				for intMissing: int in objPages.get_missing_count():
					var vc3Page: Vector3i = objPages.get_missing_page(intMissing)
					if vc3Page.x == TOP:
						objPages.dicShapes[vc3Page] = _get_shape(vc3Page)
				objPages.take_pages(24)
		intBakedArray.append(objPages.intBaked - intBefore)
	_expect(intBakedArray[2] == 0, "%.0f m up, three times round: %d tiles made, then %d, then %d. %d of %d slots used" % [vc3Place.y,
		intBakedArray[0], intBakedArray[1], intBakedArray[2], objPages.get_used_count(), objPages.get_slot_count()])
