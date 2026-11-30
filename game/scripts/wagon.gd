extends Node3D

# Wagon tiré par le train : se place sur le chemin du train, derrière la locomotive (ou un autre wagon).
# Il ne lit jamais les aiguillages lui-même : il suit exactement le chemin du train.
# et fait tourner ses roues (nœuds « Wheel_* »).
# À mettre sur un Node3D qui contient Passenger_Wagon.glb (comme LocomotiveAnimated contient son modèle).
# Le placer n'importe où dans la scène : il se met tout seul derrière le train.

@export var train: PathFollow3D # Le nœud Train (avec train.gd)
@export var ahead: Node3D # Ce qui est devant ce wagon : le Train, ou un autre wagon
@export var gap := 0.08 # Espace entre les tampons (unités du monde)
@export var length_override := 0.0 # Longueur du wagon (0 = calculée automatiquement)
@export var ahead_length_override := 0.0 # Longueur de ce qui est devant (0 = automatique)
@export var bogie_spacing := 1.0 # Distance entre les deux bogies, dans le modèle
@export var wheel_radius := 0.066 # Rayon des roues, dans le modèle
@export var smoothing := 0.4 # Lissage de la rotation (distance parcourue, unités du monde). 0 = aucun lissage
@export var reverse_wheels := false # Cocher si les roues tournent à l'envers

var distance := 0.0 # Distance (centre à centre) derrière la locomotive
var length := 0.0 # Longueur du wagon dans le monde
var _wheels: Array[Node3D] = []
var _angle := 0.0
var _last := Vector3.ZERO
var _model_scale := 1.0
var _registered := false
var _yaw := 0.0
var _yaw_ready := false


func _ready() -> void:
	process_physics_priority = 10 # après le train
	top_level = true
	for n in find_children("Wheel_*", "Node3D", true, false):
		_wheels.append(n)
	_compute_distance.call_deferred()


func _compute_distance() -> void:
	if train == null:
		push_error("Wagon : assignez le Train.")
		return
	var loco: Node3D = train.get_model()
	if loco:
		_model_scale = loco.global_basis.get_scale().x # même échelle que la locomotive
		global_basis = Basis().scaled(Vector3.ONE * _model_scale)
	length = length_override if length_override > 0.0 else _length_of(self)
	if ahead == null or ahead == train:
		var rear: float = ahead_length_override / 2.0 if ahead_length_override > 0.0 else float(train.get_rear_length())
		distance = rear + gap + length / 2.0
	else:
		distance = float(ahead.get("distance")) + float(ahead.get("length")) / 2.0 + gap + length / 2.0
	_last = global_position
	print("%s : longueur %.2f, distance derrière la locomotive %.2f" % [name, length, distance])


# Longueur (axe le plus long à l'horizontale) de tous les meshes sous ce nœud
func _length_of(node: Node3D) -> float:
	var box := AABB()
	var first := true
	var meshes: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for mi in meshes:
		var b: AABB = mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return maxf(box.size.x, box.size.z)


func _physics_process(_delta: float) -> void:
	if train == null or distance <= 0.0:
		return
	if not _registered:
		# le train doit couvrir la voie jusqu'à l'arrière de ce wagon
		train.require_length(distance + length / 2.0)
		_registered = true
	var half := bogie_spacing * _model_scale / 2.0
	var front: Vector3 = train.point_behind(distance - half)
	var rear: Vector3 = train.point_behind(distance + half)
	var heading: Vector3 = front - rear
	heading.y = 0.0
	if heading.length() < 0.0001:
		return
	heading = heading.normalized()
	var loco: Node3D = train.get_model()
	var y: float = loco.global_position.y if loco else global_position.y
	# même repère que la locomotive : l'avant du nœud est vers -Z
	var center: Vector3 = (front + rear) / 2.0
	# Rotation lissée : elle suit la voie, mais sans à-coups dans les virages serrés
	var target_yaw := atan2(-heading.x, -heading.z)
	var step_len := Vector2(center.x - global_position.x, center.z - global_position.z).length()
	if not _yaw_ready or smoothing <= 0.0:
		_yaw = target_yaw
		_yaw_ready = true
	else:
		_yaw = lerp_angle(_yaw, target_yaw, 1.0 - exp(-step_len / smoothing))
	var basis := Basis(Vector3.UP, _yaw).scaled(Vector3.ONE * _model_scale)
	global_transform = Transform3D(basis, Vector3(center.x, y, center.z))

	# roues
	var wheel_scale := 1.0
	if not _wheels.is_empty():
		wheel_scale = (_wheels[0].get_parent() as Node3D).global_basis.get_scale().x
	var moved: float = (global_position - _last).dot(heading) / maxf(wheel_scale, 0.0001)
	_last = global_position
	if reverse_wheels:
		moved = -moved
	_angle += moved / wheel_radius
	for w in _wheels:
		w.rotation.z = _angle
