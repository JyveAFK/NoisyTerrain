extends SceneTree
## Checks which ground tiles are kept (addons/noise_terrain/surface/surface_pages.gd): no holes at walking and flying
## speeds, a lookup that always names the right tile, nothing baked again after turning round, and nothing moved by a
## floating origin. Fails with an exit code. Run: godot --headless --path . -s tools/surface_pages_test.gd

const PIXEL: float = 0.00107 # 1080p, 60 degrees.
const SAMPLES: float = 4.0
const TILES_PER_FRAME: int = 4
const STEP: float = 1.0 / 60.0
const PICK_EVERY: int = 6 # As in surface_stream.gd: ten times a second.

var _intFailures: int = 0
var _fltNow: float = 0.0
var _intPickUsec: int = 0
var _intPicks: int = 0
var _intTakeUsec: int = 0
var _intTakes: int = 0


func _init() -> void:
	for fltHeight: float in [1.7, 30.0, 300.0]:
		_test_still(fltHeight)
	_test_turning()
	for fltSpeed: float in [120.0, 916.0]:
		for fltHeight: float in [2.0, 60.0, 400.0]:
			_test_flight(fltSpeed, fltHeight)
	_test_split()
	_test_origin()
	_test_small_cache()
	print("time: %.2f ms to pick, %.2f ms to hand out tiles, on average" % [float(_intPickUsec) / 1000.0 / float(_intPicks),
		float(_intTakeUsec) / 1000.0 / float(_intTakes)])
	print("all good" if _intFailures == 0 else "%d checks failed" % _intFailures)
	quit(mini(_intFailures, 1))


func _expect(bolGood: bool, strWhat: String) -> void:
	print("%s: %s" % ["ok" if bolGood else "WRONG", strWhat])
	if not bolGood:
		_intFailures += 1


func _make(intSlotsAcross: int = 16) -> SurfacePages:
	var objPages: SurfacePages = SurfacePages.new()
	objPages.setup(intSlotsAcross)
	return objPages


## A pick spread over many frames, with tiles baked in between, has to end up where a pick in one go does.
func _test_split() -> void:
	var objWhole: SurfacePages = _make()
	var objSplit: SurfacePages = _make()
	var vc3Camera: Vector3 = Vector3(51.0, 4.0, -20.0)
	for objPages: SurfacePages in [objWhole, objSplit]:
		_pick(objPages, vc3Camera, 0.0, 12.0)
		for intFrame: int in 6:
			objPages.take_pages(TILES_PER_FRAME)
	vc3Camera.x += 6.0
	_pick(objWhole, vc3Camera, 40.0, 12.0)
	var vc3Forward: Vector3 = Basis.from_euler(Vector3(deg_to_rad(-12.0), deg_to_rad(40.0), 0.0)) * Vector3.FORWARD
	objSplit.begin_pick(vc3Camera, vc3Forward, _view(vc3Camera, 40.0, 12.0), PIXEL, SAMPLES, _fltNow)
	var intShares: int = 1
	var intLongest: int = 0
	var intStarted: int = Time.get_ticks_usec()
	while not objSplit.continue_pick(0.0):
		intLongest = maxi(intLongest, Time.get_ticks_usec() - intStarted)
		intShares += 1
		if intShares % 20 == 0:
			objSplit.take_pages(1)
		intStarted = Time.get_ticks_usec()
	# What either has or still lacks must cover the same wanted pages.
	var intDifferent: int = 0
	for intMissing: int in objWhole.get_missing_count():
		var vc3Page: Vector3i = objWhole.get_missing_page(intMissing)
		var bolThere: bool = objSplit.get_tiles().has(vc3Page)
		for intOther: int in objSplit.get_missing_count():
			bolThere = bolThere or objSplit.get_missing_page(intOther) == vc3Page
		intDifferent += 0 if bolThere else 1
	for intMissing: int in objSplit.get_missing_count():
		if objSplit.get_tiles().has(objSplit.get_missing_page(intMissing)):
			intDifferent += 1
	_expect(intDifferent == 0 and objSplit.intWanted == objWhole.intWanted and _count_wrong(objSplit) == 0,
		"a pick in %d shares wants the same %d pages, the longest share %.2f ms" % [intShares, objSplit.intWanted, float(intLongest) / 1000.0])


## The four sides of a camera's view, normals outwards. fltTurn: 0 looks along -z.
static func _view(vc3Camera: Vector3, fltTurn: float, fltDown: float) -> Array[Plane]:
	var trnCamera: Transform3D = Transform3D(Basis.from_euler(Vector3(deg_to_rad(-fltDown), deg_to_rad(fltTurn), 0.0)), vc3Camera)
	var fltTall: float = deg_to_rad(30.0)
	var fltWide: float = atan(tan(fltTall) * 16.0 / 9.0)
	var plnViewArray: Array[Plane] = []
	for vc3Normal: Vector3 in [Vector3(cos(fltWide), 0.0, sin(fltWide)), Vector3(-cos(fltWide), 0.0, sin(fltWide)),
			Vector3(0.0, cos(fltTall), sin(fltTall)), Vector3(0.0, -cos(fltTall), sin(fltTall))]:
		plnViewArray.append(Plane(trnCamera.basis * vc3Normal, vc3Camera))
	return plnViewArray


