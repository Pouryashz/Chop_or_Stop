extends PathFollow3D

# Flèche droite = avancer, flèche gauche = reculer.
# Le train suit le réseau (RailNetwork) et freine tout seul avant les butoirs.

@export var network: RailNetwork # Le nœud RailNetwork
@export var start_progress := 5.0
@export var acceleration := 0.4
@export var brake := 1.0
@export var max_speed := 1.0
@export var stop_margin := 0.3 # Distance d'arrêt avant un butoir
@export var look_ahead := 10.0 # Distance de voie regardée pour le freinage

var speed := 0.0 # + = vers l'avant du train, - = en arrière
var facing := 1 # +1 si l'avant du train regarde vers la fin du tronçon actuel
var _model: Node3D
var _model_yaw := 0.0


func _ready() -> void:
	loop = false
	rotation_mode = PathFollow3D.ROTATION_Y
	progress = start_progress
	if get_child_count() > 0:
		_model = get_child(0) as Node3D
		_model_yaw = _model.rotation.y
	if network == null:
		push_error("Train : assignez le nœud RailNetwork dans « Network ».")


func _physics_process(delta: float) -> void:
	if network == null:
		return
	var section := get_parent() as Path3D

	var dir_input := 0.0
	if Input.is_physical_key_pressed(KEY_RIGHT):
		dir_input += 1.0
	if Input.is_physical_key_pressed(KEY_LEFT):
		dir_input -= 1.0

	# Vitesse voulue, limitée pour pouvoir encore s'arrêter avant un butoir
	var target := dir_input * max_speed
	target = clampf(target, -sqrt(2.0 * brake * _free(section, -facing)), sqrt(2.0 * brake * _free(section, facing)))

	var rate := brake
	if absf(target) > absf(speed) and target * speed >= 0.0:
		rate = acceleration
	speed = move_toward(speed, target, rate * delta)
	if absf(speed) < 0.00001:
		return

	var sgn := int(signf(speed))
	var r := network.walk(section, progress, sgn * facing, absf(speed) * delta)
	if r.section != section:
		reparent(r.section, false)
	progress = r.progress
	facing = r.dir * sgn
	if r.blocked:
		speed = 0.0
	if _model:
		_model.rotation.y = _model_yaw + (0.0 if facing > 0 else PI)


# Voie libre devant (sens d) en suivant les aiguillages actuels
func _free(section: Path3D, d: int) -> float:
	var r := network.walk(section, progress, d, look_ahead)
	return maxf(r.traveled - (stop_margin if r.blocked else 0.0), 0.0)
