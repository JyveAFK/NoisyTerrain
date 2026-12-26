class_name SurfacePages
extends RefCounted
## Decides which ground tiles exist: picks the pages the camera needs, gives each a slot in the atlas, drops
## old ones, and keeps the lookup that says which tile to draw where. Plain logic without any drawing, so
## tools/surface_pages_test.gd can check it without a display.
##
## A page is Vector3i(level, x, z): a square of 2^level metres, numbered in world coordinates. Each level has a
## window of WINDOW x WINDOW pages round the camera. An entry in the lookup stays at `page mod WINDOW`, so
## nothing moves when the camera does. It names the page's own tile, or the finest coarser one until that is ready.

## Pages each way in a level's window. Also in surface_lookup.gdshaderinc.
const WINDOW: int = 16
## A level is only used this many pages away from the camera, or closer. Also in surface_lookup.gdshaderinc.
const NEAR_PAGES: float = 3.5
## The coarsest pages this near (m) are kept behind the camera too, so that turning round shows no holes.
const KEEP_ROUND: float = 256.0
## The wanted pages may fill this much of the atlas, and be this many. Beyond it everything gets a little coarser (fltCoarser).
## The other slots keep what was seen before, for when the camera turns back.
const FULL: float = 0.92
const MOST_WANTED: int = 256
const MOST_COARSER: float = 3.0
## Seconds a tile is kept after it was last wanted, unless its slot is needed to fill a hole.
const KEEP_SECONDS: float = 1.0
## Levels to be on the safe side by, as the ground shader measures its pixels in another way.
const LEVEL_MARGIN: float = 0.05
## How much of the spread of a page's slopes counts when deciding whether finer pages are needed. All of it (1) asks for
## twice the tiles, none misses a few percent of the ones hills need (surface_terrain_test.gd counts them).
const NEAR_SPREAD: float = 0.03
## Pages of this level and coarser ones are looked at one by one, so that a pick can stop between them.
const SPLIT_LEVEL: int = 3
const _ENTRY_BYTES: int = 4
const _LEVEL_BYTES: int = WINDOW * WINDOW * _ENTRY_BYTES
const _NEVER: float = -1.0e9

var intLevels: int = 9
## No tiles are made further away than this (m). The surfaces fade out a little nearer (surface_lookup.gdshaderinc).
var fltReach: float = 960.0
## Levels (up to MOST_COARSER) added to what every pixel needs, so that what is wanted fits in the atlas. Also given to the ground shader.
var fltCoarser: float = 0.0
## The world position of the scene's (0, 0). Whole metres; change it with move_origin().
var fltOriginX: float = 0.0
var fltOriginZ: float = 0.0
## Hilly ground: the shape of the coarsest pages has to be put in dicShapes as it becomes known. Until then only the
## coarsest tile is asked for there. Off = flat ground at height 0.
var bolLand: bool = false
var dicShapes: Dictionary[Vector3i, SurfaceFields.Shape] = {}
## Ground that is all below this height (m) gets only the coarsest tiles.
var fltLowest: float = -1.0e9
## What the last pick asked for, and how much of it still has no tile of its own.
var intWanted: int = 0
var intBaked: int = 0
## The lookup, level by level: slot across, slot down, level of the tile, 255 if there is one.
var bytLookup: PackedByteArray = PackedByteArray()
## Levels whose lookup changed since the caller last cleared this.
var intChangedLevels: int = 0

var _intSlotsAcross: int = 16
var _dicSlots: Dictionary[Vector3i, int] = {}
var _vc3PageArray: Array[Vector3i] = [] # The page in each slot.
var _fltWantedArray: PackedFloat64Array = PackedFloat64Array() # When each slot was last wanted (s).
var _intFreeArray: Array[int] = []
var _vc2CornerArray: Array[Vector2i] = [] # The first page of each window.
var _bolStarted: bool = false
var _varMissingArray: Array[Array] = [] # [order, page], first one first.
var _fltNow: float = 0.0 # When the last finished pick began.

