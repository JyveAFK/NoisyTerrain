class_name DemoTouchControls
extends Control
## Buttons on the screen for phones and tablets, after BubbleCity's: a stick under the left thumb, wherever it lands, to fly;
## Up, Down and Fast under the right one; a drag anywhere else to look round; and along the right edge what
## the keys T, M, C, B, F3, L, H, R and K do. They come up once the screen is touched and go when a key or a real mouse button is pressed.

@export var camera: Camera3D
## The demo's text, which also does what the small buttons ask.
@export var hud: Label
@export var about: DemoAboutPage

# Sizes and places are in units of a screen 900 units high (see _unit()).
const STICK: float = 120.0
const KNOB: float = 52.0
const DEAD: float = 0.14 ## A thumb this near the stick's middle, as a share of its size, is not pushing it yet.
const STICK_SIDE: float = 0.42 ## Touches this far left are the stick, as a share of the screen,
const STICK_TOP: float = 0.3 ## and below its top part.
const STICK_REST: Vector2 = Vector2(215.0, 215.0) ## From the bottom left corner.
const SLACK: float = 1.2 ## Room round a button that still presses it.
const LOOK: float = 0.0045 ## Radians for each unit the finger moves.
const TEXT_SIZE: float = 22.0
const TAP_RADIUS: float = 40.0
const TAP_FIRST: Vector2 = Vector2(60.0, 52.0) ## From the top right corner.
const TAP_STEP: float = 84.0
const TAP_ROWS: int = 6
## Held down: name -> [from the bottom right corner, radius].
const HELD: Dictionary[String, Array] = {
	"Up": [Vector2(130.0, 330.0), 72.0], "Down": [Vector2(130.0, 145.0), 72.0], "Fast": [Vector2(310.0, 145.0), 72.0]}
## Tapped: name -> the key that does the same. After TAP_ROWS of them a second column starts, left of the first.
const TAPPED: Dictionary[String, Key] = {"Detail": KEY_T, "Mesas": KEY_M, "Canyons": KEY_C, "Clouds": KEY_B, "Text": KEY_F3, "About": KEY_L, "Air": KEY_H, "Rain": KEY_R, "Storm": KEY_K}

## Kept while the scene starts again.
static var touched: bool = OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")

var _fingers: Dictionary[int, String] = {} # Finger -> "stick", "look" or a button's name.
# Where each finger was last. A drag event's own "relative" is wrong in a browser with two fingers down: Godot 4.8 may
# measure it from the other finger (DisplayServerWeb::_touch_callback), which spins the view. Found in BubbleCity.
var _finger_at: Dictionary[int, Vector2] = {}
var _base: Vector2 = Vector2.ZERO # The stick's middle, and how far it is pushed (length 0 to 1).
var _push: Vector2 = Vector2.ZERO


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = touched
	resized.connect(_let_go)
	if about != null: # The fingers' ends go to the page.
		about.visibility_changed.connect(_let_go)
	_let_go()


## Pixels in a unit.
func _unit() -> float:
	return maxf(minf(size.x, size.y) / 900.0, 0.3) # (Any larger, and they overlap in a low window.)


func _place(button: String) -> Vector2:
	if HELD.has(button):
		return size - (HELD[button][0] as Vector2) * _unit()
	var number: int = TAPPED.keys().find(button)
	@warning_ignore("integer_division")
	var column: int = number / TAP_ROWS
	return Vector2(size.x - (TAP_FIRST.x + TAP_STEP * float(column)) * _unit(), (TAP_FIRST.y + TAP_STEP * float(number % TAP_ROWS)) * _unit())


func _radius(button: String) -> float:
	return (float(HELD[button][1]) if HELD.has(button) else TAP_RADIUS) * _unit()