func _pick(objPages: SurfacePages, vc3Camera: Vector3, fltTurn: float, fltDown: float) -> void:
	var intStarted: int = Time.get_ticks_usec()
	var vc3Forward: Vector3 = Basis.from_euler(Vector3(deg_to_rad(-fltDown), deg_to_rad(fltTurn), 0.0)) * Vector3.FORWARD
	objPages.pick(vc3Camera, vc3Forward, _view(vc3Camera, fltTurn, fltDown), PIXEL, SAMPLES, _fltNow)
	_intPickUsec += Time.get_ticks_usec() - intStarted
	_intPicks += 1


func _take(objPages: SurfacePages) -> int:
	var intStarted: int = Time.get_ticks_usec()
	var intTaken: int = objPages.take_pages(TILES_PER_FRAME).size()
	_intTakeUsec += Time.get_ticks_usec() - intStarted
	_intTakes += 1
	_fltNow += STEP
	return intTaken


## Picks and bakes until nothing is missing. Gives the tiles baked, or -1 if it never ends.
func _settle(objPages: SurfacePages, vc3Camera: Vector3, fltTurn: float, fltDown: float) -> int:
	var intTotal: int = 0
	for intRound: int in 60:
		_pick(objPages, vc3Camera, fltTurn, fltDown)
		if objPages.get_missing_count() == 0:
			return intTotal
		for intFrame: int in PICK_EVERY:
			intTotal += _take(objPages)
	return -1


## Compares every entry with the finest tile there is for it, and the slots with each other. Gives the wrong ones.
func _count_wrong(objPages: SurfacePages) -> int:
	var intWrong: int = 0
	var dicTiles: Dictionary[Vector3i, int] = objPages.get_tiles()
	var dicSeen: Dictionary[int, bool] = {}
	for vc3Page: Vector3i in dicTiles:
		if dicSeen.has(dicTiles[vc3Page]):
			intWrong += 1
		dicSeen[dicTiles[vc3Page]] = true
	for intLevel: int in objPages.intLevels:
		var vc2Corner: Vector2i = objPages._vc2CornerArray[intLevel]
		for intZ: int in range(vc2Corner.y, vc2Corner.y + SurfacePages.WINDOW):
			for intX: int in range(vc2Corner.x, vc2Corner.x + SurfacePages.WINDOW):
				var intWanted: int = 0
				for intAbove: int in range(intLevel, objPages.intLevels):
					var fltScale: float = float(1 << (intAbove - intLevel))
					var vc3Page: Vector3i = Vector3i(intAbove, floori(float(intX) / fltScale), floori(float(intZ) / fltScale))
					if dicTiles.has(vc3Page):
						var vc2Slot: Vector2i = objPages.get_slot_position(dicTiles[vc3Page])
						intWanted = vc2Slot.x | (vc2Slot.y << 8) | (intAbove << 16) | (255 << 24)
						break
				if objPages.bytLookup.decode_u32(objPages._entry(intLevel, intX, intZ)) != intWanted:
					intWrong += 1
	return intWrong


## Looks at places all over the view, out to where the surfaces fade. Gives how many have no tile at all.
func _count_holes(objPages: SurfacePages, vc3Camera: Vector3, fltTurn: float, fltDown: float) -> int:
	var intHoles: int = 0
	var plnViewArray: Array[Plane] = _view(vc3Camera, fltTurn, fltDown)
	for intAngle: int in 48:
		for intRing: int in 14:
			var fltAway: float = 800.0 * pow(0.62, float(intRing))
			var fltAngle: float = TAU * float(intAngle) / 48.0
			var vc3Spot: Vector3 = Vector3(vc3Camera.x + cos(fltAngle) * fltAway, 0.0, vc3Camera.z + sin(fltAngle) * fltAway)
			var bolSeen: bool = true
			for plnSide: Plane in plnViewArray:
				bolSeen = bolSeen and plnSide.distance_to(vc3Spot) <= 0.0
			if not bolSeen:
				continue
			var intTop: int = objPages.intLevels - 1
			var fltSize: float = float(1 << intTop)
			var vc3Page: Vector3i = Vector3i(intTop, floori((float(vc3Spot.x) + objPages.fltOriginX) / fltSize),
				floori((float(vc3Spot.z) + objPages.fltOriginZ) / fltSize))
			if not objPages._is_in_window(vc3Page) or objPages.get_drawn_level(vc3Page) < 0:
				intHoles += 1
	return intHoles


