extends PathFollow3D

# Flèche droite = avancer, flèche gauche = reculer.
# Le train entier (locomotive + wagons) occupe UN SEUL chemin sur la voie :
#   - en marche avant, c'est la LOCOMOTIVE qui lit les aiguillages ;
#   - en marche arrière, c'est le DERNIER WAGON qui lit les aiguillages ;
#   - les autres véhicules glissent simplement sur ce chemin.
# Ainsi, aucun wagon ne peut partir sur une autre voie que la locomotive.
# La locomotive (premier enfant) garde toujours la même hauteur et la même taille.

@export var network: RailNetwork # Le nœud RailNetwork
@export var start_progress := 5.0
@export var acceleration := 0.4
@export var braking := 1.0
@export var max_speed := 1.0
@export var stop_margin := 0.3 # Distance d'arrêt avant un butoir (devant ou derrière)
@export var look_ahead := 10.0 # Distance de voie regardée pour le freinage
@export var step := 0.05 # Espacement des points du chemin (unités du monde)
@export var smoothing := 0.4 # Lissage de la rotation de la loco (distance parcourue). 0 = aucun lissage
@export var auto_start := true
@export var rear_bogie := 0.7 # Bogie arrière de la locomotive (0..1 de sa longueur arrière) : la loco pivote comme un wagon

var speed := 0.0 # + = vers l'avant du train, - = en arrière
var facing := 1 # +1 si l'avant du train regarde vers la fin du tronçon actuel
var auto_input := 0.0 # Pour piloter le train par code (-1..1), en plus du clavier
var _model: Node3D
var _rel := Transform3D.IDENTITY
var _height := 0.0
var _path: Array = [] # Chemin sous le train : [0] = bout arrière, [-1] = locomotive
var _needed := 0.5 # Longueur du train derrière le centre de la locomotive
var _yaw := 0.0
var _yaw_ready := false
var _last_pos := Vector3.ZERO
var _rear := 0.5 # Distance entre le point du train et l'arrière de la locomotive (tampons)


func _ready() -> void:
	loop = false
	rotation_mode = PathFollow3D.ROTATION_Y
	progress = start_progress
	if auto_start:
		auto_input = 1.0
	_height = global_position.y
	if get_child_count() > 0:
		_model = get_child(0) as Node3D
		_rel = _frame().affine_inverse() * _model.global_transform
		_rear = _rear_of(_model) # mesuré avant top_level
		_model.top_level = true # la locomotive n'hérite plus de l'échelle / hauteur des tronçons
		_needed = _rear
		_place_model()
	if network == null:
		push_error("Train: assign the RailNetwork node to \"Network\".")
	else:
		_init_path.call_deferred() # après la construction du réseau


func _init_path() -> void:
	_path = [_entry(get_parent() as Path3D, progress, facing)]
	_grow_tail()


func _physics_process(delta: float) -> void:
	if network == null or _path.is_empty():
		return

	var keys := 0.0
	if Input.is_physical_key_pressed(KEY_RIGHT):
		keys += 1.0
	if Input.is_physical_key_pressed(KEY_LEFT):
		keys -= 1.0
	var dir := clampf(keys if keys != 0.0 else auto_input, -1.0, 1.0)

	# Vitesse voulue, limitée pour pouvoir encore s'arrêter avant un butoir
	var target := dir * max_speed
	target = clampf(target, -sqrt(2.0 * braking * _free_behind()), sqrt(2.0 * braking * _free_ahead()))

	var rate := braking
	if absf(target) > absf(speed) and target * speed >= 0.0:
		rate = acceleration
	speed = move_toward(speed, target, rate * delta)

	if absf(speed) > 0.00001:
		var d := absf(speed) * delta
		var moved := _move_forward(d) if speed > 0.0 else _move_backward(d)
		if moved < d - 0.0001:
			speed = 0.0 # butoir atteint
		_apply_head()
	_place_model()


