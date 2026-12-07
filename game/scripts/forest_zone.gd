@tool
extends Path3D
class_name ForestZone

# Une zone de forêt : dessinez son contour avec les points de la courbe (vue de dessus, comme une route).
# Le contour se ferme tout seul entre le dernier et le premier point.
# Mettez ce nœud comme enfant du nœud Forest.

@export var density := 6.0 # Nombre d'arbres pour 10 x 10 cases
@export var choppable := true # false = arbres de décor (bord de carte), impossible à couper
@export var wet := false # Arbres mouillés : plus longs à couper
@export var exclude := false # true = zone SANS arbres (gare, route, place du village...)


func _ready() -> void:
	if curve == null:
		curve = Curve3D.new()
	if Engine.is_editor_hint() and not curve.changed.is_connected(_on_changed):
		curve.changed.connect(_on_changed)


func _on_changed() -> void:
	var forest := get_parent()
	if forest != null and forest.has_method("request_generate"):
		forest.request_generate()


# Contour de la zone en 2D (x, z du monde)
func polygon() -> PackedVector2Array:
	var out := PackedVector2Array()
	if curve == null:
		return out
	for i in curve.point_count:
		var p := to_global(curve.get_point_position(i))
		out.append(Vector2(p.x, p.z))
	return out


# Surface en cases (unités du monde au carré)
func area() -> float:
	var poly := polygon()
	var s := 0.0
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		s += a.x * b.y - b.x * a.y
	return absf(s) * 0.5
