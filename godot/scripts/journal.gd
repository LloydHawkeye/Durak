## Journal du jeu, à joindre quand on signale un problème : un fichier texte par lancement (user://journal/), avec la
## connexion, les coupures, les messages restés sans réponse et les erreurs du jeu. Il reste sur l'ordinateur.
## Jamais de nom de joueur, de discussion, d'identifiant Epic ni d'adresse IP.
extends RefCounted

const DIR := "user://journal"
const KEEP := 20
const REPORT_FILES := 3
const REPORT_LINES := 60
const REPORT_CHARS := 12000

static var _file: FileAccess = null
static var _mutex := Mutex.new()
static var _last := ""
static var _same := 0


## Erreurs et avertissements du moteur et des scripts, avec la ligne du code.
class ErrorLogger:
	extends Logger

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor: bool, error_type: int, _traces: Array[ScriptBacktrace]) -> void:
		var kind := "avertissement" if error_type == Logger.ERROR_TYPE_WARNING else "ERREUR"
		Journal_add("%s %s:%d %s" % [kind, file.get_file(), line, rationale if rationale != "" else code])

	func Journal_add(text: String) -> void:
		load("res://scripts/journal.gd").add(text)


## Ouvre le journal de ce lancement (pas pendant les tests automatiques).
static func start(lang: String) -> void:
	if _file != null:
		return
	DirAccess.make_dir_recursive_absolute(DIR)
	var old := Array(DirAccess.get_files_at(DIR)).filter(func(f): return str(f).begins_with("durak-"))
	old.sort()
	while old.size() >= KEEP:
		DirAccess.remove_absolute(DIR.path_join(str(old.pop_front())))
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	_file = FileAccess.open("%s/durak-%s-%d.txt" % [DIR, stamp, OS.get_process_id()], FileAccess.WRITE)
	if _file == null:
		return
	OS.add_logger(ErrorLogger.new())
	add("Durak %s, %s %s, langue %s" % [ProjectSettings.get_setting("application/config/version", "?"), OS.get_name(), OS.get_version(), lang])


## Ajoute une ligne datée. Une ligne répétée n'est écrite qu'une fois (puis comptée).
static func add(text: String) -> void:
	if _file == null:
		return
	_mutex.lock()
	text = text.replace("\n", " ").substr(0, 400)
	if text == _last:
		_same += 1
	else:
		if _same > 0:
			_write("(ligne précédente répétée %d fois)" % _same)
		_same = 0
		_last = text
		_write(text)
	_mutex.unlock()


static func _write(text: String) -> void:
	_file.store_line("%s.%03d  %s" % [Time.get_time_string_from_system(), int(Time.get_unix_time_from_system() * 1000.0) % 1000, text])
	_file.flush() # le jeu peut planter juste après


## Rapport : la fin des derniers journaux, le plus récent en dernier.
static func report() -> String:
	var files := Array(DirAccess.get_files_at(DIR)).filter(func(f): return str(f).begins_with("durak-"))
	files.sort()
	var text := ""
	for f in files.slice(-REPORT_FILES):
		var lines := FileAccess.get_file_as_string(DIR.path_join(str(f))).strip_edges().split("\n")
		var cut := maxi(1, lines.size() - REPORT_LINES)
		text += "== %s\n%s\n%s\n\n" % [f, lines[0], "\n".join(lines.slice(cut))]
	return text.strip_edges().right(REPORT_CHARS)
