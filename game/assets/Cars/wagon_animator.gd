extends Node3D

# Fait tourner les roues du wagon (nœuds « Wheel_* ») selon son propre déplacement.
# À mettre sur le nœud qui contient Passenger_Wagon.glb.

@export var wheel_radius := 0.066 # Rayon des roues dans le modèle
@export var reverse_wheels := false # Cocher si les roues tournent à l'envers

var _wheels: Array[Node3D] = []
var _model: Node3D
var _last := Vector3.ZERO
var _angle := 0.0


func _ready() -> void:
	for n in find_children("Wheel_*", "Node3D", true, false):
		_wheels.append(n)
	_model = _wheels[0].get_parent() as Node3D if not _wheels.is_empty() else self
	_last = _model.global_position


func _process(_delta: float) -> void:
	var s := _model.global_basis.x.length()
	var forward := -_model.global_basis.x.normalized() # l'avant du modèle est vers -X
	var moved := (_model.global_position - _last).dot(forward) / maxf(s, 0.0001)
	_last = _model.global_position
	if reverse_wheels:
		moved = -moved
	_angle += moved / wheel_radius
	for w in _wheels:
		w.rotation.z = _angle