func _button_at(at: Vector2) -> String:
	var best: String = ""
	var nearest: float = SLACK
	for button: String in HELD.keys() + TAPPED.keys():
		var away: float = at.distance_to(_place(button)) / _radius(button)
		if away < nearest:
			nearest = away
			best = button
	return best


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		if not touched:
			touched = true
			visible = true
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventKey or (event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION):
		# (Not for a mouse that only moves: in a browser, a finger that drags also counts as one.)
		if touched:
			touched = false
			visible = false
			_let_go()
	if not visible or not camera.can_process(): # (Not while the demo loads.)
		return
	if event is InputEventScreenTouch:
		var touch: InputEventScreenTouch = event as InputEventScreenTouch
		if touch.pressed:
			_finger_down(touch.index, touch.position)
		else:
			_finger_up(touch.index)
	elif event is InputEventScreenDrag:
		var drag: InputEventScreenDrag = event as InputEventScreenDrag
		_finger_moved(drag.index, drag.position)


func _finger_down(finger: int, at: Vector2) -> void:
	var what: String = _button_at(at)
	if what == "":
		what = "look"
		if at.x < size.x * STICK_SIDE and at.y > size.y * STICK_TOP and not _is_held("stick"):
			what = "stick"
			_base = at
			_push = Vector2.ZERO
	_fingers[finger] = what
	_finger_at[finger] = at
	_steer()
	if TAPPED.has(what):
		hud.press(TAPPED[what])


func _finger_up(finger: int) -> void:
	if _fingers.get(finger, "") == "stick":
		_rest_stick()
	_fingers.erase(finger)
	_finger_at.erase(finger)
	_steer()


func _finger_moved(finger: int, at: Vector2) -> void:
	var what: String = _fingers.get(finger, "")
	var moved: Vector2 = at - _finger_at.get(finger, at)
	_finger_at[finger] = at
	if what == "stick":
		_push = ((at - _base) / (STICK * _unit())).limit_length(1.0)
		_steer()
	elif what == "look":
		camera.turn(moved * LOOK / _unit())


func _is_held(what: String) -> bool:
	return _fingers.values().has(what)


## Hands what the fingers hold to the camera.
func _steer() -> void:
	var push: Vector2 = Vector2.ZERO
	if _push.length() > DEAD:
		push = _push.normalized() * inverse_lerp(DEAD, 1.0, _push.length())
	camera.touch_move = Vector3(push.x, float(_is_held("Up")) - float(_is_held("Down")), push.y)
	camera.touch_fast = _is_held("Fast")
	queue_redraw()


func _rest_stick() -> void:
	_push = Vector2.ZERO
	_base = Vector2(STICK_REST.x * _unit(), size.y - STICK_REST.y * _unit())


func _let_go() -> void:
	_fingers.clear()
	_finger_at.clear()
	_rest_stick()
	_steer()


func _notification(what: int) -> void:
	# The browser or phone may keep the end of a touch to itself.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and is_node_ready():
		_let_go()


func _draw() -> void:
	_draw_round(_base, STICK * _unit(), _is_held("stick"), 0.22)
	_draw_round(_base + _push * STICK * _unit(), KNOB * _unit(), _is_held("stick"), 0.5)
	for button: String in HELD.keys() + TAPPED.keys():
		var at: Vector2 = _place(button)
		_draw_round(at, _radius(button), _is_held(button), 0.5)
		var font: Font = get_theme_default_font()
		var letters: int = roundi(TEXT_SIZE * _unit())
		var wide: float = font.get_string_size(button, HORIZONTAL_ALIGNMENT_LEFT, -1.0, letters).x
		if wide > _radius(button) * 1.7: # Long names get smaller letters.
			letters = floori(float(letters) * _radius(button) * 1.7 / wide)
			wide = font.get_string_size(button, HORIZONTAL_ALIGNMENT_LEFT, -1.0, letters).x
		var down: float = (font.get_ascent(letters) - font.get_descent(letters)) * 0.5
		draw_string(font, at + Vector2(-wide * 0.5, down), button, HORIZONTAL_ALIGNMENT_LEFT, -1.0, letters)


func _draw_round(at: Vector2, radius: float, held: bool, alpha: float) -> void:
	draw_circle(at, radius, Color(0.35, 0.45, 0.55, 0.75) if held else Color(0.08, 0.11, 0.15, alpha))
	draw_arc(at, radius, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 1.0 if held else 0.55), (6.0 if held else 2.5) * _unit(), true)