# The pick going on. Its results replace those above once it is through.
var _varQueueArray: Array[Array] = [] # [level, x, z, shape] still to be looked at.
var _varFoundArray: Array[Array] = []
var _intFound: int = 0
var _fltPickNow: float = 0.0

# The view during a pick.
var _vc3Camera: Vector3 = Vector3.ZERO
var _vc3Forward: Vector3 = Vector3.FORWARD
var _plnViewArray: Array[Plane] = []
var _fltPixel: float = 0.001
var _fltSamples: float = 4.0
var _fltCoarserScale: float = 1.0


func setup(intSlotsAcross: int, intLevelCount: int = 9) -> void:
	_intSlotsAcross = intSlotsAcross
	intLevels = intLevelCount
	_dicSlots.clear()
	dicShapes.clear()
	_intFreeArray.clear()
	_varMissingArray.clear()
	_varQueueArray.clear()
	var intSlots: int = intSlotsAcross * intSlotsAcross
	_vc3PageArray.resize(intSlots)
	_fltWantedArray.resize(intSlots)
	for intSlot: int in intSlots:
		_fltWantedArray[intSlot] = _NEVER
		_intFreeArray.append(intSlots - 1 - intSlot)
	_vc2CornerArray.resize(intLevels)
	bytLookup.resize(0)
	bytLookup.resize(intLevels * _LEVEL_BYTES)
	intChangedLevels = (1 << intLevels) - 1
	intBaked = 0
	intWanted = 0
	fltCoarser = 0.0
	_bolStarted = false


func get_slot_count() -> int:
	return _vc3PageArray.size()


func get_used_count() -> int:
	return _dicSlots.size()


func get_missing_count() -> int:
	return _varMissingArray.size()


## The pages still to be baked, most urgent first.
func get_missing_page(intNumber: int) -> Vector3i:
	return _varMissingArray[intNumber][1]


## Every page that has a tile, with its slot number.
func get_tiles() -> Dictionary[Vector3i, int]:
	return _dicSlots


func get_slot_position(intSlot: int) -> Vector2i:
	return Vector2i(intSlot % _intSlotsAcross, floori(float(intSlot) / float(_intSlotsAcross)))


## Where a level's window starts in the scene (xy, metres), and the number of its first page (zw), modulo 1024: enough
## for its place in the lookup and in any coarser page.
func get_window(intLevel: int) -> Vector4:
	var fltSize: float = pow(2.0, float(intLevel))
	var vc2Corner: Vector2i = _vc2CornerArray[intLevel]
	return Vector4(float(vc2Corner.x) * fltSize - fltOriginX, float(vc2Corner.y) * fltSize - fltOriginZ,
		float(vc2Corner.x & 1023), float(vc2Corner.y & 1023))


## The lookup of one level, as the bytes of an RGBA8 image.
func get_level_bytes(intLevel: int) -> PackedByteArray:
	return bytLookup.slice(intLevel * _LEVEL_BYTES, (intLevel + 1) * _LEVEL_BYTES)


## The level of the tile drawn at a page, or -1 for a hole. The page must be in its level's window.
func get_drawn_level(vc3Page: Vector3i) -> int:
	var intAt: int = _entry(vc3Page.x, vc3Page.y, vc3Page.z)
	return bytLookup[intAt + 2] if bytLookup[intAt + 3] > 0 else -1


## Call this when the scene has been moved back by a floating origin. Tiles stay valid, as they are named by world position.
func move_origin(fltX: float, fltZ: float) -> void:
	fltOriginX = fltX
	fltOriginZ = fltZ


