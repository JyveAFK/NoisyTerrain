class_name SurfaceFields
extends RefCounted
## Works out what the ground is like under a tile: patch noise, height, steepness and moisture, as a tiny texture for
## surface_bake.gdshader. For the coarsest pages also the shape of the land, from which SurfacePages tells which tiles the
## camera needs. Everything comes from the NoiseTerrainSettings, so cell overrides and settings of your own work too.
## Give each worker thread its own thread_copy().

## Steps across a page, and the longest a step may get (m): coarse pages take more of them, or their patches would not
## match those of the finer ones.
const STEPS: int = 8
const STEP_LONGEST: float = 8.0
## Steepness is the slope over this far (m) each way, on every level. Over a page's own steps each level would give another
## answer, and surfaces would change as you come closer.
const STEEP_REACH: float = 8.0
## Metres between the points height, steepness and moisture are taken at, on fine pages. They change slowly.
const SLOW_STEP: float = 2.0

var _objPatchNoise: FastNoiseLite
var _resSettings: NoiseTerrainSettings # Null = flat ground at height 0, halfway between dry and wet.


## The shape of the land on one of the coarsest pages, at every level down to squares of STEP_LONGEST metres.
class Shape:
	var intTop: int = 0 # The page's level.
	var intLowest: int = 0 # The level of the smallest squares.
	## Per square, level by level from the smallest: lowest and highest point, slope x and z (metres per metre), and the
	## most any smaller square's slope differs from that.
	var fltSquareArray: PackedFloat32Array = PackedFloat32Array()
	var intStartArray: PackedInt32Array = PackedInt32Array() # Where each level starts in it.

	## Where the numbers of a page on this one start. Pages smaller than the smallest square get that square's.
	func find(intLevel: int, intX: int, intZ: int) -> int:
		var intUse: int = maxi(intLevel, intLowest)
		var intAcross: int = 1 << (intTop - intUse)
		var intDown: int = intUse - intLevel
		var intColumn: int = (intX >> intDown if intX >= 0 else floori(float(intX) / float(1 << intDown))) & (intAcross - 1)
		var intRow: int = (intZ >> intDown if intZ >= 0 else floori(float(intZ) / float(1 << intDown))) & (intAcross - 1)
		return intStartArray[intUse - intLowest] + (intRow * intAcross + intColumn) * 5


func setup(resSurface: NoiseTerrainSurface, resSettings: NoiseTerrainSettings = null) -> void:
	_objPatchNoise = resSurface.make_patch_noise()
	_resSettings = resSettings


func thread_copy() -> SurfaceFields:
	var objCopy: SurfaceFields = SurfaceFields.new()
	objCopy._objPatchNoise = _objPatchNoise.duplicate()
	objCopy._resSettings = _resSettings.thread_copy() if _resSettings != null else null
	return objCopy


