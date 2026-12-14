extends Node3D


const MAIN_IDLE := "mixamo_com" # Main idle
const EXTRA_IDLES := ["Idle_2/mixamo_com", "Idle_3/mixamo_com"] # Extra idles
const WALK := "Walk/mixamo_com" # Walk
const RUN := "Run/mixamo_com" # Run
const RUN_LIBRARY := preload("res://game/assets/Main/Girl/Cowgirl/Run/Run.fbx") # Run animation file
const CUT := "Cutting_Tree/mixamo_com" # Cutting trees
const CUT_LIBRARY := preload("res://game/assets/Main/Girl/Cowgirl/Cut/Cutting_Tree.fbx") # Cutting animation file
const LOG_PILE := preload("res://game/assets/working/Log_Pile.glb") # Logs left after a tree is chopped
const WAIT_TIME := 10.0 # Seconds before an extra idle plays
const BLEND := 0.3 # Blend time between animations

@export var walk_speed := 0.12 # Walk speed (metres per second)
@export var run_multiplier := 2.5 # Running is X times faster than walking
@export var turn_speed := 7.0 # How fast the character turns
@export var max_run_time := 30.0 # Max running time before exhaustion (seconds)
@export var recovery_time := 60.0 # Time to recover full stamina (seconds)
@export var move_angle_offset := 45.0 # Extra rotation applied to the movement keys (degrees)
@export var forest: Forest # The forest node (Visuals/Forest)
@export var tree_selector: MeshInstance3D # Ring shown around the selected tree
@export var chop_range := 0.25 # How close a tree must be to be selected
@export var log_pile_scale := 0.15 # Size of the log pile in the world

@export_group("Axe")
@export var axe_scene: PackedScene # Drag Axe.glb here
@export var hand_bone := "mixamorig_RightHand" # Bone the axe is attached to
@export var axe_size := 0.45 # Axe length as a fraction of the character's height
@export var axe_rotation := Vector3(0.0, 0.0, 90.0) # Axe rotation in the hand (degrees); try steps of 90 if it looks wrong
@export var axe_grip := 0.2 # Where the hand holds the handle (0 = bottom end, 1 = head)

@onready var anim: AnimationPlayer = $AnimationPlayer

var timer := 0.0
var playing_extra := false
var is_running := false # True while Shift is held during movement
var stamina := 0.0 # Remaining stamina (seconds of running)
var exhausted := false # True once stamina has dropped to zero
var selected_tree := -1 # Index of the tree inside the ring, -1 if none
var busy := false # True while the player is cutting a tree
var chop_timer := 0.0 # Seconds left until the tree falls
var chopping_tree := -1 # Index of the tree being chopped

enum Tool { HAND, AXE }
var tool := Tool.HAND # What the character is holding (mouse wheel or keys 1 / 2 to switch)
var axe: Node3D # The axe model in the right hand


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	stamina = max_run_time
	_load_run_library()
	_load_cut_library()
	anim.animation_finished.connect(_on_animation_finished)
	anim.play(MAIN_IDLE)
	if forest == null:
		push_warning("Cowgirl: assign the Forest node in the Inspector, otherwise trees can't be chopped")
	_attach_axe.call_deferred()


# Puts the axe in the right hand, sized relative to the character, hidden until equipped
func _attach_axe() -> void:
	if axe_scene == null:
		push_warning("Cowgirl: drag Axe.glb into 'Axe Scene' in the Inspector")
		return
	var skeleton := find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null or skeleton.find_bone(hand_bone) < 0:
		push_warning("Cowgirl: bone '%s' not found" % hand_bone)
		return
	var body_len := _height_of(self) # measured before the axe is added
	var holder := BoneAttachment3D.new()
	holder.bone_name = hand_bone
	skeleton.add_child(holder)
	axe = axe_scene.instantiate() as Node3D
	holder.add_child(axe)
	await get_tree().process_frame # let the attachment follow the bone once

	var axe_len := _height_of(axe) # world length of the axe at scale 1
	if axe_len <= 0.0 or body_len <= 0.0:
		return
	var s := (axe_size * body_len) / axe_len # local scale that gives the wanted world size
	axe.basis = Basis.from_euler(axe_rotation * PI / 180.0).scaled(Vector3.ONE * s)
	axe.position = axe.basis * Vector3(0.0, -axe_grip * _local_height(axe), 0.0)
	axe.visible = tool == Tool.AXE
	print("Axe attached to %s: character %.3f tall, axe %.3f long, scale %.2f" % [hand_bone, body_len, axe_size * body_len, s])