## The level a pixel needs at a place on the ground. The same sum is in surface_lookup.gdshaderinc, where it is
## worked out from the pixel's own size instead.
## fltAcross: distance along the longer axis. fltDistance: from the camera. fltDeep: the same along the view.
## fltFacing: height of the camera over the plane of the ground there, straight up.
func _needed_level(fltAcross: float, fltDistance: float, fltDeep: float, fltFacing: float) -> float:
	var fltSmall: float = maxf(fltDeep, 0.0) * _fltPixel
	# Ground seen edge-on, or facing away, is counted as just visible.
	var fltStretched: float = fltSmall * fltDistance / clampf(fltFacing, maxf(fltDistance * 0.002, 0.05), maxf(fltDistance, 0.05)) / _fltSamples
	var fltDetail: float = maxf(fltSmall, fltStretched) * float(SurfaceBaker.PAGE_PIXELS) * _fltCoarserScale
	return log(maxf(maxf(fltDetail, fltAcross / NEAR_PAGES), 0.0001)) / log(2.0)


## Works out which pages are wanted now, in one go. Everything is in the scene's coordinates.
## vc3Forward: where the camera looks. plnViewArray: its frustum, normals outwards. fltPixel: size of a pixel 1 m away.
## fltSamples: how many samples the ground shader takes along a slant. fltNow: seconds.
func pick(vc3Camera: Vector3, vc3Forward: Vector3, plnViewArray: Array[Plane], fltPixel: float, fltSamples: float, fltNow: float) -> void:
	begin_pick(vc3Camera, vc3Forward, plnViewArray, fltPixel, fltSamples, fltNow)
	continue_pick(-1.0)


## The same, bit by bit: call continue_pick() until it says that it is through. Until then the last pick's results stay.
## The windows move at once.
func begin_pick(vc3Camera: Vector3, vc3Forward: Vector3, plnViewArray: Array[Plane], fltPixel: float, fltSamples: float, fltNow: float) -> void:
	_vc3Camera = vc3Camera
	_vc3Forward = vc3Forward
	_plnViewArray = plnViewArray
	_fltPixel = fltPixel
	_fltSamples = fltSamples
	_fltPickNow = fltNow
	_fltCoarserScale = pow(2.0, fltCoarser)
	_move_windows()
	_varQueueArray.clear()
	_varFoundArray = []
	_intFound = 0
	var intTop: int = intLevels - 1
	var vc2Corner: Vector2i = _vc2CornerArray[intTop]
	for intZ: int in WINDOW:
		for intX: int in WINDOW:
			_varQueueArray.append([intTop, vc2Corner.x + intX, vc2Corner.y + intZ, dicShapes.get(Vector3i(intTop, vc2Corner.x + intX, vc2Corner.y + intZ), null)])


func is_picking() -> bool:
	return not _varQueueArray.is_empty()


## Goes on for this many milliseconds, or to the end if negative. Returns whether the pick is through.
func continue_pick(fltMs: float) -> bool:
	var intStop: int = Time.get_ticks_usec() + roundi(fltMs * 1000.0)
	while not _varQueueArray.is_empty():
		var varNext: Array = _varQueueArray.pop_back()
		_visit(varNext[0], varNext[1], varNext[2], varNext[3])
		if fltMs >= 0.0 and Time.get_ticks_usec() >= intStop and not _varQueueArray.is_empty():
			return false
	_fltNow = _fltPickNow
	intWanted = _intFound
	_varMissingArray = []
	for varFound: Array in _varFoundArray:
		var intSlot: int = _dicSlots.get(varFound[1], -1)
		if intSlot >= 0: # Baked in the meantime.
			_fltWantedArray[intSlot] = _fltNow
		else:
			_varMissingArray.append(varFound)
	_varFoundArray = []
	_varMissingArray.sort() # By the first item: coarse before fine, then near before far.
	# For the next pick. The gap between the two limits stops it from going up and down for ever.
	var fltFilled: float = float(intWanted) / float(mini(get_slot_count(), MOST_WANTED))
	if fltFilled > FULL:
		fltCoarser = minf(fltCoarser + clampf(fltFilled - FULL, 0.05, 0.5), MOST_COARSER)
	elif fltFilled < FULL - 0.15 and fltCoarser > 0.0:
		fltCoarser = maxf(fltCoarser - 0.05, 0.0)
	return true


