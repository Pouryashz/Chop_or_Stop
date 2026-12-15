extends Node3D

@export var ground: MeshInstance3D # Le terrain : la caméra n'en sort pas
@export var follow_target: Node3D # Le train (F pour le suivre)
@export var following := false # false = style LoL (souris au bord de l'écran)
@export var follow_smoothing := 5.0
@export var pan_speed := 6.0 # Vitesse du déplacement à la souris
@export var edge_margin := 20.0 # Distance au bord de l'écran (pixels)
@export var zoom_in_limit := 0.5 # Zoom avant max (0.5 = deux fois plus près)
@export var zoom_out_limit := 1.5 # Zoom arrière max
@export var zoom_step := 1.1

var bounds: AABB
var base_distance := 0.0 # Distance réglée dans l'éditeur
var base_size := 0.0 # Taille réglée dans l'éditeur (vue orthogonale)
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
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom = clampf(zoom / zoom_step, zoom_in_limit, zoom_out_limit)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom = clampf(zoom * zoom_step, zoom_in_limit, zoom_out_limit)


func _process(delta: float) -> void:
	# Zoom en douceur
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		camera.size = lerpf(camera.size, base_size * zoom, 10.0 * delta)
	else:
		var dist := lerpf(camera.position.length(), base_distance * zoom, 10.0 * delta)
		camera.position = camera.position.normalized() * dist


func _physics_process(delta: float) -> void:
	if following and follow_target:
		var t := 1.0 - exp(-follow_smoothing * delta)
		global_position.x = lerpf(global_position.x, follow_target.global_position.x, t)
		global_position.z = lerpf(global_position.z, follow_target.global_position.z, t)
	else:
		var dir := _edge_direction()
		if dir != Vector2.ZERO:
			var move := Vector3(dir.x, 0.0, dir.y).normalized().rotated(Vector3.UP, rotation.y)
			global_position += move * pan_speed * delta

	if ground:
		global_position.x = clampf(global_position.x, bounds.position.x, bounds.end.x)
		global_position.z = clampf(global_position.z, bounds.position.z, bounds.end.z)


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