# ---------------------------------------------------------------------------
# Chemin sous le train
# ---------------------------------------------------------------------------

# Un point du chemin : tronçon, position, sens « vers l'avant du train », position monde
func _entry(sec: Path3D, p: float, fd: int) -> Dictionary:
	return {"s": sec, "p": p, "fd": fd, "pos": sec.to_global(sec.curve.sample_baked(p))}


func _total() -> float:
	var t := 0.0
	for i in range(1, _path.size()):
		t += _path[i].pos.distance_to(_path[i - 1].pos)
	return t


# Rallonge l'arrière du chemin (en lisant les aiguillages derrière) jusqu'à la longueur du train
func _grow_tail() -> void:
	var total := _total()
	var guard := 0
	while total < _needed and guard < 5000:
		guard += 1
		var t: Dictionary = _path[0]
		var r := network.walk(t.s, t.p, -t.fd, step)
		if r.traveled < 0.0001:
			return # butoir derrière
		var e := _entry(r.section, r.progress, -r.dir)
		total += e.pos.distance_to(t.pos)
		_path.push_front(e)


# Marche avant : la locomotive lit les aiguillages, l'arrière du chemin se raccourcit
func _move_forward(d: float) -> float:
	var moved := 0.0
	while moved < d - 0.000001:
		var part := minf(d - moved, step * 0.5)
		var h: Dictionary = _path[-1]
		var r := network.walk(h.s, h.p, h.fd, part)
		moved += r.traveled
		var e := _entry(r.section, r.progress, r.dir)
		if _path.size() >= 2 and _path[-2].pos.distance_to(h.pos) < step:
			_path[-1] = e
		else:
			_path.append(e)
		if r.blocked:
			break
	# oublier ce qui est derrière le dernier wagon
	var total := _total()
	while _path.size() > 2:
		var seg: float = _path[0].pos.distance_to(_path[1].pos)
		if total - seg < _needed:
			break
		total -= seg
		_path.pop_front()
	return moved


# Marche arrière : le bout arrière lit les aiguillages, l'avant du chemin se raccourcit
func _move_backward(d: float) -> float:
	var moved := 0.0
	while moved < d - 0.000001:
		var part := minf(d - moved, step * 0.5)
		var t: Dictionary = _path[0]
		var r := network.walk(t.s, t.p, -t.fd, part)
		moved += r.traveled
		var e := _entry(r.section, r.progress, -r.dir)
		if _path.size() >= 2 and _path[1].pos.distance_to(t.pos) < step:
			_path[0] = e
		else:
			_path.push_front(e)
		if r.blocked:
			break
	_trim_head(moved)
	return moved


# Recule la locomotive de « amount » sur le chemin déjà parcouru (sans lire les aiguillages)
func _trim_head(amount: float) -> void:
	var left := amount
	while left > 0.000001 and _path.size() >= 2:
		var a: Dictionary = _path[-1]
		var b: Dictionary = _path[-2]
		var seg: float = a.pos.distance_to(b.pos)
		if seg <= left + 0.000001:
			_path.pop_back()
			left -= seg
		else:
			if a.s == b.s:
				_path[-1] = _entry(a.s, lerpf(a.p, b.p, left / seg), a.fd)
			else:
				_path.pop_back() # passage d'un tronçon à l'autre : on se cale sur le point d'avant
			left = 0.0


# Place le PathFollow3D (la locomotive) sur le bout avant du chemin
func _apply_head() -> void:
	var h: Dictionary = _path[-1]
	if h.s != get_parent():
		reparent(h.s, false)
	progress = h.p
	facing = h.fd


# Voie libre devant la locomotive / derrière le dernier wagon
func _free_ahead() -> float:
	var h: Dictionary = _path[-1]
	var r := network.walk(h.s, h.p, h.fd, look_ahead)
	return maxf(r.traveled - (stop_margin if r.blocked else 0.0), 0.0)