func _visit(intLevel: int, intX: int, intZ: int, objShape: SurfaceFields.Shape) -> void:
	var fltSize: float = float(1 << intLevel)
	var fltLeft: float = float(intX) * fltSize - fltOriginX - _vc3Camera.x
	var fltBack: float = float(intZ) * fltSize - fltOriginZ - _vc3Camera.z
	var fltNearX: float = maxf(maxf(fltLeft, -fltLeft - fltSize), 0.0)
	var fltNearZ: float = maxf(maxf(fltBack, -fltBack - fltSize), 0.0)
	var fltAway: float = sqrt(fltNearX * fltNearX + fltNearZ * fltNearZ)
	var bolTop: bool = intLevel == intLevels - 1
	if fltAway > fltReach:
		return
	var fltLow: float = 0.0
	var fltHigh: float = 0.0
	var fltSlopeX: float = 0.0
	var fltSlopeZ: float = 0.0
	var fltSpread: float = 0.0
	if objShape != null:
		var intAt: int = objShape.find(intLevel, intX, intZ)
		fltLow = objShape.fltSquareArray[intAt]
		fltHigh = objShape.fltSquareArray[intAt + 1]
		fltSlopeX = objShape.fltSquareArray[intAt + 2]
		fltSlopeZ = objShape.fltSquareArray[intAt + 3]
		fltSpread = objShape.fltSquareArray[intAt + 4]
	elif bolLand: # Not known yet: it may be at any height.
		fltLow = _vc3Camera.y - fltReach
		fltHigh = _vc3Camera.y + fltReach
	var fltMiddle: float = 0.5 * (fltLow + fltHigh) - _vc3Camera.y
	var fltHalfTall: float = 0.5 * (fltHigh - fltLow)
	# The coarsest pages are wanted well before they come into view.
	var bolSeen: bool = _is_in_view(fltLeft + 0.5 * fltSize, fltMiddle, fltBack + 0.5 * fltSize, (1.4 if bolTop else 0.65) * fltSize, fltHalfTall)
	if not bolSeen and not (bolTop and fltAway < KEEP_ROUND):
		return
	# How deep in the view the square is: its middle, give or take.
	var fltDeep: float = (fltLeft + 0.5 * fltSize) * _vc3Forward.x + (fltBack + 0.5 * fltSize) * _vc3Forward.z + fltMiddle * _vc3Forward.y
	var fltDeepRange: float = 0.5 * fltSize * (absf(_vc3Forward.x) + absf(_vc3Forward.z)) + fltHalfTall * absf(_vc3Forward.y)
	var fltFarX: float = maxf(absf(fltLeft), absf(fltLeft + fltSize))
	var fltFarZ: float = maxf(absf(fltBack), absf(fltBack + fltSize))
	var fltFarAway: float = sqrt(fltFarX * fltFarX + fltFarZ * fltFarZ)
	var fltFacing: float = (fltLeft + 0.5 * fltSize) * fltSlopeX + (fltBack + 0.5 * fltSize) * fltSlopeZ - fltMiddle
	if not bolLand:
		fltFacing = absf(fltFacing)
	var bolWanted: bool = bolTop
	if not bolTop:
		# A pixel is a blend of two levels, so each is wanted one level early.
		var fltFarUp: float = absf(fltMiddle) + fltHalfTall
		bolWanted = _needed_level(maxf(fltFarX, fltFarZ), sqrt(fltFarAway * fltFarAway + fltFarUp * fltFarUp),
				fltDeep + fltDeepRange, fltFacing - fltSpread * fltFarAway) >= float(intLevel - 1) - LEVEL_MARGIN
	if bolWanted:
		_intFound += 1
		var vc3Page: Vector3i = Vector3i(intLevel, intX, intZ)
		var intSlot: int = _dicSlots.get(vc3Page, -1)
		if intSlot >= 0:
			_fltWantedArray[intSlot] = _fltPickNow
		else:
			_varFoundArray.append([float(intLevels - intLevel) * 100000.0 + fltAway, vc3Page])
	if not bolSeen or intLevel == 0 or fltHigh < fltLowest or (bolLand and objShape == null):
		return
	var fltNearUp: float = maxf(absf(fltMiddle) - fltHalfTall, 0.0)
	if _needed_level(maxf(fltNearX, fltNearZ), sqrt(fltAway * fltAway + fltNearUp * fltNearUp), fltDeep - fltDeepRange,
			fltFacing + NEAR_SPREAD * fltSpread * fltFarAway) < float(intLevel) + LEVEL_MARGIN:
		for intChild: int in 4:
			if intLevel > SPLIT_LEVEL:
				_varQueueArray.append([intLevel - 1, intX * 2 + (intChild & 1), intZ * 2 + (intChild >> 1), objShape])
			else:
				_visit(intLevel - 1, intX * 2 + (intChild & 1), intZ * 2 + (intChild >> 1), objShape)


