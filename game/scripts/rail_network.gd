extends Node
class_name RailNetwork

# Relie les tronçons de voie (Path3D) entre eux et gère les aiguillages.
# Les connexions sont trouvées toutes seules : il suffit que le bout d'un tronçon
# soit posé sur un autre tronçon (son début, sa fin, ou n'importe où au milieu).
#   Pavé num. +  = aiguillage sur « branche »
#   Pavé num. -  = aiguillage sur « tout droit »
# Un aiguillage sous le train est bloqué tant que le train n'est pas passé.

@export var sections: Array[Path3D] = [] # Tous les tronçons (Route 1, Route 2, Route 3, Link…)
@export var train: PathFollow3D # Le train (pour savoir quel aiguillage est devant lui)
@export var snap_distance := 0.2 # Distance max pour considérer deux bouts comme reliés
@export var switch_look_ahead := 30.0 # Distance max pour chercher le prochain aiguillage
@export var occupied_radius := 0.25 # Un aiguillage est bloqué si le train est à moins de cette distance

var _junctions := {} # tronçon -> liste de points de décision


func _ready() -> void:
	_build()


# ---------------------------------------------------------------------------
# Construction du réseau
# ---------------------------------------------------------------------------

func _build() -> void:
	_junctions.clear()
	var seen := {}
	for a in sections:
		for b in sections:
			if a == b or a.curve == null or b.curve == null:
				continue
			for end_at in [0.0, b.curve.get_baked_length()]:
				var p_world := b.to_global(b.curve.sample_baked(end_at))
				var s := a.curve.get_closest_offset(a.to_local(p_world))
				if a.to_global(a.curve.sample_baked(s)).distance_to(p_world) > snap_distance:
					continue
				var la := a.curve.get_baked_length()
				var a_start := s < 0.01
				var a_end := s > la - 0.01
				if (a_start and end_at == 0.0) or (a_end and end_at > 0.0):
					continue # deux tronçons qui partent (ou arrivent) du même point : pas reliés entre eux
				var into_dir := 1 if end_at == 0.0 else -1
				var t_into_b := _tangent(b, end_at) * float(into_dir)
				var dot := _tangent(a, s).dot(t_into_b)
				if absf(dot) < 0.7:
					continue # angle trop fort : pas une vraie connexion
				var need := 1 if dot > 0.0 else -1
				_add(seen, a, s, need, b, end_at, into_dir)
				_add(seen, b, end_at, -into_dir, a, s, -need)

	# Trier les choix de chaque point : 0 = le plus droit, 1 = branche
	for sec: Path3D in _junctions:
		for j in _junctions[sec]:
			var length: float = sec.curve.get_baked_length()
			var at: float = j.at
			if (j.dir > 0 and at < length - 0.01) or (j.dir < 0 and at > 0.01):
				j.options.append({"to": null, "dev": 0.0}) # rester sur le tronçon
			var heading: Vector3 = _tangent(sec, at) * float(j.dir)
			for o in j.options:
				if o.to != null:
					o.dev = 1.0 - heading.dot(_tangent(o.to, o.to_at) * float(o.to_dir))
			j.options.sort_custom(func(x, y): return x.dev < y.dev)
	_print_summary()


func _add(seen: Dictionary, from: Path3D, at: float, dir: int, to: Path3D, to_at: float, to_dir: int) -> void:
	var key := "%s|%.2f|%d|%s|%.2f" % [from.name, at, dir, to.name, to_at]
	if seen.has(key):
		return
	seen[key] = true
	if not _junctions.has(from):
		_junctions[from] = []
	for j in _junctions[from]:
		if j.dir == dir and absf(j.at - at) < 0.05:
			j.options.append({"to": to, "to_at": to_at, "to_dir": to_dir, "dev": 0.0})
			return
	_junctions[from].append({"section": from, "at": at, "dir": dir, "state": 0,
		"options": [{"to": to, "to_at": to_at, "to_dir": to_dir, "dev": 0.0}]})


func _tangent(path: Path3D, s: float) -> Vector3:
	var length := path.curve.get_baked_length()
	var a := path.to_global(path.curve.sample_baked(clampf(s - 0.02, 0.0, length)))
	var b := path.to_global(path.curve.sample_baked(clampf(s + 0.02, 0.0, length)))
	return (b - a).normalized()


func _print_summary() -> void:
	for sec: Path3D in _junctions:
		for j in _junctions[sec]:
			var names := []
			for o in j.options:
				names.append(sec.name + " (continuer)" if o.to == null else o.to.name)
			print("RailNetwork : %s à %.2f (sens %+d) -> %s" % [sec.name, j.at, j.dir, ", ".join(names)])


# ---------------------------------------------------------------------------
# Déplacement le long du réseau
# ---------------------------------------------------------------------------

