extends Node3D

# Anime la locomotive à partir de son propre mouvement :
# roues et bielles qui tournent, fumée par la cheminée, bouffée de vapeur à l'arrêt.
# Aucun lien avec le script du train : il suffit que la locomotive se déplace.

@export var reverse_wheels := false # Cocher si les roues tournent à l'envers
@export var smoke_amount := 1.0 # Quantité de fumée
@export var steam_on_stop := true # Bouffée de vapeur quand le train s'arrête
@export var body_bob := 1.0 # Petit mouvement de la caisse en roulant (0 = aucun)

# Positions dans le modèle (mêmes unités que Locomotive_Animated.glb)
const WHEELS := {
	"Wheel_D1": 0.148, "Wheel_D2": 0.148, "Wheel_D3": 0.148,
	"Wheel_P1": 0.071, "Wheel_P2": 0.071, "Wheel_T1": 0.071, "Wheel_T2": 0.071,
}
const CRANK_CENTER := Vector2(-0.2450, -0.2023) # Centre de la première grande roue
const CRANK_PIN := Vector2(-0.2450, -0.2243) # Maneton (où se fixe la bielle)
const CROSS_PIN := Vector2(-0.4600, -0.1500) # Tête de piston (glisse à l'horizontale)
const CHIMNEY := Vector3(-0.54, 0.33, 0.0)
const CYLINDERS := [Vector3(-0.50, -0.15, 0.17), Vector3(-0.50, -0.15, -0.17)]

var _parts := {}
var _angle := 0.0 # Angle des grandes roues
var _small := {} # Angle de chaque petite roue
var _last_pos := Vector3.ZERO
var _speed := 0.0 # Vitesse lissée (unités du modèle par seconde)
var _was_moving := false
var _smoke: CPUParticles3D
var _steam: Array[CPUParticles3D] = []
var _body_rest := Vector3.ZERO
var _rod_len := 0.0
var _model: Node3D # Le modèle (peut être tourné ou agrandi dans la scène)


func _ready() -> void:
	for n in ["Body", "CouplingRod", "MainRod", "Crosshead"] + WHEELS.keys():
		_parts[n] = find_child(n, true, false) as Node3D
	for n in WHEELS:
		_small[n] = 0.0
	if _parts["Body"]:
		_body_rest = _parts["Body"].position
	_rod_len = CROSS_PIN.distance_to(CRANK_PIN)
	_model = _parts["Body"].get_parent() as Node3D if _parts["Body"] else self
	_last_pos = _model.global_position
	_make_particles()


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	# Distance parcourue vers l'avant (l'avant du modèle est vers -X)
	var scale_w := _model.global_basis.x.length()
	var forward := -_model.global_basis.x.normalized()
	var moved := (_model.global_position - _last_pos).dot(forward) / maxf(scale_w, 0.0001)
	_last_pos = _model.global_position
	if reverse_wheels:
		moved = -moved
	_speed = lerpf(_speed, moved / delta, clampf(8.0 * delta, 0.0, 1.0))

	# Roues
	for n in WHEELS:
		var w: Node3D = _parts[n]
		if w == null:
			continue
		_small[n] += moved / WHEELS[n]
		w.rotation.z = _small[n]
	_angle = _small["Wheel_D1"]
	_update_rods()

	# Petit mouvement de la caisse, au rythme des coups de piston (4 par tour)
	var speed_abs := absf(_speed)
	var body: Node3D = _parts["Body"]
	if body:
		var k := clampf(speed_abs / 0.5, 0.0, 1.0) * body_bob
		body.position = _body_rest + Vector3(0, sin(_angle * 4.0) * 0.0015 * k, 0)

	# Fumée : plus on roule vite, plus il y en a
	if _smoke:
		_smoke.emitting = smoke_amount > 0.0
		_smoke.initial_velocity_min = 0.25 + speed_abs * 0.3
		_smoke.initial_velocity_max = 0.40 + speed_abs * 0.5

	# Vapeur quand le train s'arrête
	var moving := speed_abs > 0.05
	if _was_moving and not moving and steam_on_stop:
		for s in _steam:
			s.restart()
			s.emitting = true
	_was_moving = moving


func _update_rods() -> void:
	var off0 := CRANK_PIN - CRANK_CENTER
	var pin := CRANK_CENTER + off0.rotated(_angle)
	# Accouplement : translation circulaire (reste horizontal)
	var cr: Node3D = _parts["CouplingRod"]
	if cr:
		var d := pin - CRANK_PIN
		cr.position = Vector3(d.x, d.y, 0)
	# Tête de piston : glisse à l'horizontale
	var dy := pin.y - CROSS_PIN.y
	var cross := Vector2(pin.x - sqrt(maxf(_rod_len * _rod_len - dy * dy, 0.0)), CROSS_PIN.y)
	var ch: Node3D = _parts["Crosshead"]
	if ch:
		ch.position = Vector3(cross.x - CROSS_PIN.x, 0, 0)
	# Bielle motrice : de la tête de piston au maneton
	var mr: Node3D = _parts["MainRod"]
	if mr:
		mr.position = Vector3(cross.x, cross.y, 0)
		mr.rotation.z = (pin - cross).angle() - (CRANK_PIN - CROSS_PIN).angle()


func _make_particles() -> void:
	var model := find_child("Body", true, false) as Node3D
	var host: Node3D = model.get_parent() if model else self
	_smoke = _puffs(host, CHIMNEY, Color(0.3, 0.3, 0.3, 0.45), 60, 2.4, 0.04, 0.2)
	_smoke.direction = Vector3(0.15, 1, 0)
	_smoke.spread = 12.0
	_smoke.emitting = true
	for c in CYLINDERS:
		var s := _puffs(host, c, Color(0.95, 0.95, 0.95, 0.8), 30, 1.2, 0.03, 0.14)
		s.one_shot = true
		s.explosiveness = 0.7
		s.direction = Vector3(0, 0.3, signf(c.z))
		s.spread = 35.0
		s.initial_velocity_min = 0.4
		s.initial_velocity_max = 0.8
		s.emitting = false
		_steam.append(s)


# Nuage de bouffées : sphères qui grossissent et s'effacent
func _puffs(host: Node3D, at: Vector3, color: Color, amount: int, life: float, size0: float, size1: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.position = at
	p.amount = amount
	p.lifetime = life
	p.local_coords = false
	p.gravity = Vector3(0, 0.05, 0)
	p.damping_min = 0.3
	p.damping_max = 0.6
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 8
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color.WHITE
	mesh.material = mat
	p.mesh = mesh
	var world_scale := host.global_basis.x.length()
	p.scale_amount_min = size0 * 2.0 * world_scale
	p.scale_amount_max = size0 * 2.6 * world_scale
	var curve := Curve.new()
	curve.add_point(Vector2(0, size0 / size1))
	curve.add_point(Vector2(1, 1))
	p.scale_amount_curve = curve
	p.scale_amount_max = size1 * 2.0 * world_scale
	p.scale_amount_min = size1 * 1.4 * world_scale
	var grad := Gradient.new()
	grad.set_color(0, color)
	grad.set_color(1, Color(color.r, color.g, color.b, 0.0))
	p.color_ramp = grad
	host.add_child(p)
	return p