# World height of everything visible under a node
func _height_of(node: Node3D) -> float:
	var box := AABB()
	var first := true
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box.size.y if not first else 0.0


# Height of a model in its own (unscaled) space
func _local_height(node: Node3D) -> float:
	var box := AABB()
	var first := true
	var inv := node.global_transform.affine_inverse()
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = (inv * (mi as MeshInstance3D).global_transform) * (mi as MeshInstance3D).get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box.size.y if not first else 0.0


func _set_tool(t: Tool) -> void:
	if busy or t == tool:
		return
	tool = t
	if axe:
		axe.visible = tool == Tool.AXE
	print("Tool: ", "AXE" if tool == Tool.AXE else "HAND", " (axe in hand: ", axe != null, ")")


# Shows the ring around the nearest choppable tree, hides it otherwise
func _update_selector() -> void:
	if forest == null or tree_selector == null:
		return
	if tool != Tool.AXE:
		selected_tree = -1
		tree_selector.visible = false
		return

	selected_tree = forest.find_tree(global_position, chop_range)
	if selected_tree >= 0:
		var pos: Vector3 = forest.get_tree_position(selected_tree)
		tree_selector.global_position = pos + Vector3(0.0, 0.01, 0.0)
		tree_selector.visible = true
	else:
		tree_selector.visible = false


# Loads the "Run" library from code if the AnimationPlayer is missing it
func _load_run_library() -> void:
	if anim.has_animation(RUN):
		return
	if anim.has_animation_library("Run"):
		anim.remove_animation_library("Run")
	anim.add_animation_library("Run", RUN_LIBRARY)


func _process(delta: float) -> void:
	_update_selector()
	if busy:
		_update_chop(delta)
		return

	var dir := _get_move_direction()
	var wants_to_run := dir != Vector3.ZERO and Input.is_physical_key_pressed(KEY_SHIFT)

	# Only run when not exhausted
	is_running = wants_to_run and not exhausted
	_update_stamina(delta)

	if dir != Vector3.ZERO:
		_move(dir, delta)
	else:
		_idle(delta)


# Stamina drains while running and refills the rest of the time
# Loads the "Cutting_Tree" library from code if the AnimationPlayer is missing it
func _load_cut_library() -> void:
	if anim.has_animation(CUT):
		return
	if anim.has_animation_library("Cutting_Tree"):
		anim.remove_animation_library("Cutting_Tree")
	anim.add_animation_library("Cutting_Tree", CUT_LIBRARY)
	print("Cut animation loaded: ", anim.has_animation(CUT))


func _update_stamina(delta: float) -> void:
	if is_running:
		stamina -= delta
		if stamina <= 0.0:
			stamina = 0.0
			exhausted = true
			is_running = false
	else:
		stamina += (max_run_time / recovery_time) * delta
		if stamina >= max_run_time:
			stamina = max_run_time
			exhausted = false


# Mouse wheel or keys 1 / 2 switch tools; left click chops the selected tree
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_1:
			_set_tool(Tool.HAND)
		elif event.keycode == KEY_2:
			_set_tool(Tool.AXE)
	elif event is InputEventMouseButton and event.pressed:
		if event.ctrl_pressed:
			return # Ctrl + wheel is camera zoom
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_set_tool(Tool.AXE if tool == Tool.HAND else Tool.HAND)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if busy:
				return
			if tool != Tool.AXE:
				print("Click: take the axe first (mouse wheel or key 2)")
			elif selected_tree < 0:
				print("Click: no tree close enough (chop_range = ", chop_range, ")")
			else:
				_start_chop()