func _free_behind() -> float:
	var t: Dictionary = _path[0]
	var r := network.walk(t.s, t.p, -t.fd, look_ahead)
	var short := maxf(_needed - _total(), 0.0) # chemin pas encore assez long (butoir tout près)
	return maxf(r.traveled - short - (stop_margin if r.blocked else 0.0), 0.0)


# ---------------------------------------------------------------------------
# Pour les wagons et le réseau
# ---------------------------------------------------------------------------

# Un wagon dit jusqu'où le train s'étend derrière la locomotive
func require_length(dist: float) -> void:
	if dist > _needed:
		_needed = dist
		if not _path.is_empty():
			_grow_tail()


# Point de la voie à « dist » (unités du monde) derrière la locomotive
func point_behind(dist: float) -> Vector3:
	if _path.is_empty():
		return global_position
	var left := dist
	for i in range(_path.size() - 1, 0, -1):
		var a: Vector3 = _path[i].pos
		var b: Vector3 = _path[i - 1].pos
		var seg := a.distance_to(b)
		if seg >= left:
			return a.lerp(b, left / maxf(seg, 0.00001))
		left -= seg
	return _path[0].pos


# Le train est-il posé sur ce point de la voie ? (pour bloquer un aiguillage occupé)
func is_on(section: Path3D, at: float, radius: float) -> bool:
	var k := network._scale_of(section)
	for e in _path:
		if e.s == section and absf(e.p - at) * k < radius:
			return true
	return false


# D'où chercher l'aiguillage à changer : [tronçon, position, sens]
func switch_origins() -> Array:
	if _path.is_empty():
		return []
	var h: Dictionary = _path[-1]
	var t: Dictionary = _path[0]
	var fwd := [h.s, h.p, h.fd]
	var back := [t.s, t.p, -t.fd]
	if speed > 0.001:
		return [fwd]
	if speed < -0.001:
		return [back]
	return [fwd, back]


func get_model() -> Node3D:
	return _model


# ---------------------------------------------------------------------------
# Affichage de la locomotive
# ---------------------------------------------------------------------------

func _frame() -> Transform3D:
	var fwd := -global_basis.z
	var yaw := atan2(-fwd.x, -fwd.z)
	return Transform3D(Basis(Vector3.UP, yaw), Vector3(global_position.x, _height, global_position.z))


func _place_model() -> void:
	if _model == null:
		return
	var flip := Transform3D.IDENTITY if facing > 0 else Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)
	var frame := _frame() * flip
	# Orientation comme un wagon : de l'arrière de la loco vers l'avant, le long du chemin
	if not _path.is_empty():
		var back := point_behind(_rear * rear_bogie)
		var fwd := global_position - back
		fwd.y = 0.0
		if fwd.length() > 0.01:
			var target_yaw := atan2(-fwd.x, -fwd.z)
			var step_len := Vector2(global_position.x - _last_pos.x, global_position.z - _last_pos.z).length()
			if not _yaw_ready or smoothing <= 0.0:
				_yaw = target_yaw
				_yaw_ready = true
			else:
				_yaw = lerp_angle(_yaw, target_yaw, 1.0 - exp(-step_len / smoothing))
			frame = Transform3D(Basis(Vector3.UP, _yaw), frame.origin)
	_last_pos = global_position
	_model.global_transform = frame * _rel


# Arrière de la locomotive mesuré dans SON repère (pas dans celui du monde,
# sinon une loco posée en biais paraît plus longue qu'elle ne l'est)
func _rear_of(node: Node3D) -> float:
	var inv := _frame().affine_inverse()
	var rear := 0.0
	var found := false
	var meshes: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for mi in meshes:
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		rear = maxf(rear, b.end.z) if found else b.end.z
		found = true
	return maxf(rear, 0.1) if found else 0.5


# Pour les wagons : distance entre le point du train et les tampons arrière de la loco
func get_rear_length() -> float:
	return _rear
