extends Node3D

@export var ground: MeshInstance3D # The terrain: the camera never leaves it
@export var follow_target: Node3D # Who the camera follows (the Cowgirl). Press F to toggle
@export var following := true # false = LoL style (move the mouse to the screen edge)
@export var follow_smoothing := 5.0
@export var look_ahead := 0.5 # How far (world units) the mouse can push the view away from the target
@export var look_dead_zone := 0.15 # Mouse movement near the screen centre that is ignored (0..1)
@export var pan_speed := 6.0 # Edge-pan speed when not following
@export var edge_margin := 20.0 # Distance from the screen edge that starts edge-pan (pixels)
@export var zoom_in_limit := 0.5 # Max zoom in (0.5 = twice as close)
@export var zoom_out_limit := 1.5 # Max zoom out
@export var zoom_step := 1.1

var bounds: AABB
var base_distance := 0.0 # Camera distance set in the editor
var base_size := 0.0 # Camera size set in the editor (orthogonal view)
var zoom := 1.0

@onready var camera: Camera3D = $IsometricCamera


func _ready() -> void:
	process_physics_priority = 20
	base_distance = camera.position.length()
	base_size = camera.size
	if ground:
		bounds = ground.global_transform * ground.get_aabb()
	_snap_to_target.call_deferred()


func _snap_to_target() -> void:
	if following and follow_target:
		global_position.x = follow_target.global_position.x
		global_position.z = follow_target.global_position.z
		reset_physics_interpolation()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F:
		following = not following
	elif event is InputEventMouseButton and event.pressed and event.ctrl_pressed: # Ctrl + wheel zooms (wheel alone switches tools)
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom = clampf(zoom / zoom_step, zoom_in_limit, zoom_out_limit)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom = clampf(zoom * zoom_step, zoom_in_limit, zoom_out_limit)


func _process(delta: float) -> void:
	# Smooth zoom
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		camera.size = lerpf(camera.size, base_size * zoom, 10.0 * delta)
	else:
		var dist := lerpf(camera.position.length(), base_distance * zoom, 10.0 * delta)
		camera.position = camera.position.normalized() * dist


func _physics_process(delta: float) -> void:
	if following and follow_target:
		# Aim at the target, pushed a little toward where the mouse points
		var goal := follow_target.global_position + _mouse_offset() * zoom
		var t := 1.0 - exp(-follow_smoothing * delta)
		global_position.x = lerpf(global_position.x, goal.x, t)
		global_position.z = lerpf(global_position.z, goal.z, t)
	else:
		var dir := _edge_direction()
		if dir != Vector2.ZERO:
			var move := Vector3(dir.x, 0.0, dir.y).normalized().rotated(Vector3.UP, rotation.y)
			global_position += move * pan_speed * delta

	if ground:
		global_position.x = clampf(global_position.x, bounds.position.x, bounds.end.x)
		global_position.z = clampf(global_position.z, bounds.position.z, bounds.end.z)


# Ground offset from the mouse: centre of the screen = 0, screen edge = look_ahead
func _mouse_offset() -> Vector3:
	var screen := get_viewport().get_visible_rect().size
	if screen.x <= 0.0 or screen.y <= 0.0:
		return Vector3.ZERO
	var m := (get_viewport().get_mouse_position() / screen) * 2.0 - Vector2.ONE # -1..1 on each axis
	m = m.clamp(Vector2(-1, -1), Vector2(1, 1))
	if m.length() < look_dead_zone:
		return Vector3.ZERO
	m = m.normalized() * inverse_lerp(look_dead_zone, 1.0, minf(m.length(), 1.0))

	# Screen right and screen up, flattened onto the ground
	var right := camera.global_basis.x
	right.y = 0.0
	var up := -camera.global_basis.z
	up.y = 0.0
	if right.length() < 0.001 or up.length() < 0.001:
		return Vector3.ZERO
	return (right.normalized() * m.x - up.normalized() * m.y) * look_ahead


func _edge_direction() -> Vector2:
	var mouse := get_viewport().get_mouse_position()
	var screen := get_viewport().get_visible_rect().size
	var dir := Vector2.ZERO
	if mouse.x <= edge_margin:
		dir.x = -1.0
	elif mouse.x >= screen.x - edge_margin:
		dir.x = 1.0
	if mouse.y <= edge_margin:
		dir.y = -1.0
	elif mouse.y >= screen.y - edge_margin:
		dir.y = 1.0
	return dir