## Whether any of a square box may be in view. Its middle is given from the camera.
func _is_in_view(fltX: float, fltY: float, fltZ: float, fltHalf: float, fltHalfTall: float) -> bool:
	var vc3Middle: Vector3 = _vc3Camera + Vector3(fltX, fltY, fltZ)
	for plnSide: Plane in _plnViewArray:
		if plnSide.distance_to(vc3Middle) > fltHalf * (absf(plnSide.normal.x) + absf(plnSide.normal.z)) + fltHalfTall * absf(plnSide.normal.y):
			return false
	return true


## Gives slots to the next pages that need baking: [slot, page] each, at most intCount. They count as baked
## from here on, so draw them before the next frame is shown. bolOnlyReady: skip pages that are not in dicReady.
func take_pages(intCount: int, bolOnlyReady: bool = false, dicReady: Dictionary = {}) -> Array[Array]:
	var varTakenArray: Array[Array] = []
	var varLaterArray: Array[Array] = []
	var intDone: int = 0
	while varTakenArray.size() < intCount and intDone < _varMissingArray.size():
		var vc3Page: Vector3i = _varMissingArray[intDone][1]
		if bolOnlyReady and not dicReady.has(vc3Page):
			varLaterArray.append(_varMissingArray[intDone])
			intDone += 1
			continue
		var intSlot: int = _find_slot(_is_in_window(vc3Page) and get_drawn_level(vc3Page) < 0)
		if intSlot < 0:
			break
		intDone += 1
		_dicSlots[vc3Page] = intSlot
		_vc3PageArray[intSlot] = vc3Page
		_fltWantedArray[intSlot] = _fltNow
		_refresh(vc3Page)
		varTakenArray.append([intSlot, vc3Page])
	if intDone > 0:
		varLaterArray.append_array(_varMissingArray.slice(intDone))
		_varMissingArray = varLaterArray
	intBaked += varTakenArray.size()
	return varTakenArray


## A free slot, or the one unwanted for longest. To fill a hole, the finest wanted tile gives way too. -1 = none.
func _find_slot(bolHole: bool) -> int:
	if not _intFreeArray.is_empty():
		return _intFreeArray.pop_back()
	var intBest: int = -1
	var fltOldest: float = _fltNow if bolHole else _fltNow - KEEP_SECONDS
	for intSlot: int in _fltWantedArray.size():
		if _fltWantedArray[intSlot] < fltOldest:
			fltOldest = _fltWantedArray[intSlot]
			intBest = intSlot
	if intBest < 0 and bolHole:
		var intFinest: int = intLevels - 1
		for intSlot: int in _vc3PageArray.size():
			if _vc3PageArray[intSlot].x < intFinest:
				intFinest = _vc3PageArray[intSlot].x
				intBest = intSlot
	if intBest >= 0:
		var vc3Old: Vector3i = _vc3PageArray[intBest]
		_dicSlots.erase(vc3Old)
		_refresh(vc3Old)
	return intBest


