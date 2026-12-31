class_name DemoAboutPage
extends CanvasLayer
## The about page of the demo: this project's license, who else is to be credited, and the licenses of Godot and its parts, which
## Godot lists itself. L opens and closes it (hud.gd), and so does the About button on a touch screen. Flying stops meanwhile.

@export var camera: Camera3D

const TABS: PackedStringArray = ["About", "Godot", "Parts of Godot"]
const HEADING: Color = Color(0.62, 0.83, 1.0)
const LINK: Color = Color(1.0, 0.85, 0.5)
## The size of the letters, as a share of the screen's shorter side. Touch screens may have very small pixels.
const LETTERS: float = 0.022
const LETTERS_TOUCH: float = 0.034
const LETTERS_LEAST: int = 14
const SCROLL_STEP: float = 3.0 ## Lines for each press of an arrow key.

var _back: ColorRect
var _margin: MarginContainer
var _scroll: ScrollContainer
var _pages: Array[RichTextLabel] = []
var _tabs: Array[Button] = []
var _theme: Theme = Theme.new()
var _was_mode: Node.ProcessMode = Node.PROCESS_MODE_INHERIT


func _ready() -> void:
	layer = 50 # Over the demo's text and buttons, under the loading screen.
	hide()
	get_viewport().size_changed.connect(_fit)


func open() -> void:
	if visible or not camera.can_process(): # (Not while the demo loads.)
		return
	if _back == null: # Made when first wanted.
		_make()
	_was_mode = camera.process_mode
	camera.process_mode = Node.PROCESS_MODE_DISABLED
	show()
	_fit()
	_show_tab(0)


func close() -> void:
	if not visible:
		return
	hide()
	camera.process_mode = _was_mode


func _make() -> void:
	_back = ColorRect.new()
	_back.color = Color(0.05, 0.08, 0.11, 0.98)
	_back.theme = _theme
	add_child(_back)
	_back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin = MarginContainer.new()
	_back.add_child(_margin)
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column: VBoxContainer = VBoxContainer.new()
	_margin.add_child(column)
	var bar: HBoxContainer = HBoxContainer.new()
	column.add_child(bar)
	column.add_theme_constant_override("separation", 12)
	var group: ButtonGroup = ButtonGroup.new()
	for number: int in TABS.size():
		var tab: Button = _make_button(bar, TABS[number], _show_tab.bind(number))
		tab.toggle_mode = true
		tab.button_group = group
		_tabs.append(tab)
	var gap: Control = Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(gap)
	_make_button(bar, "Close", close)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	var stack: VBoxContainer = VBoxContainer.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(stack)
	for number: int in TABS.size():
		var page: RichTextLabel = RichTextLabel.new()
		page.fit_content = true
		page.scroll_active = false
		page.mouse_filter = Control.MOUSE_FILTER_PASS # So that a finger on the text scrolls it.
		page.hide()
		page.meta_clicked.connect(func(link: Variant) -> void: OS.shell_open(str(link)))
		stack.add_child(page)
		_pages.append(page)


func _make_button(bar: HBoxContainer, title: String, action: Callable) -> Button:
	var button: Button = Button.new()
	button.text = title
	button.focus_mode = Control.FOCUS_NONE # The arrow keys scroll.
	button.pressed.connect(action)
	bar.add_child(button)
	return button


## Sizes for the screen as it is now.
func _fit() -> void:
	if _back == null or not visible:
		return
	var screen: Vector2 = get_viewport().get_visible_rect().size
	var shorter: float = minf(screen.x, screen.y)
	_theme.default_font_size = maxi(LETTERS_LEAST, roundi(shorter * (LETTERS_TOUCH if DemoTouchControls.touched else LETTERS)))
	for side: String in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		_margin.add_theme_constant_override(side, roundi(shorter * 0.04))


func _show_tab(number: int) -> void:
	for other: int in _pages.size():
		_tabs[other].set_pressed_no_signal(other == number)
		_pages[other].visible = other == number
	if _pages[number].get_parsed_text() == "":
		_write(_pages[number], text_of(number))
	_scroll.scroll_vertical = 0


## What a tab says. Lines that start with # are headings.
static func text_of(number: int) -> String:
	match number:
		0:
			return "# NoisyTerrain\n\nEndless land made from noise, for Godot.\nhttps://github.com/JyveAFK/NoisyTerrain\n\n%s\n\n# License of NoisyTerrain\n\n%s\n\n# License of SunshineAtmosphere and SunshineSDF\n\n%s" % [
				DemoAboutText.CREDITS, DemoAboutText.LICENSE, DemoAboutText.SUNSHINE_ATMOSPHERE]
		1:
			return "# Godot Engine %s\n\nThis demo uses Godot Engine, available under the following license:\n\n%s\n\nhttps://godotengine.org/license" % [
				Engine.get_version_info()["string"], Engine.get_license_text().strip_edges()]
	return _parts_of_godot()


static func _parts_of_godot() -> String:
	var lines: PackedStringArray = ["# Parts of Godot", "",
		"Godot contains work by others, listed here by Godot itself. Some of it is only used in the editor or on some systems. The texts of the licenses come after the list. Expat is another name for the MIT license."]
	for part: Dictionary in Engine.get_copyright_info():
		lines.append("\n# %s" % part["name"])
		for piece: Dictionary in part["parts"]:
			for holder: String in piece["copyright"]:
				lines.append("Copyright (c) %s" % holder)
			lines.append("License: %s" % piece["license"])
	var licenses: Dictionary = Engine.get_license_info()
	for title: String in licenses:
		lines.append("\n# License: %s\n\n%s" % [title, (licenses[title] as String).strip_edges()])
	return "\n".join(lines)


func _write(page: RichTextLabel, text: String) -> void:
	for line: String in text.split("\n"):
		if line.begins_with("#"):
			page.push_color(HEADING)
			page.add_text(line.lstrip("#").strip_edges())
			page.pop()
		elif line.begins_with("https://"):
			page.push_meta(line)
			page.push_color(LINK)
			page.add_text(line)
			page.pop()
			page.pop()
		else:
			page.add_text(line.replace("`", ""))
		page.newline()


## Before the demo's own keys, which wait while the page is open.
func _input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if not visible or key == null or not key.pressed:
		return
	get_viewport().set_input_as_handled()
	var line: float = float(_theme.default_font_size) * 1.4
	match key.keycode:
		KEY_L, KEY_ESCAPE:
			if not key.echo:
				close()
		KEY_DOWN:
			_scroll_by(line * SCROLL_STEP)
		KEY_UP:
			_scroll_by(-line * SCROLL_STEP)
		KEY_PAGEDOWN, KEY_SPACE:
			_scroll_by(_scroll.size.y - line)
		KEY_PAGEUP:
			_scroll_by(line - _scroll.size.y)
		KEY_HOME:
			_scroll.scroll_vertical = 0
		KEY_END:
			_scroll_by(_scroll.get_v_scroll_bar().max_value)


func _scroll_by(pixels: float) -> void:
	_scroll.scroll_vertical += roundi(pixels)
