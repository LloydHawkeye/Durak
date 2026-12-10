## Une carte à jouer affichée (face visible, ou dos si `card` est vide).
## États : jouable (contour doré), estompée, choisie (soulevée), cible (halo qui pulse).
extends Control

signal clicked(card: String)
signal hovered(card: String, inside: bool)

const RATIO := 349.0 / 240.0
const GOLD := Color("#f3c44f")

static var _textures := {}

var card := ""
var playable := false:
	set(v):
		playable = v
		queue_redraw()
var dimmed := false:
	set(v):
		dimmed = v
		queue_redraw()
var selected := false:
	set(v):
		selected = v
		queue_redraw()
var target := false:
	set(v):
		target = v
		queue_redraw()
var preview := false:
	set(v):
		preview = v
		queue_redraw()
var lift := 0.0:
	set(v):
		lift = v
		queue_redraw()
var hover_lift := true
var _pulse := 0.0


static func texture_for(c: String) -> Texture2D:
	var key := c if c != "" else "back"
	if not _textures.has(key):
		var path := "res://assets/cards/%s.png" % key
		_textures[key] = load(path) if ResourceLoader.exists(path) else null
	return _textures[key]


static func height_for(w: float) -> float:
	return w * RATIO


func setup(c: String, w: float, interactive := false) -> Control:
	card = c
	custom_minimum_size = Vector2(w, w * RATIO)
	size = custom_minimum_size
	pivot_offset = size / 2.0
	mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	if interactive:
		mouse_entered.connect(_on_enter)
		mouse_exited.connect(_on_exit)
		mouse_default_cursor_shape = Control.CURSOR_ARROW
	return self


func _process(delta: float) -> void:
	if target:
		_pulse = fmod(_pulse + delta * 3.0, TAU)
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		clicked.emit(card)
		accept_event()


func _on_enter() -> void:
	if playable and hover_lift and not selected:
		create_tween().tween_property(self, "lift", 14.0, 0.12)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if playable or target else Control.CURSOR_ARROW
	hovered.emit(card, true)


func _on_exit() -> void:
	if not selected:
		create_tween().tween_property(self, "lift", 0.0, 0.12)
	hovered.emit(card, false)


func _draw() -> void:
	var up := lift + (22.0 if selected else 0.0)
	var r := Rect2(Vector2(0, -up), size)
	var radius := int(size.x * 0.06)
	# Ombre
	var sh := StyleBoxFlat.new()
	sh.bg_color = Color(0, 0, 0, 0.35)
	sh.set_corner_radius_all(radius)
	draw_style_box(sh, Rect2(r.position + Vector2(1, 3), r.size))
	var tex := texture_for(card)
	var tint := Color(0.6, 0.6, 0.62) if dimmed else Color.WHITE
	if tex:
		draw_texture_rect(tex, r, false, tint)
	else:
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color("#fbf8f1") if card != "" else Color("#7a1d24")
		bg.set_corner_radius_all(radius)
		draw_style_box(bg, r)
		if card != "":
			draw_string(ThemeDB.fallback_font, r.position + Vector2(6, 22), card, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color.BLACK)
	if playable or selected or target or preview:
		var ring := StyleBoxFlat.new()
		ring.draw_center = false
		ring.set_corner_radius_all(radius + 2)
		var w := 3
		var col := GOLD
		if selected:
			col = Color.WHITE
			w = 4
		elif target:
			w = 4
			col = GOLD.lerp(Color.WHITE, 0.5 + 0.5 * sin(_pulse))
		elif preview:
			col = Color(1, 1, 1, 0.9)
		ring.set_border_width_all(w)
		ring.border_color = col
		if target or selected:
			ring.shadow_color = Color(GOLD, 0.7)
			ring.shadow_size = 10
		draw_style_box(ring, r.grow(2))
