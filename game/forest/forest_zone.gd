@tool
extends Path3D
class_name ForestZone

@export var density := 6.0:
	set(v):
		density = v
		_changed()
@export var choppable := true:
	set(v):
		choppable = v
		_changed()
@export var wet := false:
	set(v):
		wet = v
		_changed()
@export var exclude := false:
	set(v):
		exclude = v
		_changed()


func _ready() -> void:
	if Engine.is_editor_hint() and not curve_changed.is_connected(_changed):
		curve_changed.connect(_changed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_changed()


func _enter_tree() -> void:
	set_notify_transform(Engine.is_editor_hint())


func get_polygon() -> PackedVector2Array:
	var poly := PackedVector2Array()
	if curve == null:
		return poly
	for i in curve.point_count:
		var p := to_global(curve.get_point_position(i))
		poly.append(Vector2(p.x, p.z))
	if poly.size() >= 2 and poly[0].distance_to(poly[poly.size() - 1]) < 0.001:
		poly.remove_at(poly.size() - 1)
	return poly


func contains(p: Vector2) -> bool:
	var poly := get_polygon()
	return poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, poly)


func get_area() -> float:
	var poly := get_polygon()
	var a := 0.0
	for i in poly.size():
		var j := (i + 1) % poly.size()
		a += poly[i].x * poly[j].y - poly[j].x * poly[i].y
	return absf(a) / 2.0


func _changed() -> void:
	if Engine.is_editor_hint() and is_inside_tree():
		var f := get_parent()
		if f and f.has_method("queue_regenerate"):
			f.queue_regenerate()