func _is_in_window(vc3Page: Vector3i) -> bool:
	var vc2At: Vector2i = Vector2i(vc3Page.y, vc3Page.z) - _vc2CornerArray[vc3Page.x]
	return vc2At.x >= 0 and vc2At.y >= 0 and vc2At.x < WINDOW and vc2At.y < WINDOW


## Centres the windows on the camera, and fills in the entries of pages that came into them.
func _move_windows() -> void:
	for intLevel: int in range(intLevels - 1, -1, -1): # Coarse first: finer entries are copied from coarser ones.
		var fltSize: float = float(1 << intLevel)
		var intHalf: int = WINDOW >> 1
		var vc2Corner: Vector2i = Vector2i(roundi((_vc3Camera.x + fltOriginX) / fltSize) - intHalf,
			roundi((_vc3Camera.z + fltOriginZ) / fltSize) - intHalf)
		var vc2Old: Vector2i = _vc2CornerArray[intLevel]
		if _bolStarted and vc2Corner == vc2Old:
			continue
		_vc2CornerArray[intLevel] = vc2Corner
		if intLevel == intLevels - 1:
			for vc3Page: Vector3i in dicShapes.keys():
				if not _is_in_window(vc3Page):
					dicShapes.erase(vc3Page)
		var rctOld: Rect2i = Rect2i(vc2Old, Vector2i(WINDOW, WINDOW) if _bolStarted else Vector2i.ZERO)
		for intZ: int in range(vc2Corner.y, vc2Corner.y + WINDOW):
			for intX: int in range(vc2Corner.x, vc2Corner.x + WINDOW):
				if not rctOld.has_point(Vector2i(intX, intZ)):
					_write_entry(intLevel, intX, intZ)
	_bolStarted = true


## Writes the entries of a page, and of all the finer ones on it, after its tile came or went.
func _refresh(vc3Page: Vector3i) -> void:
	for intLevel: int in range(vc3Page.x, -1, -1):
		var intScale: int = 1 << (vc3Page.x - intLevel)
		var rctPart: Rect2i = Rect2i(vc3Page.y * intScale, vc3Page.z * intScale, intScale, intScale).intersection(
				Rect2i(_vc2CornerArray[intLevel], Vector2i(WINDOW, WINDOW)))
		for intZ: int in range(rctPart.position.y, rctPart.end.y):
			for intX: int in range(rctPart.position.x, rctPart.end.x):
				_write_entry(intLevel, intX, intZ)


func _entry(intLevel: int, intX: int, intZ: int) -> int:
	return intLevel * _LEVEL_BYTES + ((intZ & (WINDOW - 1)) * WINDOW + (intX & (WINDOW - 1))) * _ENTRY_BYTES


func _write_entry(intLevel: int, intX: int, intZ: int) -> void:
	var intNew: int = 0
	var intSlot: int = _dicSlots.get(Vector3i(intLevel, intX, intZ), -1)
	if intSlot >= 0:
		var vc2Slot: Vector2i = get_slot_position(intSlot)
		intNew = vc2Slot.x | (vc2Slot.y << 8) | (intLevel << 16) | (255 << 24)
	elif intLevel < intLevels - 1:
		# The page half as fine under this one. Its window always reaches further out.
		intNew = bytLookup.decode_u32(_entry(intLevel + 1, floori(float(intX) * 0.5), floori(float(intZ) * 0.5)))
	var intAt: int = _entry(intLevel, intX, intZ)
	if bytLookup.decode_u32(intAt) != intNew:
		bytLookup.encode_u32(intAt, intNew)
		intChangedLevels |= 1 << intLevel