# Avance de « dist » (en unités du monde) depuis (section, p) dans le sens dir (+1 / -1),
# en suivant les aiguillages. La vitesse reste la même sur tous les tronçons,
# même si leurs nœuds Path3D n'ont pas la même échelle.
# Renvoie { section, progress, dir, traveled, blocked } (blocked = butoir atteint).
func walk(section: Path3D, p: float, dir: int, dist: float) -> Dictionary:
	var traveled := 0.0
	for _i in 64:
		var length := section.curve.get_baked_length()
		var k := _scale_of(section)
		var target := p + float(dir) * (dist - traveled) / k
		var j = _next_decision(section, p, dir, target)
		if j == null:
			if target >= 0.0 and target <= length:
				return {"section": section, "progress": target, "dir": dir, "traveled": dist, "blocked": false}
			var end := length if dir > 0 else 0.0
			traveled += absf(end - p) * k
			return {"section": section, "progress": end, "dir": dir, "traveled": traveled, "blocked": true}
		traveled += absf(j.at - p) * k
		var opt = j.options[clampi(j.state, 0, j.options.size() - 1)]
		if opt.to == null:
			p = j.at
			continue
		section = opt.to
		p = opt.to_at
		dir = opt.to_dir
	return {"section": section, "progress": p, "dir": dir, "traveled": traveled, "blocked": true}


# Échelle du tronçon dans le monde (1 unité de la courbe = k unités du monde)
func _scale_of(section: Path3D) -> float:
	var sc := section.global_basis.get_scale()
	return maxf((sc.x + sc.y + sc.z) / 3.0, 0.0001)


func _next_decision(section: Path3D, p: float, dir: int, target: float):
	var best = null
	for j in _junctions.get(section, []):
		if j.dir != dir:
			continue
		var d: float = (j.at - p) * dir
		var reach: float = (target - p) * dir
		if d > 0.00001 and d <= reach and (best == null or d < (best.at - p) * dir):
			best = j
	return best


# Le prochain vrai aiguillage (au moins 2 choix) devant (section, p) dans le sens dir
func next_switch(section: Path3D, p: float, dir: int):
	for _i in 64:
		var j = _next_decision(section, p, dir, p + float(dir) * switch_look_ahead)
		if j == null:
			return null
		if j.options.size() >= 2:
			return j
		var opt = j.options[0]
		if opt.to == null:
			p = j.at
		else:
			section = opt.to
			p = opt.to_at
			dir = opt.to_dir
	return null


func set_switch(j: Dictionary, state: int) -> bool:
	if is_occupied(j):
		print("Aiguillage %s à %.2f occupé par le train : impossible de le changer" % [j.section.name, j.at])
		return false
	j.state = clampi(state, 0, j.options.size() - 1)
	var o = j.options[j.state]
	var where: String = j.section.name if o.to == null else o.to.name
	print("Aiguillage %s à %.2f : %s -> %s" % [j.section.name, j.at, "branche" if j.state == 1 else "tout droit", where])
	return true


# ---------------------------------------------------------------------------
# Clavier : pavé numérique + / -
# ---------------------------------------------------------------------------

func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo() or train == null:
		return
	if event.keycode != KEY_KP_ADD and event.keycode != KEY_KP_SUBTRACT:
		return
	# En marche avant : aiguillage devant la locomotive.
	# En marche arrière : aiguillage derrière le dernier wagon.
	# À l'arrêt : le plus proche des deux.
	var best = null
	var best_d := INF
	for o in train.switch_origins():
		var j = next_switch(o[0], o[1], o[2])
		if j == null:
			continue
		var dist := _distance_to(o[0], o[1], o[2], j)
		if dist < best_d:
			best_d = dist
			best = j
	if best == null:
		print("Aucun aiguillage devant ni derrière le train (vérifiez les lignes « RailNetwork : » au démarrage)")
		return
	set_switch(best, 1 if event.keycode == KEY_KP_ADD else 0)


# Le train est-il posé sur cet aiguillage ?
func is_occupied(j: Dictionary) -> bool:
	if train == null or not train.has_method("is_on"):
		return false
	if train.is_on(j.section, j.at, occupied_radius):
		return true
	for o in j.options:
		if o.to != null and train.is_on(o.to, o.to_at, occupied_radius):
			return true
	return false


# Distance (en suivant la voie) jusqu'à un point de décision
func _distance_to(section: Path3D, p: float, dir: int, target: Dictionary) -> float:
	var total := 0.0
	for _i in 64:
		var j = _next_decision(section, p, dir, p + float(dir) * switch_look_ahead)
		if j == null:
			return INF
		total += absf(j.at - p)
		if j == target:
			return total
		var opt = j.options[clampi(j.state, 0, j.options.size() - 1)]
		if opt.to == null:
			p = j.at
		else:
			section = opt.to
			p = opt.to_at
			dir = opt.to_dir
	return INF