## The field texture of a page (level, x, z), as an image: patch noise, height (m), steepness (degrees), moisture.
## It has STEPS steps or more, plus one on each side for the border. Samples sit on the same world positions as the next page's, so
## tiles agree along their edges. With bolShape it gives [image, Shape], else [image].
func make(vc3Page: Vector3i, bolShape: bool = false) -> Array:
	var fltSize: float = SurfaceBaker.get_page_size(vc3Page.x)
	var fltCornerX: float = float(vc3Page.y) * fltSize
	var fltCornerZ: float = float(vc3Page.z) * fltSize
	var intSteps: int = maxi(STEPS, ceili(fltSize / STEP_LONGEST))
	var intAcross: int = intSteps + 3
	var fltStep: float = fltSize / float(intSteps)
	# The slow ones: a step may span several of the patch noise's.
	var intSlow: int = clampi(floori(fltSize / SLOW_STEP), 1, intSteps)
	var intSlowAcross: int = intSlow + 3
	var fltSlowStep: float = fltSize / float(intSlow)
	var vc3SlowArray: PackedVector3Array = PackedVector3Array() # Height, steepness, moisture.
	var fltHeightArray: PackedFloat32Array = PackedFloat32Array()
	var intRing: int = 0
	var intWide: int = 0
	if _resSettings != null:
		# A wider grid of heights gives the steepness as well. Steps too small for that ask for it point by point.
		if fltSlowStep >= SLOW_STEP and fltSize >= 8.0:
			intRing = maxi(roundi(STEEP_REACH / fltSlowStep), 1)
			intWide = intSlowAcross + 2 * intRing
			fltHeightArray.resize(intWide * intWide)
			for intZ: int in intWide:
				for intX: int in intWide:
					fltHeightArray[intZ * intWide + intX] = _resSettings.height(fltCornerX + float(intX - 1 - intRing) * fltSlowStep,
							fltCornerZ + float(intZ - 1 - intRing) * fltSlowStep)
		vc3SlowArray.resize(intSlowAcross * intSlowAcross)
		for intZ: int in intSlowAcross:
			for intX: int in intSlowAcross:
				vc3SlowArray[intZ * intSlowAcross + intX] = _look(fltCornerX + float(intX - 1) * fltSlowStep, fltCornerZ + float(intZ - 1) * fltSlowStep,
						fltHeightArray, (intZ + intRing) * intWide + intX + intRing, intRing, intWide, fltSlowStep)
	var fltFieldArray: PackedFloat32Array = PackedFloat32Array()
	fltFieldArray.resize(intAcross * intAcross * 4)
	var intAt: int = 0
	for intZ: int in intAcross:
		for intX: int in intAcross:
			var fltNoise: float = _objPatchNoise.get_noise_2d(fltCornerX + float(intX - 1) * fltStep, fltCornerZ + float(intZ - 1) * fltStep)
			var vc3Slow: Vector3 = Vector3(0.0, 0.0, 0.5)
			if _resSettings != null:
				if intSlow == intSteps:
					vc3Slow = vc3SlowArray[intZ * intSlowAcross + intX]
				else:
					vc3Slow = _between(vc3SlowArray, intSlowAcross, 1.0 + float(intX - 1) * fltStep / fltSlowStep, 1.0 + float(intZ - 1) * fltStep / fltSlowStep)
			fltFieldArray[intAt] = clampf(0.5 + 0.5 * fltNoise, 0.0, 1.0)
			fltFieldArray[intAt + 1] = vc3Slow.x
			fltFieldArray[intAt + 2] = vc3Slow.y
			fltFieldArray[intAt + 3] = vc3Slow.z
			intAt += 4
	var imgFields: Image = Image.create_from_data(intAcross, intAcross, false, Image.FORMAT_RGBAF, fltFieldArray.to_byte_array())
	imgFields.convert(Image.FORMAT_RGBAH) # Web browsers can't smooth full floats.
	if not bolShape or _resSettings == null:
		return [imgFields]
	return [imgFields, _make_shape(vc3Page.x, fltHeightArray, intWide, intRing + 1, intSlow, fltSlowStep)]


## Height, steepness and moisture at a point. The heights round it come from the grid, if there is one.
func _look(fltX: float, fltZ: float, fltHeightArray: PackedFloat32Array, intAt: int, intRing: int, intWide: int, fltStep: float) -> Vector3:
	var fltHeight: float
	var fltAcross: float
	var fltAlong: float
	if intRing > 0:
		fltHeight = fltHeightArray[intAt]
		fltAcross = (fltHeightArray[intAt + intRing] - fltHeightArray[intAt - intRing]) / (2.0 * float(intRing) * fltStep)
		fltAlong = (fltHeightArray[intAt + intRing * intWide] - fltHeightArray[intAt - intRing * intWide]) / (2.0 * float(intRing) * fltStep)
	else:
		fltHeight = _resSettings.height(fltX, fltZ)
		fltAcross = (_resSettings.height(fltX + STEEP_REACH, fltZ) - _resSettings.height(fltX - STEEP_REACH, fltZ)) / (2.0 * STEEP_REACH)
		fltAlong = (_resSettings.height(fltX, fltZ + STEEP_REACH) - _resSettings.height(fltX, fltZ - STEEP_REACH)) / (2.0 * STEEP_REACH)
	return Vector3(fltHeight, rad_to_deg(atan(sqrt(fltAcross * fltAcross + fltAlong * fltAlong))), _resSettings.moisture(fltX, fltZ))


