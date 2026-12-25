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
## The wanted pages may fill this much of the atlas. Beyond it everything gets a little coarser (fltCoarser).
const FULL: float = 0.92
const MOST_COARSER: float = 3.0
## Seconds a tile is kept after it was last wanted, unless its slot is needed to fill a hole.
const KEEP_SECONDS: float = 1.0
## Levels to be on the safe side by, as the ground shader measures its pixels in another way.
const LEVEL_MARGIN: float = 0.05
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
var _fltNow: float = 0.0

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
	_intFreeArray.clear()
	_varMissingArray.clear()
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
## fltAcross: distance along the longer axis. fltAway: level distance. fltDeep: distance along the view.
func _needed_level(fltAcross: float, fltAway: float, fltDeep: float) -> float:
	var fltUp: float = maxf(absf(_vc3Camera.y), 0.05)
	var fltSmall: float = maxf(fltDeep, 0.0) * _fltPixel
	var fltStretched: float = fltSmall * sqrt(fltAway * fltAway + fltUp * fltUp) / fltUp / _fltSamples
	var fltDetail: float = maxf(fltSmall, fltStretched) * float(SurfaceBaker.PAGE_PIXELS) * _fltCoarserScale
	return log(maxf(maxf(fltDetail, fltAcross / NEAR_PAGES), 0.0001)) / log(2.0)


## Works out which pages are wanted now. Everything is in the scene's coordinates.
## vc3Forward: where the camera looks. plnViewArray: its frustum, normals outwards. fltPixel: size of a pixel 1 m away.
## fltSamples: how many samples the ground shader takes along a slant. fltNow: seconds.
func pick(vc3Camera: Vector3, vc3Forward: Vector3, plnViewArray: Array[Plane], fltPixel: float, fltSamples: float, fltNow: float) -> void:
	_vc3Camera = vc3Camera
	_vc3Forward = vc3Forward
	_plnViewArray = plnViewArray
	_fltPixel = fltPixel
	_fltSamples = fltSamples
	_fltNow = fltNow
	_fltCoarserScale = pow(2.0, fltCoarser)
	_move_windows()
	_varMissingArray.clear()
	intWanted = 0
	var intTop: int = intLevels - 1
	var vc2Corner: Vector2i = _vc2CornerArray[intTop]
	for intZ: int in WINDOW:
		for intX: int in WINDOW:
			_visit(intTop, vc2Corner.x + intX, vc2Corner.y + intZ)
	_varMissingArray.sort() # By the first item: coarse before fine, then near before far.
	# For the next pick. The gap between the two limits stops it from going up and down for ever.
	var fltFilled: float = float(intWanted) / float(get_slot_count())
	if fltFilled > FULL:
		fltCoarser = minf(fltCoarser + clampf(fltFilled - FULL, 0.05, 0.5), MOST_COARSER)
	elif fltFilled < FULL - 0.15 and fltCoarser > 0.0:
		fltCoarser = maxf(fltCoarser - 0.05, 0.0)


func _visit(intLevel: int, intX: int, intZ: int) -> void:
	var fltSize: float = float(1 << intLevel)
	var fltLeft: float = float(intX) * fltSize - fltOriginX - _vc3Camera.x
	var fltBack: float = float(intZ) * fltSize - fltOriginZ - _vc3Camera.z
	var fltNearX: float = maxf(maxf(fltLeft, -fltLeft - fltSize), 0.0)
	var fltNearZ: float = maxf(maxf(fltBack, -fltBack - fltSize), 0.0)
	var fltAway: float = sqrt(fltNearX * fltNearX + fltNearZ * fltNearZ)
	var bolTop: bool = intLevel == intLevels - 1
	if fltAway > fltReach:
		return
	# The coarsest pages are wanted well before they come into view.
	var bolSeen: bool = _is_in_view(fltLeft + 0.5 * fltSize, fltBack + 0.5 * fltSize, (1.4 if bolTop else 0.65) * fltSize)
	if not bolSeen and not (bolTop and fltAway < KEEP_ROUND):
		return
	# How deep in the view the square is: its middle, give or take.
	var fltDeep: float = (fltLeft + 0.5 * fltSize) * _vc3Forward.x + (fltBack + 0.5 * fltSize) * _vc3Forward.z - _vc3Camera.y * _vc3Forward.y
	var fltDeepRange: float = 0.5 * fltSize * (absf(_vc3Forward.x) + absf(_vc3Forward.z))
	var bolWanted: bool = bolTop
	if not bolTop:
		var fltFarX: float = maxf(absf(fltLeft), absf(fltLeft + fltSize))
		var fltFarZ: float = maxf(absf(fltBack), absf(fltBack + fltSize))
		# A pixel is a blend of two levels, so each is wanted one level early.
		bolWanted = _needed_level(maxf(fltFarX, fltFarZ), sqrt(fltFarX * fltFarX + fltFarZ * fltFarZ),
				fltDeep + fltDeepRange) >= float(intLevel - 1) - LEVEL_MARGIN
	if bolWanted:
		intWanted += 1
		var vc3Page: Vector3i = Vector3i(intLevel, intX, intZ)
		var intSlot: int = _dicSlots.get(vc3Page, -1)
		if intSlot >= 0:
			_fltWantedArray[intSlot] = _fltNow
		else:
			_varMissingArray.append([float(intLevels - intLevel) * 100000.0 + fltAway, vc3Page])
	if bolSeen and intLevel > 0 and _needed_level(maxf(fltNearX, fltNearZ), fltAway, fltDeep - fltDeepRange) < float(intLevel) + LEVEL_MARGIN:
		for intChild: int in 4:
			_visit(intLevel - 1, intX * 2 + (intChild & 1), intZ * 2 + (intChild >> 1))


## Whether any of a flat square may be in view. Its middle is given from the camera.
func _is_in_view(fltX: float, fltZ: float, fltHalf: float) -> bool:
	var vc3Middle: Vector3 = Vector3(_vc3Camera.x + fltX, 0.0, _vc3Camera.z + fltZ)
	for plnSide: Plane in _plnViewArray:
		if plnSide.distance_to(vc3Middle) > fltHalf * (absf(plnSide.normal.x) + absf(plnSide.normal.z)):
			return false
	return true


## Gives slots to the next pages that need baking: [slot, page] each, at most intCount. They count as baked
## from here on, so draw them before the next frame is shown.
func take_pages(intCount: int) -> Array[Array]:
	var varTakenArray: Array[Array] = []
	var intDone: int = 0
	while varTakenArray.size() < intCount and intDone < _varMissingArray.size():
		var vc3Page: Vector3i = _varMissingArray[intDone][1]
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
		_varMissingArray = _varMissingArray.slice(intDone)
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
