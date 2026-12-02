@tool
extends Node3D
class_name TownProp

# Décor de la ville construit en code : château d'eau, pile de bois, clôture, route.
# Réglable dans l'inspecteur, mis à jour tout de suite dans l'éditeur.
# L'avant regarde vers +Z, l'origine est au sol.

enum Kind { WATER_TOWER, WOODPILE, FENCE, ROAD }

@export var kind := Kind.WOODPILE
@export var length := 1.0 # Pile de bois / clôture / route : longueur (le long de X)
@export var size := 1.0 # Château d'eau : taille. Pile de bois : nombre de rangées. Route : largeur
@export var shed := true # Pile de bois : petit abri au-dessus
@export var variation := 1 # Variation (bûches, poteaux)

static var _materials := {}
var _root: Node3D
var _signature := ""


func _ready() -> void:
	_rebuild()
	set_process(Engine.is_editor_hint())


func _process(_delta: float) -> void:
	if str([kind, length, size, shed, variation]) != _signature:
		_rebuild()


func _rebuild() -> void:
	_signature = str([kind, length, size, shed, variation])
	if _root:
		_root.free()
	_root = Node3D.new()
	_root.name = "_Generated"
	add_child(_root, false, Node.INTERNAL_MODE_FRONT)
	match kind:
		Kind.WATER_TOWER: _water_tower()
		Kind.WOODPILE: _woodpile()
		Kind.FENCE: _fence()
		Kind.ROAD: _road()


# Château d'eau : réservoir sur pieds, bec verseur tourné vers la voie (+Z)
func _water_tower() -> void:
	var s := size
	var wood := _mat(0.5)
	var dark := _mat(0.2)
	var leg_h := 0.75 * s
	var r := 0.27 * s
	var feet := []
	var heads := []
	for a in 4:
		var ang := PI / 4.0 + float(a) * PI / 2.0
		feet.append(Vector3(cos(ang), 0, sin(ang)) * r * 1.1)
		heads.append(Vector3(cos(ang), 0, sin(ang)) * r * 0.8 + Vector3(0, leg_h, 0))
	for a in 4:
		_beam(feet[a], heads[a], 0.035 * s, dark)
	# entretoises entre les pieds
	for t in [0.3, 0.7]:
		for a in 4:
			var b := (a + 1) % 4
			_beam(feet[a].lerp(heads[a], t), feet[b].lerp(heads[b], t), 0.02 * s, dark)
	# réservoir
	var tank := CylinderMesh.new()
	tank.top_radius = r
	tank.bottom_radius = r
	tank.height = 0.42 * s
	tank.radial_segments = 20
	_mesh(tank, Vector3(0, leg_h + tank.height / 2.0, 0), wood)
	_box(Vector3(r * 2.3, 0.03 * s, r * 2.3), Vector3(0, leg_h, 0), dark) # plancher
	for y in [0.08, 0.21, 0.34]:
		var band := CylinderMesh.new()
		band.top_radius = r + 0.006
		band.bottom_radius = r + 0.006
		band.height = 0.018 * s
		band.radial_segments = 20
		_mesh(band, Vector3(0, leg_h + y * s, 0), dark)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.02 * s
	cone.bottom_radius = r + 0.03
	cone.height = 0.16 * s
	cone.radial_segments = 20
	_mesh(cone, Vector3(0, leg_h + 0.42 * s + 0.08 * s, 0), _mat(0.25))
	# bec verseur
	var spout := _box(Vector3(0.05 * s, 0.05 * s, 0.4 * s), Vector3(0, leg_h + 0.12 * s, r + 0.16 * s), dark)
	spout.rotation.x = 0.5
	# échelle
	for sx in [-1.0, 1.0]:
		_box(Vector3(0.012, leg_h + 0.4 * s, 0.012), Vector3(-r - 0.03 + sx * 0.04, (leg_h + 0.4 * s) / 2.0, 0), dark)
	for k in int((leg_h + 0.4 * s) / 0.06):
		_box(Vector3(0.08, 0.008, 0.008), Vector3(-r - 0.03, 0.04 + float(k) * 0.06, 0), dark)