# Faces the tree and plays the cutting animation
func _start_chop() -> void:
	busy = true
	chopping_tree = selected_tree
	chop_timer = forest.time_to_chop(chopping_tree)
	var to_tree: Vector3 = forest.get_tree_position(chopping_tree) - global_position
	rotation.y = atan2(to_tree.x, to_tree.z)
	anim.play(CUT, BLEND)
	print("Chopping tree ", chopping_tree, " for ", chop_timer, " s, animation now: ", anim.current_animation)


# Counts down while chopping; any movement key cancels
func _update_chop(delta: float) -> void:
	if _get_move_direction() != Vector3.ZERO:
		busy = false
		chopping_tree = -1
		anim.play(MAIN_IDLE, BLEND)
		return
	chop_timer -= delta
	if chop_timer <= 0.0:
		_finish_chop()


# The tree falls away from the player and leaves a log pile
func _finish_chop() -> void:
	var tree_pos: Vector3 = forest.get_tree_position(chopping_tree)
	var dir: Vector3 = tree_pos - global_position
	dir.y = 0.0
	var logs: int = forest.chop(chopping_tree, dir.normalized())
	print("Got ", logs, " logs")
	_spawn_log_pile(tree_pos)
	busy = false
	chopping_tree = -1
	anim.play(MAIN_IDLE, BLEND)


# Waits for the tree to finish falling, then pops a log pile in its place
func _spawn_log_pile(pos: Vector3) -> void:
	await get_tree().create_timer(forest.fall_duration).timeout
	var pile := LOG_PILE.instantiate() as Node3D
	get_tree().current_scene.add_child(pile)
	pile.global_position = pos
	pile.rotation.y = randf() * TAU
	pile.scale = Vector3.ONE * 0.01

	var tw := create_tween()
	tw.tween_property(pile, "scale", Vector3.ONE * log_pile_scale, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# Reads the keys and returns the ground direction, relative to the camera
# Remapped keys: W does the old D, S the old A, A the old W, D the old S
func _get_move_direction() -> Vector3:
	var input := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		input.x += 1.0
	if Input.is_physical_key_pressed(KEY_S):
		input.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D):
		input.y += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		input.y -= 1.0

	if input == Vector2.ZERO:
		return Vector3.ZERO

	var yaw := 0.0
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		yaw = cam.global_rotation.y

	# Rotate the direction: camera angle + chosen offset (move_angle_offset)
	var angle := yaw + deg_to_rad(move_angle_offset)
	return Vector3(input.x, 0.0, input.y).normalized().rotated(Vector3.UP, angle)


# Movement + turning toward the direction + walk or run animation
func _move(dir: Vector3, delta: float) -> void:
	timer = 0.0
	playing_extra = false

	var speed := walk_speed
	var move_anim := WALK
	if is_running:
		speed = walk_speed * run_multiplier
		move_anim = RUN

	global_position += dir * speed * delta
	rotation.y = lerp_angle(rotation.y, atan2(dir.x, dir.z), turn_speed * delta)

	if anim.current_animation != move_anim:
		anim.play(move_anim, BLEND)


# When standing still: main idle, then an extra idle after WAIT_TIME
func _idle(delta: float) -> void:
	if playing_extra:
		return

	if anim.current_animation != MAIN_IDLE:
		anim.play(MAIN_IDLE, BLEND)

	timer += delta
	if timer >= WAIT_TIME:
		timer = 0.0
		playing_extra = true
		anim.play(EXTRA_IDLES.pick_random(), BLEND)


func _on_animation_finished(_anim_name: StringName) -> void:
	if busy:
		anim.play(CUT) # Keep chopping until the tree falls
		return
	if playing_extra:
		playing_extra = false
		anim.play(MAIN_IDLE, BLEND)