func _test_still(fltHeight: float) -> void:
	var objPages: SurfacePages = _make()
	var vc3Camera: Vector3 = Vector3(-313.3, fltHeight, 777.7)
	var intBaked: int = _settle(objPages, vc3Camera, 30.0, 12.0)
	_expect(intBaked >= 0 and intBaked <= objPages.get_slot_count(), "%.1f m up, looking ahead: %d tiles fit in %d slots, coarser by %.2f" % [
		fltHeight, intBaked, objPages.get_slot_count(), objPages.fltCoarser])
	_expect(_count_holes(objPages, vc3Camera, 30.0, 12.0) == 0 and _count_wrong(objPages) == 0, "   no holes, and the lookup is right")
	# The ground right below or in front must have the level it asks for, not a stand-in.
	var fltAhead: float = fltHeight * 2.5
	var intNeeded: int = clampi(floori(maxf(log(fltHeight * 7.25 * PIXEL * 256.0 / 1.0) / log(2.0), log(fltAhead / 3.5) / log(2.0))), 0, 8)
	var fltSize: float = float(1 << intNeeded)
	var vc3Page: Vector3i = Vector3i(intNeeded, floori((vc3Camera.x - sin(deg_to_rad(30.0)) * fltAhead) / fltSize),
		floori((vc3Camera.z - cos(deg_to_rad(30.0)) * fltAhead) / fltSize))
	_expect(objPages.get_drawn_level(vc3Page) == intNeeded, "   %.0f m ahead the ground has its full detail (level %d)" % [fltAhead, intNeeded])


func _test_turning() -> void:
	var objPages: SurfacePages = _make(32) # The default of atlas_slots.
	var vc3Camera: Vector3 = Vector3(10.0, 1.7, 10.0)
	_settle(objPages, vc3Camera, 0.0, 12.0)
	_expect(_count_holes(objPages, vc3Camera, 180.0, 40.0) == 0, "turning round shows no hole near you, even before anything is baked")
	_settle(objPages, vc3Camera, 180.0, 12.0)
	var intAgain: int = _settle(objPages, vc3Camera, 0.0, 12.0)
	_expect(intAgain == 0, "turning all the way back bakes %d of %d tiles again" % [intAgain, objPages.intWanted])
	for intGlance: int in 2: # The first one may still bake what the glance shows.
		_settle(objPages, vc3Camera, 8.0, 12.0)
		intAgain = _settle(objPages, vc3Camera, 0.0, 12.0)
	_expect(intAgain == 0, "looking a little aside and back again bakes nothing (%d)" % intAgain)


func _test_flight(fltSpeed: float, fltHeight: float) -> void:
	var objPages: SurfacePages = _make()
	var vc3Camera: Vector3 = Vector3(500.0, fltHeight, -200.0)
	_settle(objPages, vc3Camera, 40.0, 10.0)
	var intHoles: int = 0
	var intWrong: int = 0
	var intBaked: int = 0
	for intFrame: int in 360:
		var fltTurn: float = 40.0 + 60.0 * sin(float(intFrame) * 0.02)
		vc3Camera += Vector3(-sin(deg_to_rad(fltTurn)), 0.0, -cos(deg_to_rad(fltTurn))) * fltSpeed * STEP
		if intFrame % PICK_EVERY == 0:
			_pick(objPages, vc3Camera, fltTurn, 10.0)
		intBaked += _take(objPages)
		if intFrame % 5 == 0:
			intHoles += _count_holes(objPages, vc3Camera, fltTurn, 10.0)
		if intFrame % 60 == 0:
			intWrong += _count_wrong(objPages)
	_expect(intHoles == 0 and intWrong == 0, "6 s at %.0f m/s, %.0f m up, turning: %d holes, %d wrong entries (%d tiles baked)" % [
		fltSpeed, fltHeight, intHoles, intWrong, intBaked])


func _test_origin() -> void:
	var objPages: SurfacePages = _make()
	_settle(objPages, Vector3(4100.0, 5.0, -4100.0), 0.0, 12.0)
	var bytBefore: PackedByteArray = objPages.bytLookup.duplicate()
	var vc4Before: Vector4 = objPages.get_window(3)
	objPages.move_origin(4096.0, -4096.0)
	var intBaked: int = _settle(objPages, Vector3(4.0, 5.0, -4.0), 0.0, 12.0)
	_expect(intBaked == 0 and objPages.bytLookup == bytBefore, "moving the origin bakes nothing and leaves the lookup as it was")
	_expect(objPages.get_window(3).is_equal_approx(vc4Before - Vector4(4096.0, -4096.0, 0.0, 0.0)), "the windows move along with the scene")


func _test_small_cache() -> void:
	var objPages: SurfacePages = _make(10)
	var vc3Camera: Vector3 = Vector3(0.0, 60.0, 0.0)
	var intHoles: int = 0
	for intFrame: int in 240:
		vc3Camera.x += 2.0
		if intFrame % PICK_EVERY == 0:
			_pick(objPages, vc3Camera, -90.0, 10.0)
		_take(objPages)
		if intFrame > 60:
			intHoles += _count_holes(objPages, vc3Camera, -90.0, 10.0)
	_expect(objPages.fltCoarser > 0.0 and intHoles == 0 and _count_wrong(objPages) == 0,
			"with only 100 slots: coarser by %.1f levels, but %d holes" % [objPages.fltCoarser, intHoles])