# Pile de bûches vues par le bout (+Z), avec un abri optionnel
func _woodpile() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = variation
	var rows := maxi(int(size * 4.0), 1)
	var radius := 0.035
	var log_len := 0.36
	var per_row := maxi(int(length / (radius * 2.0)), 1)
	var bark := [_mat(0.3), _mat(0.36), _mat(0.42)]
	var ends := [_mat(0.7), _mat(0.78), _mat(0.85)]
	for row in rows:
		var n := per_row - (row % 2)
		var x0 := -float(n - 1) * radius
		for i in n:
			var cyl := CylinderMesh.new()
			var rr := radius * rng.randf_range(0.85, 1.05)
			cyl.top_radius = rr
			cyl.bottom_radius = rr
			cyl.height = log_len * rng.randf_range(0.92, 1.0)
			cyl.radial_segments = 8
			cyl.rings = 1
			var pos := Vector3(x0 + float(i) * radius * 2.0, radius + float(row) * radius * 1.75, rng.randf_range(-0.02, 0.02))
			_mesh(cyl, pos, bark[rng.randi() % 3], Vector3(PI / 2.0, 0, 0))
			# bout coupé, plus clair
			var cap := CylinderMesh.new()
			cap.top_radius = rr * 0.98
			cap.bottom_radius = rr * 0.98
			cap.height = 0.006
			cap.radial_segments = 8
			cap.rings = 1
			_mesh(cap, pos + Vector3(0, 0, cyl.height / 2.0), ends[rng.randi() % 3], Vector3(PI / 2.0, 0, 0))
	if shed:
		var h := float(rows) * radius * 1.75 + 0.14
		var dark := _mat(0.22)
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var ph := h + (0.04 if sz < 0 else 0.0)
				_box(Vector3(0.03, ph, 0.03), Vector3(sx * (length / 2.0 + 0.04), ph / 2.0, sz * (log_len / 2.0 + 0.04)), dark)
		_box(Vector3(length + 0.2, 0.025, log_len + 0.22), Vector3(0, h + 0.03, 0), _mat(0.3), Vector3(0.12, 0, 0))


# Clôture le long de X (poteaux + deux lisses)
func _fence() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = variation
	var wood := _mat(0.45)
	var n := maxi(int(length / 0.22), 1)
	for i in n + 1:
		var x := -length / 2.0 + float(i) * length / float(n)
		var h := 0.15 + rng.randf_range(-0.01, 0.01)
		_box(Vector3(0.022, h, 0.022), Vector3(x, h / 2.0, 0), wood, Vector3(0, 0, rng.randf_range(-0.04, 0.04)))
	for y in [0.06, 0.12]:
		_box(Vector3(length, 0.014, 0.012), Vector3(0, y, 0.014), wood)


# Route en terre battue le long de X (largeur = size)
func _road() -> void:
	_box(Vector3(length, 0.006, size), Vector3(0, 0.003, 0), _mat(0.68))
	for sz in [-1.0, 1.0]:
		_box(Vector3(length, 0.007, 0.03), Vector3(0, 0.0035, sz * size * 0.18), _mat(0.62)) # ornières


# ---------------------------------------------------------------------------

# Poutre carrée de a à b
func _beam(a: Vector3, b: Vector3, thick: float, mat: Material) -> void:
	var mi := _box(Vector3(thick, a.distance_to(b), thick), (a + b) / 2.0, mat)
	mi.quaternion = Quaternion(Vector3.UP, (b - a).normalized())


func _box(s: Vector3, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = s
	return _mesh(m, pos, mat, rot)


func _mesh(m: Mesh, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	_root.add_child(mi)
	return mi


static func _mat(tone: float) -> StandardMaterial3D:
	var key := snappedf(clampf(tone, 0.0, 1.0), 0.01)
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(key, key, key)
		m.roughness = 0.95
		_materials[key] = m
	return _materials[key]