static func _between(vc3Array: PackedVector3Array, intAcross: int, fltX: float, fltZ: float) -> Vector3:
	var intX: int = clampi(floori(fltX), 0, intAcross - 2)
	var intZ: int = clampi(floori(fltZ), 0, intAcross - 2)
	var intAt: int = intZ * intAcross + intX
	return vc3Array[intAt].lerp(vc3Array[intAt + 1], fltX - float(intX)).lerp(
			vc3Array[intAt + intAcross].lerp(vc3Array[intAt + intAcross + 1], fltX - float(intX)), fltZ - float(intZ))


## intFirst: the page's corner in the grid of heights, across and down.
static func _make_shape(intLevel: int, fltHeightArray: PackedFloat32Array, intWide: int, intFirst: int, intSquares: int, fltStep: float) -> Shape:
	var objShape: Shape = Shape.new()
	objShape.intTop = intLevel
	objShape.intLowest = roundi(log(fltStep) / log(2.0))
	for intZ: int in intSquares:
		for intX: int in intSquares:
			var intAt: int = (intFirst + intZ) * intWide + intFirst + intX
			var fltA: float = fltHeightArray[intAt]
			var fltB: float = fltHeightArray[intAt + 1]
			var fltC: float = fltHeightArray[intAt + intWide]
			var fltD: float = fltHeightArray[intAt + intWide + 1]
			objShape.fltSquareArray.append_array(PackedFloat32Array([minf(minf(fltA, fltB), minf(fltC, fltD)), maxf(maxf(fltA, fltB), maxf(fltC, fltD)),
				(fltB - fltA + fltD - fltC) / (2.0 * fltStep), (fltC - fltA + fltD - fltB) / (2.0 * fltStep), 0.1]))
	objShape.intStartArray.append(0)
	var intFiner: int = 0
	var intAcross: int = intSquares >> 1
	while intAcross >= 1:
		objShape.intStartArray.append(objShape.fltSquareArray.size())
		for intZ: int in intAcross:
			for intX: int in intAcross:
				var intAtArray: PackedInt32Array = PackedInt32Array()
				for intChild: int in 4:
					intAtArray.append(intFiner + ((intZ * 2 + (intChild >> 1)) * intAcross * 2 + intX * 2 + (intChild & 1)) * 5)
				var fltLow: float = INF
				var fltHigh: float = -INF
				var vc2Slope: Vector2 = Vector2.ZERO
				for intAt: int in intAtArray:
					fltLow = minf(fltLow, objShape.fltSquareArray[intAt])
					fltHigh = maxf(fltHigh, objShape.fltSquareArray[intAt + 1])
					vc2Slope += 0.25 * Vector2(objShape.fltSquareArray[intAt + 2], objShape.fltSquareArray[intAt + 3])
				var fltSpread: float = 0.0
				for intAt: int in intAtArray:
					fltSpread = maxf(fltSpread, objShape.fltSquareArray[intAt + 4]
							+ vc2Slope.distance_to(Vector2(objShape.fltSquareArray[intAt + 2], objShape.fltSquareArray[intAt + 3])))
				objShape.fltSquareArray.append_array(PackedFloat32Array([fltLow, fltHigh, vc2Slope.x, vc2Slope.y, fltSpread]))
		intFiner = objShape.intStartArray[objShape.intStartArray.size() - 1]
		intAcross = intAcross >> 1
	return objShape
