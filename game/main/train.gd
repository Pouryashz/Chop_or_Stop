extends PathFollow3D

# Flèche droite = avancer, flèche gauche = reculer.
# Le train suit le réseau (RailNetwork) et freine tout seul avant les butoirs.
# La locomotive (premier enfant) garde TOUJOURS la même hauteur et la même taille,
# quels que soient la hauteur, l'échelle ou la position des tronçons Path3D.

@export var network: RailNetwork # Le nœud RailNetwork
@export var start_progress := 5.0
@export var acceleration := 0.4
@export var braking := 1.0
@export var max_speed := 1.0
@export var stop_margin := 0.3 # Distance d'arrêt avant un butoir
@export var look_ahead := 10.0 # Distance de voie regardée pour le freinage

var speed := 0.0 # + = vers l'avant du train, - = en arrière
var facing := 1 # +1 si l'avant du train regarde vers la fin du tronçon actuel
var _model: Node3D
var _rel := Transform3D.IDENTITY # Position de la locomotive par rapport au train, au départ
var _height := 0.0 # Hauteur du train dans le monde, au départ


func _ready() -> void:
	loop = false
	rotation_mode = PathFollow3D.ROTATION_Y
	progress = start_progress
	_height = global_position.y
	if get_child_count() > 0:
		_model = get_child(0) as Node3D
		_rel = _frame().affine_inverse() * _model.global_transform
		_model.top_level = true # la locomotive n'hérite plus de l'échelle / hauteur des tronçons
		_place_model()
	if network == null:
		push_error("Train : assignez le nœud RailNetwork dans « Network ».")


func _physics_process(delta: float) -> void:
	if network == null:
		return
	var section := get_parent() as Path3D

	var dir := 0.0
	if Input.is_physical_key_pressed(KEY_RIGHT):
		dir += 1.0
	if Input.is_physical_key_pressed(KEY_LEFT):
		dir -= 1.0

	# Vitesse voulue, limitée pour pouvoir encore s'arrêter avant un butoir
	var target := dir * max_speed
	target = clampf(target, -sqrt(2.0 * braking * _free(section, -facing)), sqrt(2.0 * braking * _free(section, facing)))

	var rate := braking
	if absf(target) > absf(speed) and target * speed >= 0.0:
		rate = acceleration
	speed = move_toward(speed, target, rate * delta)

	if absf(speed) > 0.00001:
		var sgn := int(signf(speed))
		var r := network.walk(section, progress, sgn * facing, absf(speed) * delta)
		if r.section != section:
			reparent(r.section, false)
		progress = r.progress
		facing = r.dir * sgn
		if r.blocked:
			speed = 0.0
	_place_model()


# Repère du train : position sur la voie (x, z), hauteur fixe, tourné seulement autour de Y
func _frame() -> Transform3D:
	var fwd := -global_basis.z
	var yaw := atan2(-fwd.x, -fwd.z)
	return Transform3D(Basis(Vector3.UP, yaw), Vector3(global_position.x, _height, global_position.z))


func _place_model() -> void:
	if _model == null:
		return
	var flip := Transform3D.IDENTITY if facing > 0 else Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)
	_model.global_transform = _frame() * flip * _rel


# Voie libre devant (sens d) en suivant les aiguillages actuels
func _free(section: Path3D, d: int) -> float:
	var r := network.walk(section, progress, d, look_ahead)
	return maxf(r.traveled - (stop_margin if r.blocked else 0.0), 0.0)
