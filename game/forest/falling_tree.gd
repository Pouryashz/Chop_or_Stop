extends Node3D
class_name FallingTree

var fall_dir := Vector3.RIGHT
var duration := 1.4
var lie_time := 1.5


func _ready() -> void:
	var dir := Vector3(fall_dir.x, 0, fall_dir.z).normalized()
	if dir == Vector3.ZERO:
		dir = Vector3.RIGHT
	var axis := Vector3.UP.cross(dir).normalized()
	var start := global_basis
	var down := deg_to_rad(86.0)
	var turn := func(a: float) -> void: global_basis = Basis(axis, a) * start

	var tw := create_tween()
	tw.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	tw.tween_method(turn, 0.0, down, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_method(turn, down, down - 0.1, 0.12).set_ease(Tween.EASE_OUT)
	tw.tween_method(turn, down - 0.1, down, 0.15).set_ease(Tween.EASE_IN)
	tw.tween_interval(lie_time)
	tw.tween_property(self, "scale", scale * 0.01, 0.6).set_ease(Tween.EASE_IN)
	tw.tween_callback(queue_free)
