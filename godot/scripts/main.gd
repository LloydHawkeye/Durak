## Jeu du Durak : écrans accueil / salon / partie. Une partie est hébergée par le jeu de celui qui la crée
## (Host : règles, bots, salons) ; les autres joueurs la rejoignent par Epic Online Services (Online, Net).
## Toute l'interface est construite en code pour rester lisible sans l'éditeur.
##
## Arguments utiles (après « -- ») :
##   --name=Olga                   nom du joueur
##   --fresh-id                    nouvel identifiant (plusieurs fenêtres sur un même PC)
##   --eos-cache=b                 cache Epic à part (deux jeux sur un même PC)
##   --autotest [--players=4] [--shots=dossier] [--options=podkidnoy,all,deck36,oneTrump,firstBoutFive] [--take]
##                                 partie automatique de test contre des bots, avec captures d'écran
##     --online [--guests=1] [--private]   la partie est annoncée chez Epic (et attend N invités avant de lancer)
##     --join=CODE                         rejoint une partie en ligne par son code
##     --home                              capture de l'accueil seulement
##     --leave-lobby                       l'hôte quitte son salon annoncé : plus d'hébergement ni d'annonce ?
##     --soak=SECONDES [--force-renew] [--speed=2]   endurance : revanches, mémoire, renouvellement de la connexion
##   --bot-delay=1000              pause des bots, en millisecondes (tests)
extends Control

const CardView = preload("res://scripts/card_view.gd")
const Journal = preload("res://scripts/journal.gd")

const CONFIG_PATH := "user://durak.cfg"
## Partie introuvable juste après sa création : elle met quelques secondes à apparaître chez Epic.
const FIND_RETRY_MS := 12000
const JOIN_TIMEOUT_MS := 40000
const GAMES_REFRESH_MS := 10000
const RATIO := 349.0 / 240.0
const BASE_CW := 92.0 # carte de la main, taille « moyennes »
const BASE_TW := 82.0 # carte de la table
const CARD_SIZES := [[0.85, "Petites"], [1.0, "Moyennes"], [1.2, "Grandes"], [1.4, "Très grandes"]]
const HAND_SORTS := [["suit", "Par couleur (atouts à droite)"], ["rank", "Par force (atouts à droite)"]]
const RANK_ORDER := ["2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A"]

const TEXT := Color("#eef5ef")
const MUTED := Color(0.93, 0.96, 0.94, 0.6)
const GOLD := Color("#f3c44f")
const GOLD_LIGHT := Color("#ffd97a")
const FELT := Color("#1f6b45")
const WOOD := Color("#5a3a22")
const RED := Color("#c84b4b")
const GREEN := Color("#2f8a4c")
const BG := Color("#14201a")
const PANEL_BG := Color(0.03, 0.1, 0.075, 0.86)
const SIDE_BG := Color(0.03, 0.1, 0.075, 0.92)
const SUIT_SYMBOLS := {"S": "♠", "H": "♥", "D": "♦", "C": "♣"}
const SUIT_NAMES := {"S": "pique", "H": "cœur", "D": "carreau", "C": "trèfle"}
const RANK_NAMES := {"J": "Valet", "Q": "Dame", "K": "Roi", "A": "As"}
const BOT_LEVELS := [["easy", "facile"], ["normal", "moyen"], ["hard", "fort"]]
const SEAT_SPOTS := {
	2: [[50, 3]],
	3: [[24, 5], [76, 5]],
	4: [[9, 14], [50, 3], [91, 14]],
	5: [[9, 12], [31, 3], [69, 3], [91, 12]],
	6: [[8, 12], [27, 3], [50, 2], [73, 3], [92, 12]],
}
const OPTION_FIELDS := [
	{"key": "players", "label": "Nombre de places", "type": "select", "values": [[2, "2"], [3, "3"], [4, "4"], [5, "5"], [6, "6"]]},
	{"key": "deck", "label": "Paquet", "type": "select", "values": [[24, "24 cartes (du 9)"], [36, "36 cartes (du 6)"], [52, "52 cartes (du 2)"]]},
	{"key": "throwIn", "label": "Qui attaque le défenseur", "type": "select", "values": [["neighbours", "Ses deux voisins"], ["all", "Tous les autres joueurs"]],
		"help": "Avec « ses deux voisins », le joueur à droite du défenseur ouvre l'attaque, puis celui à sa gauche peut aussi poser des cartes : ce sont les deux attaquants."},
	{"key": "transfer", "label": "Transfert", "type": "check",
		"help": "Avant d'avoir couvert quoi que ce soit, le défenseur qui a une carte du même rang que l'attaque la pose : l'attaque passe au joueur suivant, qui doit couvrir toutes les cartes (ou transférer à son tour). Décoché : on ne peut que couvrir ou prendre."},
	{"key": "firstBoutFive", "label": "5 cartes au plus au premier pli", "type": "check"},
	{"key": "twoTrumps", "label": "Deux atouts", "type": "check",
		"help": "Une carte cachée est glissée sous l'atout retourné. Celui qui la pioche (la toute dernière du talon) la montre : sa couleur devient le nouvel atout."},
	{"key": "nextStart", "label": "Parties suivantes : qui attaque", "type": "select", "values": [["left_of_fool", "Le voisin de gauche du durak"], ["fool_attacked", "On attaque le durak"], ["lowest_trump", "Le plus petit atout"]]},
]

# --- connexion et état reçu du serveur
var client_id := ""
var player_name := ""
var fresh_id := false
## Identifiant de joueur gardé dans durak.cfg (pour reprendre sa place après avoir relancé le jeu). Chaque jeu ouvert en
## même temps sur ce PC prend le sien (voir _other_instance_running) : avec le même, deux fenêtres dans une même partie
## se chasseraient l'une l'autre sans fin (« Cette session a été ouverte ailleurs »).
var persist_client_id := ""
var instance_file := "" # user://instance-<pid>.txt, réécrit toutes les 2 s tant que ce jeu est ouvert
var instance_touch_at := 0
var room: Dictionary = {}
var game: Dictionary = {}
var me: Dictionary = {}
var pending_msg: Dictionary = {}
var muted := false
var volume := 0.7 # volume général (0 à 1), 70 % par défaut
var fullscreen := false
var card_size := 1 # indice dans CARD_SIZES
var hand_sort := "suit"
var CW := BASE_CW
var TW := BASE_TW
var hosting := false # ce jeu héberge la partie où l'on est (les autres joueurs arrivent par Epic)
var online_public := true # partie annoncée dans la liste des parties publiques
var want_ad := false # annoncer la partie chez Epic dès que son code est connu
var online_busy := false # recherche d'une partie en cours
var online_info := "" # ce qui se passe (recherche, connexion…), à l'accueil
var join_deadline := 0 # rejoindre : abandon si l'hôte reste injoignable
var games_refresh_at := 0
var games: Array = []

# --- état de l'interface
var screen := ""
var last_version := 0
var last_room_json := ""
var selected := ""
var pass_since_ms := -1 # depuis quand j'ai « J'ai fini » à cliquer (rappel au bout de 20 s)
var was_acting := false
var over_state := 0 # 0 : rien, 1 : affiché, 2 : fermé par le joueur
var seat_points := {}
var table_views: Array = []
var sounds := {}

# --- test automatique
var autotest := false
var auto_players := 4
var auto_options := ""
var auto_join := ""
var shots_dir := ""
var shots_taken := {}
var auto_started := false
var auto_timer := 0.0
var auto_online := false # --online : la partie est annoncée chez Epic (sinon : partie contre des bots, sans Epic)
var auto_guests := 0 # --guests=N : attendre N joueurs venus par Epic avant de lancer
var auto_private := false # --private : partie privée (trouvée par son code seulement)
var auto_code_printed := false
var auto_home := false # --home : capture de l'accueil, puis on quitte
var auto_soak := 0.0 # --soak=SECONDES : revanches enchaînées, mémoire et connexion toutes les 30 s (endurance)
var auto_games := 0
var auto_restart := false
## Chien de garde des tests : dernière étape traversée, écrite par un fil à part si le jeu se fige plus de 5 s.
var wd_beat := 0
var wd_thread: Thread = null
var wd_stop := false
var auto_leave_lobby := false # --leave-lobby : l'hôte quitte son salon annoncé ; on vérifie qu'il n'en reste rien
var auto_take := false # --take : le testeur prend tout (pour voir une très grosse main)

# --- noeuds
var screens := {}
var home_name: LineEdit
var home_code: LineEdit
var home_private: CheckBox
var home_status: Label
var home_retry: Button
var home_games: VBoxContainer
var home_games_btn: Button
var lobby_code: Label
var lobby_link: LineEdit
var lobby_hint: Label
var lobby_private: CheckBox
var lobby_retry: Button
var lobby_seats: VBoxContainer
var lobby_options: VBoxContainer
var lobby_opt_note: Label
var lobby_spect: Label
var btn_start: Button
var lobby_chat: RichTextLabel
var game_code: Label
var game_info: Label
var felt: Panel
var opp_layer: Control
var center_layer: Control
var fx_layer: Control
var banner: PanelContainer
var banner_label: Label
var hint_label: Label
var action_box: HBoxContainer
var me_plate_box: HBoxContainer
var hand_area: Control
var felt_dirty := false
var hand_dirty := false
var side_players: VBoxContainer
var log_text: RichTextLabel
var game_chat: RichTextLabel
var over_overlay: Control
var over_title: Label
var over_text: Label
var over_scores: VBoxContainer
var over_buttons: HBoxContainer
var rules_overlay: Control
var credits_overlay: Control
var toast_panel: PanelContainer
var toast_label: Label
var pause_overlay: Control
var pause_title: Label
var pause_quit_btn: Button
var options_overlay: Control
var opt_volume: HSlider
var opt_volume_label: Label
var opt_mute: CheckBox
var opt_full: CheckBox
var pass_btn: Button


func _ready() -> void:
	_load_config()
	_parse_args()
	if not autotest:
		Journal.start("fr")
	if not autotest and not fresh_id:
		_touch_instance_file()
		if _other_instance_running():
			client_id = "" # un autre jeu est déjà ouvert sur ce PC : il garde l'identifiant de durak.cfg
			Online.own_device = true # et son propre identifiant chez Epic
			print("Un autre jeu Durak est déjà ouvert sur ce PC : celui-ci prend son propre identifiant de joueur.")
			Journal.add("autre jeu ouvert sur ce PC : identifiant de joueur à part")
	theme = _make_theme()
	_load_sounds()
	_apply_audio()
	_set_card_scale()
	if fullscreen and not autotest:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	_build_ui()
	Net.connected.connect(_on_connected)
	Net.disconnected.connect(_on_disconnected)
	Net.message_received.connect(_on_message)
	Online.changed.connect(_on_online_changed)
	Online.games_listed.connect(_on_games_listed)
	_show_screen("home")
	# Connexion à Epic dès l'accueil : la liste des parties publiques arrive plus vite.
	if not autotest or auto_online or auto_join != "":
		Online.start()
	_render_home_status()
	if autotest and auto_home:
		get_tree().create_timer(4.0).timeout.connect(func():
			await _shot("0-accueil")
			_autotest_finish(0, "accueil"))
	elif autotest:
		if auto_join != "":
			_join_online.call_deferred(auto_join, "")
		else:
			_on_create.call_deferred()
		wd_beat = Time.get_ticks_msec()
		wd_thread = Thread.new()
		wd_thread.start(_watchdog)
		if auto_soak > 0:
			get_tree().create_timer(auto_soak, true, false, true).timeout.connect(func(): _autotest_finish(0, "endurance : %d partie(s) finie(s)" % auto_games))
			_soak_stats()
		else:
			get_tree().create_timer(300.0).timeout.connect(func(): _autotest_finish(1, "délai dépassé"))
		if shots_dir != "":
			DirAccess.make_dir_recursive_absolute(shots_dir)


func _parse_args() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--name="):
			player_name = a.substr(7)
		elif a == "--fresh-id":
			fresh_id = true
			client_id = ""
		elif a == "--autotest":
			autotest = true
			fresh_id = true
			client_id = ""
			if player_name == "":
				player_name = "Testeur"
		elif a.begins_with("--players="):
			auto_players = clampi(int(a.substr(10)), 2, 6)
		elif a.begins_with("--options="):
			auto_options = a.substr(10)
		elif a.begins_with("--join="):
			auto_join = a.substr(7).to_upper()
		elif a.begins_with("--cards="):
			card_size = clampi(int(a.substr(8)), 0, CARD_SIZES.size() - 1)
		elif a == "--online":
			auto_online = true
		elif a.begins_with("--guests="):
			auto_guests = maxi(0, int(a.substr(9)))
		elif a == "--private":
			auto_private = true
		elif a == "--home":
			auto_home = true
		elif a.begins_with("--soak="):
			auto_soak = float(a.substr(7))
		elif a.begins_with("--speed="):
			Engine.time_scale = float(a.substr(8))
		elif a == "--leave-lobby":
			auto_leave_lobby = true
		elif a == "--sort=rank":
			hand_sort = "rank"
		elif a == "--take":
			auto_take = true
		elif a.begins_with("--shots="):
			shots_dir = a.substr(8)


func _load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		client_id = cfg.get_value("player", "client_id", "")
		player_name = cfg.get_value("player", "name", "")
		online_public = bool(cfg.get_value("net", "public", true))
		muted = cfg.get_value("audio", "muted", false)
		volume = clampf(float(cfg.get_value("audio", "volume", 0.7)), 0.0, 1.0)
		fullscreen = bool(cfg.get_value("video", "fullscreen", false))
		card_size = clampi(int(cfg.get_value("video", "card_size", 1)), 0, CARD_SIZES.size() - 1)
		hand_sort = str(cfg.get_value("game", "hand_sort", "suit"))
	persist_client_id = client_id


## Fichier « ce jeu est ouvert » (user://instance-<pid>.txt) : l'heure, réécrite toutes les 2 s.
func _touch_instance_file() -> void:
	instance_touch_at = Time.get_ticks_msec() + 2000
	if instance_file == "":
		instance_file = "user://instance-%d.txt" % OS.get_process_id()
	var f := FileAccess.open(instance_file, FileAccess.WRITE)
	if f != null:
		f.store_string(str(Time.get_unix_time_from_system()))


## Un autre jeu est-il déjà ouvert sur ce PC (même dossier de réglages) ? Son fichier a été réécrit il y a moins de 6 s.
## Les fichiers laissés par un jeu fermé brutalement sont supprimés au bout d'une minute.
func _other_instance_running() -> bool:
	var dir := DirAccess.open("user://")
	if dir == null:
		return false
	var now := Time.get_unix_time_from_system()
	var other := false
	for f in dir.get_files():
		if not f.begins_with("instance-") or not f.ends_with(".txt") or "user://" + f == instance_file:
			continue
		var age := now - float(FileAccess.get_file_as_string("user://" + f).strip_edges())
		if age < 6.0:
			other = true
		elif age > 60.0:
			dir.remove(f)
	return other


func _exit_tree() -> void:
	if wd_thread != null and wd_thread.is_started():
		wd_stop = true
		wd_thread.wait_to_finish()
	if instance_file != "" and FileAccess.file_exists(instance_file):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(instance_file))


func _save_config() -> void:
	if autotest or fresh_id:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("player", "client_id", persist_client_id)
	cfg.set_value("player", "name", player_name)
	cfg.set_value("net", "public", online_public)
	cfg.set_value("audio", "muted", muted)
	cfg.set_value("audio", "volume", volume)
	cfg.set_value("video", "fullscreen", fullscreen)
	cfg.set_value("video", "card_size", card_size)
	cfg.set_value("game", "hand_sort", hand_sort)
	cfg.save(CONFIG_PATH)


# ============================================================================ thème
func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 16
	var pc := _flat(PANEL_BG, BG)
	var panel := _sb(PANEL_BG, 14, Color(1, 1, 1, 0.1), 1, BG)
	panel.set_content_margin_all(14)
	t.set_stylebox("panel", "PanelContainer", panel)
	var bn := _sb(Color(1, 1, 1, 0.08), 10, Color(1, 1, 1, 0.12), 1, pc)
	bn.content_margin_left = 14
	bn.content_margin_right = 14
	bn.content_margin_top = 7
	bn.content_margin_bottom = 7
	var bh := bn.duplicate() as StyleBoxFlat
	bh.bg_color = _flat(Color(1, 1, 1, 0.16), pc)
	var bp := bn.duplicate() as StyleBoxFlat
	bp.bg_color = _flat(Color(1, 1, 1, 0.24), pc)
	var bd := bn.duplicate() as StyleBoxFlat
	bd.bg_color = _flat(Color(1, 1, 1, 0.03), pc)
	var bph := bp.duplicate() as StyleBoxFlat
	bph.bg_color = _flat(Color(1, 1, 1, 0.3), pc)
	# Tous les états sont définis : sinon Godot prend ceux du thème par défaut.
	for type in ["Button", "OptionButton"]:
		t.set_stylebox("normal", type, bn)
		t.set_stylebox("hover", type, bh)
		t.set_stylebox("pressed", type, bp)
		t.set_stylebox("hover_pressed", type, bph)
		t.set_stylebox("disabled", type, bd)
		t.set_stylebox("focus", type, StyleBoxEmpty.new())
		t.set_color("font_color", type, TEXT)
		t.set_color("font_hover_color", type, Color.WHITE)
		t.set_color("font_pressed_color", type, Color.WHITE)
		t.set_color("font_hover_pressed_color", type, Color.WHITE)
		t.set_color("font_focus_color", type, TEXT)
		t.set_color("font_disabled_color", type, Color(1, 1, 1, 0.35))
	var cb := StyleBoxEmpty.new()
	cb.set_content_margin_all(5)
	var cbh := _sb(Color(1, 1, 1, 0.1), 8)
	cbh.set_content_margin_all(5)
	for st in ["normal", "pressed", "disabled", "focus"]:
		t.set_stylebox(st, "CheckBox", cb)
	for st in ["hover", "hover_pressed"]:
		t.set_stylebox(st, "CheckBox", cbh)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		t.set_color(c, "CheckBox", TEXT)
	t.set_color("font_disabled_color", "CheckBox", Color(1, 1, 1, 0.45))
	t.set_icon("checked", "CheckBox", _svg_icon(CHECK_ON, 1.0))
	t.set_icon("unchecked", "CheckBox", _svg_icon(CHECK_OFF, 1.0))
	t.set_icon("checked_disabled", "CheckBox", _svg_icon(CHECK_ON, 0.45))
	t.set_icon("unchecked_disabled", "CheckBox", _svg_icon(CHECK_OFF, 0.45))
	var pm := _sb(Color("#0d261c"), 10, Color(1, 1, 1, 0.16), 1, Color("#0d261c"))
	pm.set_content_margin_all(6)
	t.set_stylebox("panel", "PopupMenu", pm)
	t.set_stylebox("hover", "PopupMenu", _sb(Color(1, 1, 1, 0.14), 6))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	var tip := _sb(Color("#0d261c"), 8, Color(1, 1, 1, 0.2), 1, Color("#0d261c"))
	tip.set_content_margin_all(8)
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", TEXT)
	var le := _sb(Color(0, 0, 0, 0.3), 10, Color(1, 1, 1, 0.14), 1, pc)
	le.set_content_margin_all(9)
	var lf := le.duplicate() as StyleBoxFlat
	lf.border_color = GOLD
	var lr := le.duplicate() as StyleBoxFlat
	lr.bg_color = _flat(Color(0, 0, 0, 0.18), pc)
	t.set_stylebox("normal", "LineEdit", le)
	t.set_stylebox("focus", "LineEdit", lf)
	t.set_stylebox("read_only", "LineEdit", lr)
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_uneditable_color", "LineEdit", GOLD_LIGHT)
	t.set_color("font_placeholder_color", "LineEdit", Color(1, 1, 1, 0.35))
	var track := _sb(Color(0, 0, 0, 0.4), 4)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", _sb(GOLD, 4))
	t.set_stylebox("grabber_area_highlight", "HSlider", _sb(GOLD_LIGHT, 4))
	t.set_icon("grabber", "HSlider", _svg_icon(GRABBER.replace("#f3c44f", "#f3c44f"), 1.0))
	t.set_icon("grabber_highlight", "HSlider", _svg_icon(GRABBER.replace("#f3c44f", "#ffd97a"), 1.0))
	t.set_color("font_color", "Label", TEXT)
	t.set_color("default_color", "RichTextLabel", TEXT)
	return t


const CHECK_ON := """<svg xmlns="http://www.w3.org/2000/svg" width="22" height="22"><rect x="1" y="1" width="20" height="20" rx="5" fill="#f3c44f"/><path d="M5.5 11.5l4 4 7-8.5" fill="none" stroke="#3a2a00" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/></svg>"""
const GRABBER := """<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18"><circle cx="9" cy="9" r="7.5" fill="#f3c44f" stroke="#3a2a00" stroke-opacity=".5" stroke-width="1.5"/></svg>"""
const CHECK_OFF := """<svg xmlns="http://www.w3.org/2000/svg" width="22" height="22"><rect x="2" y="2" width="18" height="18" rx="4.5" fill="#000" fill-opacity=".25" stroke="#eef5ef" stroke-opacity=".75" stroke-width="2"/></svg>"""


func _svg_icon(svg: String, alpha: float) -> Texture2D:
	var img := Image.new()
	img.load_svg_from_string(svg if alpha >= 1.0 else svg.replace("<svg ", "<svg opacity=\"%s\" " % alpha))
	return ImageTexture.create_from_image(img)


## Couleur pleine équivalente à `c` (semi-transparente) posée sur `base`.
static func _flat(c: Color, base: Color) -> Color:
	var b := Color(base.r, base.g, base.b)
	return b.lerp(Color(c.r, c.g, c.b), c.a)


## Cadre arrondi. Avec `base` (la couleur du fond derrière), le fond et le bord sont rendus en
## couleurs pleines : un fond et un bord semi-transparents laissent un liseré crénelé dans Godot.
func _sb(bg: Color, radius: int, border := Color(0, 0, 0, 0), bw := 0, base := Color(0, 0, 0, 0)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = _flat(bg, base) if base.a > 0.0 else bg
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	if bw > 0 and border.a > 0.0:
		sb.set_border_width_all(bw)
		sb.border_color = _flat(border, base) if base.a > 0.0 else border
	return sb


func _style_button(b: Button, bg: Color, fg := Color("#3a2a00")) -> void:
	var n := _sb(bg, 10)
	n.content_margin_left = 18
	n.content_margin_right = 18
	n.content_margin_top = 8
	n.content_margin_bottom = 8
	var h := n.duplicate() as StyleBoxFlat
	h.bg_color = bg.lightened(0.15)
	var d := n.duplicate() as StyleBoxFlat
	d.bg_color = Color(bg, 0.35)
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", h)
	b.add_theme_stylebox_override("hover_pressed", h)
	b.add_theme_stylebox_override("disabled", d)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(c, fg)


# ============================================================================ construction de l'interface
func _label(text: String, fsize := 16, color := TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", fsize)
	l.add_theme_color_override("font_color", color)
	return l


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	return b


func _spacer() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color("#14201a")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_build_home()
	_build_lobby()
	_build_game()
	_build_pause()
	_build_rules()
	_build_options()
	toast_panel = PanelContainer.new()
	toast_panel.visible = false
	toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast_label = _label("", 16)
	toast_panel.add_child(toast_label)
	add_child(toast_panel)


func _screen(name: String) -> Control:
	var c := Control.new()
	c.name = name
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.visible = false
	add_child(c)
	screens[name] = c
	return c


func _build_home() -> void:
	var s := _screen("home")
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	s.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(880, 0)
	center.add_child(panel)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 26)
	panel.add_child(cols)
	# Colonne de gauche : créer ou rejoindre
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	v.custom_minimum_size = Vector2(400, 0)
	cols.add_child(v)
	v.add_child(_label("Durak", 52, GOLD))
	v.add_child(_label("LE JEU DU FOU", 14, MUTED))
	var lead := _label("Le dernier à garder des cartes est le durak. Joue en ligne avec tes amis : crée une partie ou rejoins-en une.", 15)
	lead.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(lead)
	v.add_child(_label("Ton nom", 14, MUTED))
	home_name = LineEdit.new()
	home_name.max_length = 16
	home_name.placeholder_text = "Ton nom"
	home_name.text = player_name
	v.add_child(home_name)
	var create := _button("Créer une partie", _on_create)
	_style_button(create, GOLD)
	create.add_theme_font_size_override("font_size", 18)
	v.add_child(create)
	home_private = CheckBox.new()
	home_private.text = "Partie privée (seulement avec le code)"
	home_private.button_pressed = not online_public
	home_private.tooltip_text = "Une partie privée n'apparaît pas dans la liste des parties publiques : tes amis entrent son code."
	v.add_child(home_private)
	v.add_child(_label("Rejoindre avec un code", 14, MUTED))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	home_code = LineEdit.new()
	home_code.placeholder_text = "CODE"
	home_code.max_length = 5
	home_code.alignment = HORIZONTAL_ALIGNMENT_CENTER
	home_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	home_code.text_submitted.connect(func(_t): _on_join())
	row.add_child(home_code)
	row.add_child(_button("Rejoindre", _on_join))
	v.add_child(row)
	var st := HBoxContainer.new()
	st.add_theme_constant_override("separation", 8)
	home_status = _label("", 13, MUTED)
	home_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	home_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	st.add_child(home_status)
	home_retry = _button("Réessayer", func(): Online.start())
	home_retry.visible = false
	st.add_child(home_retry)
	v.add_child(st)
	v.add_child(_spacer())
	var links := HBoxContainer.new()
	links.add_theme_constant_override("separation", 8)
	links.add_child(_button("Les règles", func(): rules_overlay.visible = true))
	links.add_child(_button("Options", _open_options))
	links.add_child(_button("Crédits", func(): credits_overlay.visible = true))
	links.add_child(_spacer())
	links.add_child(_button("Quitter le jeu", _quit))
	v.add_child(links)
	# Colonne de droite : parties publiques
	var sep := ColorRect.new()
	sep.color = Color(GOLD, 0.25)
	sep.custom_minimum_size = Vector2(1, 0)
	cols.add_child(sep)
	var r := VBoxContainer.new()
	r.add_theme_constant_override("separation", 10)
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(r)
	var rh := HBoxContainer.new()
	var rt := _label("Parties publiques", 22, GOLD)
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rh.add_child(rt)
	home_games_btn = _button("Actualiser", _refresh_games)
	rh.add_child(home_games_btn)
	r.add_child(rh)
	var line := ColorRect.new()
	line.color = Color(GOLD, 0.35)
	line.custom_minimum_size = Vector2(0, 1)
	r.add_child(line)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 380)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	r.add_child(scroll)
	home_games = VBoxContainer.new()
	home_games.add_theme_constant_override("separation", 6)
	home_games.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(home_games)
	_render_games()


func _build_lobby() -> void:
	var s := _screen("lobby")
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	s.add_child(margin)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	margin.add_child(h)
	# Places
	var p1 := PanelContainer.new()
	p1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p1.size_flags_stretch_ratio = 1.2
	h.add_child(p1)
	var v1 := VBoxContainer.new()
	v1.add_theme_constant_override("separation", 10)
	p1.add_child(v1)
	var head := HBoxContainer.new()
	head.add_child(_label("Salon", 26, GOLD))
	lobby_code = _label("", 26, Color.WHITE)
	head.add_child(lobby_code)
	head.add_child(_spacer())
	head.add_child(_button("Menu", _open_pause))
	v1.add_child(head)
	var share := HBoxContainer.new()
	share.add_theme_constant_override("separation", 8)
	share.add_child(_label("Code à donner à tes amis :", 14, MUTED))
	lobby_link = LineEdit.new()
	lobby_link.editable = false
	lobby_link.alignment = HORIZONTAL_ALIGNMENT_CENTER
	lobby_link.add_theme_font_size_override("font_size", 20)
	lobby_link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	share.add_child(lobby_link)
	share.add_child(_button("Copier", func():
		DisplayServer.clipboard_set(lobby_link.text)
		_toast("Code copié !")))
	v1.add_child(share)
	lobby_private = CheckBox.new()
	lobby_private.text = "Partie privée (pas dans la liste des parties publiques)"
	lobby_private.toggled.connect(func(on: bool):
		online_public = not on
		_save_config()
		Online.set_public(online_public)
		_render_lobby_online())
	v1.add_child(lobby_private)
	var hr := HBoxContainer.new()
	hr.add_theme_constant_override("separation", 8)
	lobby_hint = _label("", 13, MUTED)
	lobby_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lobby_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hr.add_child(lobby_hint)
	lobby_retry = _button("Réessayer", func(): _prepare_online_host())
	lobby_retry.visible = false
	hr.add_child(lobby_retry)
	v1.add_child(hr)
	v1.add_child(_label("Places", 18, GOLD))
	lobby_seats = VBoxContainer.new()
	lobby_seats.add_theme_constant_override("separation", 6)
	v1.add_child(lobby_seats)
	lobby_spect = _label("", 13, MUTED)
	v1.add_child(lobby_spect)
	btn_start = _button("Lancer la partie", func(): _send({"t": "start"}))
	_style_button(btn_start, GOLD)
	btn_start.add_theme_font_size_override("font_size", 18)
	v1.add_child(btn_start)
	v1.add_child(_label("Les places vides seront prises par des bots.", 13, MUTED))
	# Options
	var p2 := PanelContainer.new()
	p2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(p2)
	var v2 := VBoxContainer.new()
	v2.add_theme_constant_override("separation", 8)
	p2.add_child(v2)
	var oh := HBoxContainer.new()
	oh.add_child(_label("Règles de la table", 18, GOLD))
	lobby_opt_note = _label("", 13, MUTED)
	oh.add_child(lobby_opt_note)
	v2.add_child(oh)
	lobby_options = VBoxContainer.new()
	lobby_options.add_theme_constant_override("separation", 6)
	v2.add_child(lobby_options)
	v2.add_child(_spacer())
	v2.add_child(_button("Les règles du Durak", func(): rules_overlay.visible = true))
	# Discussion
	var p3 := PanelContainer.new()
	p3.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p3.size_flags_stretch_ratio = 0.8
	h.add_child(p3)
	var v3 := VBoxContainer.new()
	p3.add_child(v3)
	v3.add_child(_label("Discussion", 18, GOLD))
	lobby_chat = _rich()
	v3.add_child(lobby_chat)
	v3.add_child(_chat_row())


func _rich() -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.scroll_following = true
	r.size_flags_vertical = Control.SIZE_EXPAND_FILL
	r.add_theme_font_size_override("normal_font_size", 14)
	r.add_theme_font_size_override("bold_font_size", 14)
	return r


func _chat_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	var input := LineEdit.new()
	input.max_length = 200
	input.placeholder_text = "Écrire…"
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var send := func():
		var t := input.text.strip_edges()
		if t != "":
			_send({"t": "chat", "text": t})
		input.text = ""
	input.text_submitted.connect(func(_t): send.call())
	row.add_child(input)
	row.add_child(_button("Envoyer", send))
	return row


func _build_game() -> void:
	var s := _screen("game")
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.add_theme_constant_override("separation", 0)
	s.add_child(h)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 4)
	h.add_child(left)
	# Barre du haut
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	var tm := MarginContainer.new()
	tm.add_theme_constant_override("margin_left", 12)
	tm.add_theme_constant_override("margin_right", 12)
	tm.add_theme_constant_override("margin_top", 6)
	tm.add_child(top)
	left.add_child(tm)
	game_code = _label("", 16, GOLD)
	top.add_child(game_code)
	game_info = _label("", 14, MUTED)
	top.add_child(game_info)
	top.add_child(_spacer())
	var menu_btn := _button("Menu", _open_pause)
	menu_btn.tooltip_text = "Menu (Échap) : options, règles, crédits, quitter"
	top.add_child(menu_btn)
	# Tapis
	var fm := MarginContainer.new()
	fm.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top"]:
		fm.add_theme_constant_override("margin_" + side, 16)
	left.add_child(fm)
	felt = Panel.new()
	var fs := _sb(FELT, 28, WOOD, 10)
	fs.shadow_color = Color(0, 0, 0, 0.5)
	fs.shadow_size = 8
	felt.add_theme_stylebox_override("panel", fs)
	felt.clip_contents = true
	felt.resized.connect(_on_felt_resized)
	fm.add_child(felt)
	var glow := TextureRect.new()
	glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.12))
	grad.set_color(1, Color(0, 0, 0, 0.25))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 1.0)
	glow.texture = gt
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	felt.add_child(glow)
	opp_layer = Control.new()
	center_layer = Control.new()
	fx_layer = Control.new()
	for l in [opp_layer, center_layer, fx_layer]:
		l.set_anchors_preset(Control.PRESET_FULL_RECT)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		felt.add_child(l)
	banner = PanelContainer.new()
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bs := _sb(Color(0.04, 0.08, 0.06, 0.88), 12, GOLD, 1, FELT)
	bs.set_content_margin_all(12)
	banner.add_theme_stylebox_override("panel", bs)
	banner_label = _label("", 18)
	banner.add_child(banner_label)
	banner.visible = false
	felt.add_child(banner)
	# Ma zone
	var mz := VBoxContainer.new()
	mz.add_theme_constant_override("separation", 2)
	left.add_child(mz)
	var bar := HBoxContainer.new()
	bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_theme_constant_override("separation", 14)
	bar.custom_minimum_size = Vector2(0, 46)
	hint_label = _label("", 17)
	# Elle passe à la ligne au lieu d'élargir la colonne (et donc le tapis et la main).
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hint_label.max_lines_visible = 2
	bar.add_child(hint_label)
	action_box = HBoxContainer.new()
	action_box.add_theme_constant_override("separation", 8)
	bar.add_child(action_box)
	var bar_m := MarginContainer.new() # mêmes marges que le tapis
	bar_m.add_theme_constant_override("margin_left", 16)
	bar_m.add_theme_constant_override("margin_right", 16)
	bar_m.add_child(bar)
	mz.add_child(bar_m)
	me_plate_box = HBoxContainer.new()
	me_plate_box.alignment = BoxContainer.ALIGNMENT_CENTER
	mz.add_child(me_plate_box)
	hand_area = Control.new()
	hand_area.custom_minimum_size = Vector2(0, CW * RATIO + 34)
	hand_area.resized.connect(_on_hand_resized)
	mz.add_child(hand_area)
	# Colonne de droite : trois blocs (joueurs, déroulement, discussion)
	var side := MarginContainer.new()
	side.custom_minimum_size = Vector2(300, 0)
	side.add_theme_constant_override("margin_top", 10)
	side.add_theme_constant_override("margin_bottom", 10)
	side.add_theme_constant_override("margin_right", 10)
	h.add_child(side)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 10)
	side.add_child(sv)
	var b1 := _side_block("Joueurs", "cartes en main")
	sv.add_child(b1[0])
	side_players = VBoxContainer.new()
	side_players.add_theme_constant_override("separation", 4)
	b1[1].add_child(side_players)
	var b2 := _side_block("Déroulement", "les derniers coups")
	b2[0].size_flags_vertical = Control.SIZE_EXPAND_FILL
	sv.add_child(b2[0])
	log_text = _rich()
	log_text.add_theme_font_size_override("normal_font_size", 13)
	log_text.add_theme_font_size_override("bold_font_size", 13)
	log_text.add_theme_font_size_override("italics_font_size", 13)
	log_text.add_theme_constant_override("line_separation", 3)
	b2[1].add_child(log_text)
	var b3 := _side_block("Discussion", "")
	sv.add_child(b3[0])
	game_chat = _rich()
	game_chat.size_flags_vertical = Control.SIZE_FILL
	game_chat.custom_minimum_size = Vector2(0, 100)
	b3[1].add_child(game_chat)
	b3[1].add_child(_chat_row())
	# Fin de partie
	over_overlay = ColorRect.new()
	(over_overlay as ColorRect).color = Color(0, 0, 0, 0.55)
	over_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	over_overlay.visible = false
	s.add_child(over_overlay)
	var oc := CenterContainer.new()
	oc.set_anchors_preset(Control.PRESET_FULL_RECT)
	over_overlay.add_child(oc)
	var op := PanelContainer.new()
	op.custom_minimum_size = Vector2(440, 0)
	op.add_theme_stylebox_override("panel", _window_style())
	oc.add_child(op)
	var ov := VBoxContainer.new()
	ov.add_theme_constant_override("separation", 10)
	op.add_child(ov)
	over_title = _label("", 30, GOLD)
	over_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ov.add_child(over_title)
	over_text = _label("", 16)
	over_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	over_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ov.add_child(over_text)
	over_scores = VBoxContainer.new()
	ov.add_child(over_scores)
	over_buttons = HBoxContainer.new()
	over_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	over_buttons.add_theme_constant_override("separation", 8)
	ov.add_child(over_buttons)


## Un bloc de la colonne de droite : panneau arrondi avec son titre. Renvoie [panneau, contenu].
func _side_block(text: String, sub: String) -> Array:
	var p := PanelContainer.new()
	var st := _sb(PANEL_BG, 12, Color(1, 1, 1, 0.1), 1, BG)
	st.set_content_margin_all(10)
	p.add_theme_stylebox_override("panel", st)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	v.add_child(_side_title(text, sub))
	return [p, v]


func _side_title(text: String, sub: String) -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	var h := HBoxContainer.new()
	h.add_child(_label(text, 16, GOLD))
	h.add_child(_spacer())
	if sub != "":
		h.add_child(_label(sub, 12, MUTED))
	v.add_child(h)
	var line := ColorRect.new()
	line.color = Color(GOLD, 0.35)
	line.custom_minimum_size = Vector2(0, 1)
	v.add_child(line)
	return v


## Tapis ou main redimensionnés : on redessine à l'image suivante, une seule fois. Redessiner tout de suite
## pouvait relancer la mise en page des conteneurs, donc un nouveau redimensionnement, sans fin dans la même image.
func _on_felt_resized() -> void:
	felt_dirty = true


func _on_hand_resized() -> void:
	hand_dirty = true


func _build_rules() -> void:
	rules_overlay = _text_overlay("Règles du Durak", RULES_TEXT)
	credits_overlay = _text_overlay("Crédits", CREDITS_TEXT)


## Fond sombre plein écran avec un panneau centré. Un clic à côté du panneau le ferme.
## Style des fenêtres (menu, options, règles, crédits) : vert profond, liseré doré, ombre.
func _window_style() -> StyleBoxFlat:
	var st := _sb(Color("#0b2219"), 16, Color(GOLD, 0.4), 1, BG)
	st.shadow_color = Color(0, 0, 0, 0.55)
	st.shadow_size = 24
	st.shadow_offset = Vector2(0, 8)
	st.content_margin_left = 22
	st.content_margin_right = 22
	st.content_margin_top = 18
	st.content_margin_bottom = 20
	return st


## Titre de fenêtre : texte doré, bouton de fermeture discret, trait doré dessous.
func _window_head(v: VBoxContainer, title: String, close: Callable) -> void:
	var head := HBoxContainer.new()
	head.add_child(_label(title, 26, GOLD))
	head.add_child(_spacer())
	if close.is_valid():
		var x := _button("✕", close)
		x.flat = true
		x.tooltip_text = "Fermer (Échap)"
		x.add_theme_font_size_override("font_size", 18)
		x.add_theme_color_override("font_color", MUTED)
		x.add_theme_color_override("font_hover_color", Color.WHITE)
		head.add_child(x)
	v.add_child(head)
	var line := ColorRect.new()
	line.color = Color(GOLD, 0.35)
	line.custom_minimum_size = Vector2(0, 1)
	v.add_child(line)


## Petit intertitre de section dans les options.
func _section(text: String) -> Label:
	var l := _label(text.to_upper(), 12, Color(GOLD, 0.8))
	l.add_theme_constant_override("line_spacing", 0)
	return l


func _modal(width: float) -> Array:
	var o := ColorRect.new()
	o.color = Color(0, 0, 0, 0.62)
	o.set_anchors_preset(Control.PRESET_FULL_RECT)
	o.visible = false
	add_child(o)
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	o.add_child(c)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(width, 0)
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.add_theme_stylebox_override("panel", _window_style())
	c.add_child(p)
	o.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and not p.get_global_rect().has_point(e.global_position):
			o.visible = false)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	return [o, v]


func _menu_button(text: String, cb: Callable, primary := false) -> Button:
	var b := _button(text, cb)
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", 17)
	if primary:
		_style_button(b, GOLD)
	return b


func _build_pause() -> void:
	var m := _modal(360)
	pause_overlay = m[0]
	var v: VBoxContainer = m[1]
	pause_title = _label("Menu", 26, GOLD)
	pause_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(pause_title)
	var pl := ColorRect.new()
	pl.color = Color(GOLD, 0.35)
	pl.custom_minimum_size = Vector2(0, 1)
	v.add_child(pl)
	var note := _label("La partie continue pendant que le menu est ouvert.", 13, MUTED)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)
	v.add_child(_menu_button("Continuer", func(): pause_overlay.visible = false, true))
	v.add_child(_menu_button("Options", _open_options))
	v.add_child(_menu_button("Règles", func(): rules_overlay.visible = true))
	v.add_child(_menu_button("Crédits", func(): credits_overlay.visible = true))
	pause_quit_btn = _menu_button("Menu principal", _back_to_home)
	v.add_child(pause_quit_btn)
	var qb := _menu_button("Quitter le jeu", _quit)
	_style_button(qb, Color("#8e2e34"), Color.WHITE)
	v.add_child(qb)


func _open_pause() -> void:
	pause_title.text = "Partie en cours" if screen == "game" else "Salon"
	pause_quit_btn.text = "Quitter la partie (menu principal)" if screen == "game" else "Quitter le salon (menu principal)"
	if hosting and Host.guests_connected(client_id) > 0:
		pause_quit_btn.text = "Arrêter la partie pour tous (menu principal)"
	pause_overlay.visible = true
	pause_overlay.move_to_front()
	for o in [rules_overlay, credits_overlay, options_overlay]:
		o.move_to_front()
	toast_panel.move_to_front()


func _back_to_home() -> void:
	pause_overlay.visible = false
	_leave_game()


## Quitter la partie. L'hôte arrête la partie pour tout le monde (les autres joueurs sont prévenus et reviennent à
## l'accueil) ; un invité rend sa place (un bot la prend si la partie est en cours).
func _leave_game() -> void:
	if hosting:
		_stop_hosting("L'hôte a quitté la partie.")
	elif Net.is_open():
		_send({"t": "leave"})
	else:
		_reset_to_home()


func _stop_hosting(message: String) -> void:
	hosting = false
	want_ad = false
	if Host.mgr != null and Host.mgr.notify_closed(message) > 1:
		await get_tree().create_timer(0.8).timeout # le temps que le message parte chez les autres
	Online.host_stop()
	Host.stop()
	Net.disconnect_from_server()
	_reset_to_home()


func _reset_to_home() -> void:
	room = {}
	game = {}
	me = {}
	last_room_json = ""
	last_version = 0
	over_state = 0
	over_overlay.visible = false
	pending_msg = {}
	join_deadline = 0
	lobby_chat.clear()
	game_chat.clear()
	_show_screen("home")
	_render_home_status()
	_refresh_games()


func _build_options() -> void:
	var m := _modal(460)
	options_overlay = m[0]
	var v: VBoxContainer = m[1]
	_window_head(v, "Options", func(): options_overlay.visible = false)
	v.add_child(_section("Son"))
	var vr := HBoxContainer.new()
	vr.add_theme_constant_override("separation", 12)
	vr.add_child(_label("Volume", 16))
	opt_volume = HSlider.new()
	opt_volume.min_value = 0
	opt_volume.max_value = 100
	opt_volume.step = 5
	opt_volume.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt_volume.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vr.add_child(opt_volume)
	opt_volume_label = _label("70 %", 16, GOLD_LIGHT)
	opt_volume_label.custom_minimum_size = Vector2(54, 0)
	opt_volume_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	vr.add_child(opt_volume_label)
	v.add_child(vr)
	opt_volume.value_changed.connect(_on_volume_changed)
	opt_volume.drag_ended.connect(func(_c): _play("place", 0.7))
	opt_mute = CheckBox.new()
	opt_mute.text = "Couper le son"
	opt_mute.toggled.connect(func(on: bool):
		muted = on
		_apply_audio()
		_save_config())
	v.add_child(opt_mute)
	v.add_child(_section("Affichage"))
	v.add_child(_option_select("Taille des cartes", CARD_SIZES, card_size, func(i: int):
		card_size = i
		_apply_card_size()))
	v.add_child(_section("Partie"))
	var sorts := []
	var cur := 0
	for i in HAND_SORTS.size():
		sorts.append([i, HAND_SORTS[i][1]])
		if HAND_SORTS[i][0] == hand_sort:
			cur = i
	v.add_child(_option_select("Trier ma main", sorts, cur, func(i: int):
		hand_sort = str(HAND_SORTS[i][0])
		_save_config()
		if screen == "game" and not game.is_empty():
			_render_hand()))
	opt_full = CheckBox.new()
	opt_full.text = "Plein écran"
	opt_full.toggled.connect(func(on: bool):
		fullscreen = on
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED)
		_save_config())
	v.add_child(opt_full)
	var hint := _label("Échap ouvre le menu pendant une partie.", 13, MUTED)
	v.add_child(hint)


## Ligne « libellé + liste déroulante » des options. `items` : [[valeur, texte], …], on renvoie l'indice.
func _option_select(text: String, items: Array, current: int, cb: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l := _label(text, 16)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var ob := OptionButton.new()
	for it in items:
		ob.add_item(str(it[1]))
	ob.select(current)
	ob.item_selected.connect(cb)
	row.add_child(ob)
	return row


func _open_options() -> void:
	opt_volume.set_value_no_signal(roundf(volume * 100.0))
	opt_volume_label.text = "%d %%" % int(roundf(volume * 100.0))
	opt_mute.set_pressed_no_signal(muted)
	opt_full.set_pressed_no_signal(DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN)
	options_overlay.visible = true
	options_overlay.move_to_front()
	toast_panel.move_to_front()


func _on_volume_changed(v: float) -> void:
	volume = v / 100.0
	opt_volume_label.text = "%d %%" % int(v)
	if volume > 0.0 and muted:
		muted = false
		opt_mute.set_pressed_no_signal(false)
	_apply_audio()
	_save_config()


## Fenêtre de texte par-dessus l'écran. La molette fait défiler ; seul un clic à côté du
## panneau, « Fermer » ou Échap la ferment.
func _text_overlay(title: String, text: String) -> Control:
	var o := ColorRect.new()
	o.color = Color(0, 0, 0, 0.6)
	o.set_anchors_preset(Control.PRESET_FULL_RECT)
	o.visible = false
	add_child(o)
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	o.add_child(c)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(700, 580)
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.add_theme_stylebox_override("panel", _window_style())
	c.add_child(p)
	o.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and not p.get_global_rect().has_point(e.global_position):
			o.visible = false)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	_window_head(v, title, func(): o.visible = false)
	var r := _rich()
	r.scroll_following = false
	r.add_theme_font_size_override("normal_font_size", 16)
	r.add_theme_font_size_override("bold_font_size", 16)
	r.text = text
	r.meta_clicked.connect(func(m): OS.shell_open(str(m)))
	v.add_child(r)
	return o


const RULES_TEXT := """[b]But :[/b] se débarrasser de toutes ses cartes. Le dernier à en garder est le [b]durak[/b] (le fou).

[b]Ordre des cartes[/b], de la plus faible à la plus forte : 2, 3, 4, 5, 6, 7, 8, 9, 10, Valet, Dame, Roi, [b]As[/b]. L'As est toujours la plus forte (il ne vaut jamais 1). Avec 36 cartes, le paquet commence au 6 ; avec 24 cartes, au 9.

[b]Couvrir :[/b] une carte se couvre par une plus forte de la même couleur, ou par n'importe quel [b]atout[/b] (même un petit atout bat un As d'une autre couleur). Un atout ne se couvre que par un atout plus fort. L'atout est la couleur de la carte retournée sous le talon.

[b]Le pli :[/b] l'attaquant pose une carte. Le défenseur (son voisin de gauche) doit la couvrir. Ses [b]deux voisins[/b] sont les attaquants : celui de droite ouvre, puis tous deux peuvent [b]rajouter[/b] des cartes d'un rang déjà sur la table (6 au plus, et jamais plus que le défenseur n'a de cartes). Quand ils ont fini, ils le disent (« J'ai fini d'attaquer »).
• [b]Tout est couvert[/b] et personne ne rajoute : les cartes sont défaussées, le défenseur attaque à son tour.
• [b]Je prends :[/b] le défenseur ramasse toute la table (on peut encore lui donner des cartes) et passe son tour d'attaque.

Après chaque pli, chacun recomplète à 6 cartes (le défenseur en dernier). Talon vide, celui qui n'a plus de carte sort.

[b]Transfert :[/b] tant que rien n'est couvert, le défenseur qui a une carte [b]du même rang[/b] que l'attaque peut la poser : l'attaque passe au joueur suivant, qui doit couvrir toutes les cartes (ou transférer à son tour).

[b]Deux atouts[/b] (par défaut) : une carte cachée est glissée sous l'atout retourné. L'atout retourné est pioché en avant-dernier ; celui qui pioche la carte cachée, la toute dernière, la montre : sa couleur devient le nouvel atout jusqu'à la fin de la partie.

[color=#eef5ef99]Comment jouer : clique une carte pour attaquer ou rajouter. En défense, clique la carte qui couvre ; si elle peut couvrir plusieurs cartes, clique ensuite la carte à couvrir. « J'ai fini d'attaquer » dit que tu ne rajoutes plus rien : le pli ne se termine jamais sans ta validation. Échap ou un nouveau clic sur la carte annule le choix.[/color]"""


const CREDITS_TEXT := """[b]Durak entre amis[/b]
Programmation : LloydHawkeye, avec l'aide de Claude (Anthropic).

[b]Cartes[/b] : « Vector Playing Cards » de Byron Knoll, domaine public, version maintenue par notpeter ([url=https://github.com/notpeter/Vector-Playing-Cards]github.com/notpeter/Vector-Playing-Cards[/url]). Le dos des cartes est propre au jeu.

[b]Sons[/b] : Kenney ([url=https://kenney.nl]kenney.nl[/url]), packs « Casino Audio », « Interface Sounds » et « Music Jingles », licence CC0.

[b]Moteur[/b] : Godot Engine ([url=https://godotengine.org]godotengine.org[/url]), licence MIT.

[b]Jeu en ligne[/b] : Epic Online Services, par l'extension EOSG de 3ddelano ([url=https://github.com/3ddelano/epic-online-services-godot]github.com/3ddelano/epic-online-services-godot[/url]), licence MIT. Connexion anonyme, sans compte Epic ; les messages passent par les relais d'Epic. Epic, Epic Games et Epic Online Services sont des marques d'Epic Games, Inc.

[b]Règles[/b] : rassemblées d'après Pagat (John McLeod), Wikipédia (français et russe), Board Game Arena, Regles.com et d'autres sources (détail dans REGLES.md)."""


func _show_screen(name: String) -> void:
	screen = name
	for k in screens:
		screens[k].visible = k == name


func _toast(text: String) -> void:
	toast_label.text = text
	toast_panel.visible = true
	toast_panel.reset_size()
	toast_panel.position = Vector2((size.x - toast_panel.size.x) / 2.0, size.y - toast_panel.size.y - 24)
	toast_panel.move_to_front()
	var id := Time.get_ticks_msec()
	toast_panel.set_meta("id", id)
	get_tree().create_timer(3.2).timeout.connect(func():
		if toast_panel.get_meta("id") == id:
			toast_panel.visible = false)


# ============================================================================ sons
func _load_sounds() -> void:
	for n in ["place1", "place2", "place3", "draw", "shuffle", "take", "discard", "turn", "error", "win", "lose"]:
		var path := "res://assets/sounds/%s.ogg" % n
		if ResourceLoader.exists(path):
			sounds[n] = load(path)


func _play(name: String, level := 0.7) -> void:
	if autotest:
		return
	if name == "place":
		name = "place%d" % (1 + randi() % 3)
	if not sounds.has(name):
		return
	var p := AudioStreamPlayer.new()
	p.stream = sounds[name]
	p.volume_db = linear_to_db(level)
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


## Taille des cartes : la main suit le réglage, la table un peu moins (elle doit garder 6 paires).
func _set_card_scale() -> void:
	var k := float(CARD_SIZES[card_size][0])
	CW = BASE_CW * k
	TW = BASE_TW * (1.0 + (k - 1.0) * 0.6)


func _apply_card_size() -> void:
	_set_card_scale()
	_save_config()
	if hand_area:
		hand_area.custom_minimum_size = Vector2(0, CW * RATIO + 34)
	if screen == "game" and not game.is_empty():
		_render_felt()
		_render_hand()


## Main triée selon le réglage : par couleur (ordre du serveur), ou par force. Atouts toujours à droite.
func _sorted_hand(hand: Array) -> Array:
	if hand_sort != "rank" or game.is_empty():
		return hand
	var trump := str(game.trump.suit)
	var out := hand.duplicate()
	out.sort_custom(func(a: String, b: String) -> bool:
		var ta := a.right(1) == trump
		var tb := b.right(1) == trump
		if ta != tb:
			return tb
		var ra := RANK_ORDER.find(a.left(a.length() - 1))
		var rb := RANK_ORDER.find(b.left(b.length() - 1))
		if ra != rb:
			return ra < rb
		return "SHCD".find(a.right(1)) < "SHCD".find(b.right(1)))
	return out


## Le volume et la coupure du son passent par le bus principal : ils s'appliquent tout de suite,
## y compris aux sons déjà en train de jouer.
func _apply_audio() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.0001)))
	AudioServer.set_bus_mute(0, muted or volume <= 0.001)


# ============================================================================ réseau
func _quit() -> void:
	# Online prévient les invités et retire l'annonce de la partie avant de quitter.
	Online.quit_game()


func _send(msg: Dictionary) -> void:
	if not Net.send_msg(msg):
		_toast("Pas connecté à la partie : reconnexion en cours…")


## Ligne d'état de l'accueil : connexion à Epic, ou ce qui se passe (recherche d'une partie…).
func _render_home_status() -> void:
	home_status.remove_theme_color_override("font_color")
	home_retry.visible = false
	if online_info != "":
		home_status.text = online_info
		return
	match Online.state:
		"off":
			home_status.text = Online.error + " Tu peux jouer contre des bots."
			home_status.add_theme_color_override("font_color", Color("#ff9a9a"))
		"idle", "starting":
			home_status.text = "Connexion à Epic Online Services…"
		"failed":
			home_status.text = Online.error
			home_status.add_theme_color_override("font_color", Color("#ff9a9a"))
			home_retry.visible = true
		_:
			home_status.text = "Connecté au jeu en ligne (Epic Online Services)."
	if home_games_btn:
		home_games_btn.disabled = not Online.is_ready() or Online.listing


func _on_online_changed() -> void:
	_render_home_status()
	if screen == "lobby":
		_render_lobby_online()
	_check_ad()
	if screen == "home" and Online.is_ready() and games_refresh_at == 0:
		_refresh_games()


func _on_games_listed(list: Array) -> void:
	games = list
	_render_games()


func _refresh_games() -> void:
	games_refresh_at = Time.get_ticks_msec() + GAMES_REFRESH_MS
	if Online.is_ready():
		Online.list_public_async()


func _render_games() -> void:
	Engine.set_meta("wd", "_render_games")
	_clear(home_games)
	if games.is_empty():
		var t := "Aucune partie publique pour l'instant. Crée la tienne !" if Online.is_ready() else "La liste des parties apparaît une fois connecté au jeu en ligne."
		var l := _label(t, 14, MUTED)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		home_games.add_child(l)
		return
	for g in games:
		var row := PanelContainer.new()
		var rs := _sb(Color(1, 1, 1, 0.06), 10, Color(1, 1, 1, 0.1), 1, _flat(PANEL_BG, BG))
		rs.set_content_margin_all(8)
		row.add_theme_stylebox_override("panel", rs)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		row.add_child(h)
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_child(_label("Partie de %s" % str(g.host), 16))
		var details := "%d / %d joueurs · %d cartes%s" % [int(g.players), int(g.seats), int(g.deck), " · transfert" if g.transfer else ""]
		info.add_child(_label(details, 13, MUTED))
		h.add_child(info)
		if str(g.status) == "lobby":
			var b := _button("Rejoindre", func(): _join_online(str(g.code), str(g.owner)))
			_style_button(b, GOLD)
			h.add_child(b)
		else:
			var b2 := _button("Regarder", func(): _join_online(str(g.code), str(g.owner)))
			b2.tooltip_text = "Partie en cours : tu la regardes, et tu peux prendre la place d'un bot."
			h.add_child(b2)
		home_games.add_child(row)


func _on_connected() -> void:
	var hello := {"t": "hello", "name": player_name}
	if client_id != "":
		hello["clientId"] = client_id
	Net.send_msg(hello)


func _on_disconnected() -> void:
	if screen != "home":
		_toast("Connexion perdue, reconnexion…")


func _read_name() -> bool:
	var n := home_name.text.strip_edges().substr(0, 16)
	if n == "":
		_toast("Entre ton nom.")
		home_name.grab_focus()
		return false
	player_name = n
	_save_config()
	return true


## Créer une partie : ce jeu l'héberge, et l'annonce chez Epic dès que son code est connu (publique : dans la liste ;
## privée : trouvée par son code). Les places vides sont prises par des bots.
func _on_create() -> void:
	if online_busy or (not autotest and not _read_name()):
		return
	if hosting and Host.is_running():
		return
	if not autotest:
		online_public = not home_private.button_pressed
		_save_config()
	else:
		online_public = not auto_private
	Net.disconnect_from_server()
	hosting = true
	want_ad = true
	var msg := {"t": "create", "name": player_name}
	if autotest:
		msg["options"] = _auto_create_options()
	pending_msg = msg
	Net.eos_code = ""
	Net.connect_local()
	if not autotest or auto_online:
		_prepare_online_host()


## Ouvre la porte P2P de l'hôte (connexion à Epic d'abord) ; l'annonce suit (_check_ad).
func _prepare_online_host() -> void:
	if not Online.available() or not hosting:
		_render_lobby_online()
		return
	if not await Online.ensure_ready_async():
		_render_lobby_online()
		return
	if not hosting:
		return
	if not Online.host_start():
		_toast(Online.error)
	_check_ad()
	_render_lobby_online()


## La partie hébergée ici a son code : on l'annonce chez Epic.
func _check_ad() -> void:
	if not want_ad or not hosting or room.is_empty() or not room.get("youAreHost", false) or not Online.is_hosting():
		return
	want_ad = false
	Online.advertise(str(room.code), online_public)


func _on_join() -> void:
	if not _read_name():
		return
	var code := home_code.text.strip_edges().to_upper()
	if code.length() != 5:
		_toast("Entre le code de la partie (5 caractères).")
		home_code.grab_focus()
		return
	_join_online(code, "")


## Rejoint la partie en ligne `code` : cherche son hôte chez Epic (sauf s'il est déjà connu, depuis la liste),
## puis s'y connecte en P2P (Net, adresse eos://…).
func _join_online(code: String, owner: String) -> void:
	if online_busy:
		return
	if not autotest and not _read_name():
		return
	if not Online.available():
		_toast(Online.error)
		return
	online_busy = true
	online_info = "Recherche de la partie %s…" % code
	_render_home_status()
	if owner == "":
		var t0 := Time.get_ticks_msec()
		var g := {}
		while true:
			g = await Online.find_code_async(code)
			if not g.has("error") or not g.get("retry", true) or not Online.is_ready() or Time.get_ticks_msec() - t0 > FIND_RETRY_MS:
				break
			await get_tree().create_timer(2.0).timeout
		if g.has("error"):
			online_busy = false
			online_info = ""
			_render_home_status()
			_toast(str(g["error"]))
			if autotest:
				_autotest_finish(1, "partie en ligne introuvable : " + str(g["error"]))
			return
		owner = str(g["owner"])
	online_busy = false
	online_info = "Connexion à la partie %s…" % code
	_render_home_status()
	if autotest:
		print("[autotest] partie en ligne %s trouvée : connexion P2P à son hôte" % code)
	if hosting:
		await _stop_hosting("L'hôte a quitté la partie.")
	hosting = false
	Net.eos_code = code
	pending_msg = {"t": "join", "code": code, "name": player_name}
	join_deadline = Time.get_ticks_msec() + JOIN_TIMEOUT_MS
	Net.connect_to(Net.EOS_SCHEME + owner)


func _on_message(msg: Dictionary) -> void:
	Engine.set_meta("wd", "_on_message" + str(msg.get("t", "")))
	match str(msg.get("t", "")):
		"welcome":
			var was := client_id
			client_id = str(msg.clientId)
			if persist_client_id == was:
				persist_client_id = client_id # identifiant donné par l'hôte (premier lancement)
			if player_name == "" and str(msg.name) != "Joueur":
				player_name = str(msg.name)
				home_name.text = player_name
			_save_config()
			if not pending_msg.is_empty() and msg.get("roomCode") == null:
				Net.send_msg(pending_msg)
			pending_msg = {}
		"state":
			_on_state(msg)
		"chat":
			_add_chat(msg.message)
		"chat_history":
			lobby_chat.clear()
			game_chat.clear()
			for m in msg.messages:
				_add_chat(m, true)
		"error":
			_play("error", 0.4)
			_toast(str(msg.message))
			if str(msg.message) == "Cette session a été ouverte ailleurs.":
				# Une autre fenêtre a repris cette place : on ne se reconnecte pas (les deux se chasseraient sans fin).
				Journal.add("session reprise ailleurs : retour à l'accueil")
				if hosting:
					_stop_hosting("L'hôte a quitté la partie.")
				else:
					Net.disconnect_from_server()
					_reset_to_home()
		"closed":
			# L'hôte a arrêté la partie ou fermé son jeu : retour à l'accueil, sans se reconnecter.
			if hosting:
				return # c'est ce jeu qui arrête
			Net.disconnect_from_server()
			_reset_to_home()
			_toast(str(msg.get("message", "L'hôte a arrêté la partie.")))
			if autotest:
				_autotest_finish(0, "partie arrêtée par l'hôte")
		"left":
			if not hosting:
				Net.disconnect_from_server()
			_reset_to_home()


func _add_chat(m: Dictionary, quiet := false) -> void:
	var line := ""
	if m.get("system", false):
		line = "[i][color=#eef5ef99]%s[/color][/i]" % _bb(str(m.text))
	else:
		line = "[b]%s :[/b] %s" % [_bb(str(m.from)), _bb(str(m.text))]
	for r in [lobby_chat, game_chat]:
		r.append_text(line + "\n")
	if not quiet and not m.get("system", false) and str(m.from) != player_name:
		_play("draw", 0.25)


func _bb(s: String) -> String:
	return s.replace("[", "[lb]")


# ============================================================================ état
func _on_state(msg: Dictionary) -> void:
	Engine.set_meta("wd", "_on_state")
	room = msg.room
	join_deadline = 0
	online_info = ""
	Net.eos_code = str(room.get("code", ""))
	me = msg.me if msg.me is Dictionary else {}
	if str(room.status) == "lobby":
		game = {}
		last_version = 0
		over_state = 0
		over_overlay.visible = false
		_show_screen("lobby")
		_check_ad()
		var j := JSON.stringify(room)
		if j != last_room_json:
			last_room_json = j
			_render_lobby()
		return
	last_room_json = ""
	var g: Dictionary = msg.game
	if int(g.version) < last_version:
		last_version = 0
		over_state = 0
		over_overlay.visible = false
	var prev := game
	var is_new := int(g.version) > last_version
	if is_new:
		_animate_before(prev, g)
	game = g
	_show_screen("game")
	_render_game()
	if is_new:
		_animate_after(g)
	last_version = int(g.version)


# ============================================================================ salon
func _render_lobby() -> void:
	Engine.set_meta("wd", "_render_lobby")
	lobby_code.text = str(room.code)
	lobby_link.text = str(room.code)
	_render_lobby_online()
	_clear(lobby_seats)
	var host: bool = room.youAreHost
	var opts: Dictionary = room.options
	var seats: Array = room.seats
	for i in seats.size():
		var st: Dictionary = seats[i]
		var row := PanelContainer.new()
		var rs := _sb(Color(1, 1, 1, 0.06), 10, GOLD if st.get("isYou", false) else Color(1, 1, 1, 0.1), 2 if st.get("isYou", false) else 1, _flat(PANEL_BG, BG))
		rs.set_content_margin_all(6)
		row.add_theme_stylebox_override("panel", rs)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 8)
		row.add_child(h)
		var num := _label(" %d " % (i + 1), 15, GOLD)
		h.add_child(num)
		var who := ""
		var kind := str(st.kind)
		if kind == "empty":
			who = "Place libre"
		elif kind == "bot":
			who = "%s  (bot)" % st.name
		else:
			who = str(st.name)
			if st.get("isHost", false):
				who += "  · hôte"
			if st.get("isYou", false):
				who += "  · toi"
			if not st.get("connected", true):
				who += "  · absent"
		if int(st.get("fools", 0)) > 0:
			who += "  · durak ×%d" % int(st.fools)
		var wl := _label(who, 15, MUTED if kind == "empty" else TEXT)
		wl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(wl)
		if kind == "empty":
			h.add_child(_button("S'asseoir", func(): _send({"t": "sit", "seat": i})))
			if host:
				h.add_child(_button("+ Bot", func(): _send({"t": "add_bot", "seat": i})))
		elif kind == "bot":
			if host:
				var ob := OptionButton.new()
				for k in BOT_LEVELS.size():
					ob.add_item(BOT_LEVELS[k][1], k)
					if BOT_LEVELS[k][0] == str(st.get("level", "normal")):
						ob.select(k)
				ob.item_selected.connect(func(idx): _send({"t": "bot_level", "seat": i, "level": BOT_LEVELS[idx][0]}))
				h.add_child(ob)
				h.add_child(_button("Retirer", func(): _send({"t": "clear_seat", "seat": i})))
			h.add_child(_button("S'asseoir", func(): _send({"t": "sit", "seat": i})))
		elif host and not st.get("isYou", false):
			h.add_child(_button("Retirer", func(): _send({"t": "clear_seat", "seat": i})))
		lobby_seats.add_child(row)
	var spect: Array = room.spectators
	lobby_spect.text = ("Spectateurs : " + ", ".join(spect)) if spect.size() else ""
	btn_start.disabled = not host
	btn_start.text = "Nouvelle partie" if int(room.gamesPlayed) > 0 else "Lancer la partie"
	_render_options()


## Ligne d'état du salon : la partie est-elle en ligne (annoncée chez Epic) ?
func _render_lobby_online() -> void:
	if room.is_empty():
		return
	lobby_hint.remove_theme_color_override("font_color")
	lobby_retry.visible = false
	lobby_private.visible = hosting
	lobby_private.set_pressed_no_signal(not online_public)
	var red := Color("#ff9a9a")
	if not hosting:
		var host_name := ""
		for st in room.get("seats", []):
			if st.get("isHost", false):
				host_name = str(st.name)
		lobby_hint.text = "Partie en ligne%s. Pour inviter d'autres amis, donne-leur le code." % ((" de %s" % host_name) if host_name != "" else "")
		return
	match Online.state:
		"off":
			lobby_hint.text = Online.error + " Tu peux jouer contre les bots, mais personne ne peut te rejoindre."
			lobby_hint.add_theme_color_override("font_color", red)
		"failed":
			lobby_hint.text = Online.error + " Personne ne peut te rejoindre pour l'instant."
			lobby_hint.add_theme_color_override("font_color", red)
			lobby_retry.visible = true
		"idle", "starting":
			lobby_hint.text = "Connexion à Epic Online Services…"
		_:
			if not Online.is_hosting():
				lobby_hint.text = Online.error if Online.error != "" else "Ouverture de la partie aux joueurs en ligne…"
				lobby_retry.visible = Online.error != ""
			elif not Online.is_advertised():
				lobby_hint.text = "Annonce de la partie chez Epic…"
			elif online_public:
				lobby_hint.text = "En ligne : ta partie est dans la liste des parties publiques. Tes amis peuvent aussi entrer le code dans « Rejoindre »."
			else:
				lobby_hint.text = "En ligne, partie privée : tes amis entrent ce code dans « Rejoindre » sur l'écran d'accueil."


func _option_visible(key: String, o: Dictionary) -> bool:
	var n := int(o.players)
	match key:
		"throwIn":
			return n >= 4
	return true


func _render_options() -> void:
	_clear(lobby_options)
	var o: Dictionary = room.options
	var host: bool = room.youAreHost
	lobby_opt_note.text = "" if host else "  (choisies par l'hôte)"
	for f in OPTION_FIELDS:
		var key: String = f.key
		if not _option_visible(key, o):
			continue
		if f.type == "check":
			var cb := CheckBox.new()
			cb.text = f.label
			cb.button_pressed = bool(o.get(key, false))
			cb.disabled = not host
			cb.toggled.connect(func(on): _send({"t": "options", "options": {key: on}}))
			lobby_options.add_child(cb)
		else:
			var row := HBoxContainer.new()
			var l := _label(f.label, 15)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(l)
			var ob := OptionButton.new()
			ob.disabled = not host
			var vals: Array = []
			for pair in f.values:
				if key == "deck" and int(pair[0]) == 24 and int(o.players) > 3:
					continue
				vals.append(pair[0])
				ob.add_item(pair[1])
				if str(o.get(key)) == str(pair[0]) or (o.get(key) is float and pair[0] is int and int(o.get(key)) == pair[0]):
					ob.select(ob.item_count - 1)
			ob.item_selected.connect(func(idx): _send({"t": "options", "options": {key: vals[idx]}}))
			row.add_child(ob)
			lobby_options.add_child(row)
		if f.has("help"):
			var hl := _label(f.help, 12, MUTED)
			hl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			hl.custom_minimum_size = Vector2(300, 0)
			lobby_options.add_child(hl)


# ============================================================================ partie : outils
func _my_seat() -> int:
	return int(room.yourSeat) if room.get("yourSeat") != null else -1


func _view_seat() -> int:
	return max(_my_seat(), 0)


func _seat_name(s: int) -> String:
	var seats: Array = room.get("seats", [])
	if s >= 0 and s < seats.size() and str(seats[s].get("name", "")) != "":
		return str(seats[s].name)
	return "Place %d" % (s + 1)


func _card_name(c: String) -> String:
	var r := c.substr(0, c.length() - 1)
	return "%s%s" % [RANK_NAMES.get(r, r), SUIT_SYMBOLS.get(c.right(1), "?")]


func _actions() -> Array:
	return me.get("actions", []) if not me.is_empty() else []


func _card_actions(c: String) -> Array:
	var out := []
	for a in _actions():
		if str(a.get("card", "")) == c and str(a.type) in ["attack", "beat", "transfer"]:
			out.append(a)
	return out


func _ints(arr) -> Array:
	var out := []
	for x in arr:
		out.append(int(x))
	return out


func _role(s: int) -> Array:
	var g := game
	if str(g.phase) == "over":
		if g.draw:
			return []
		return ["durak", RED] if g.loser != null and int(g.loser) == s else []
	if g.out[s]:
		return ["sorti", Color("#f3ead8")]
	if s == int(g.defender):
		return ["prend", Color("#e66f6f")] if g.taking else ["défend", Color("#6fb2e6")]
	if s in _attackers():
		return ["a fini", Color("#9bb79f")] if g.table.size() > 0 and g.passed[s] else ["attaque", Color("#e8b44a")]
	return []


## L'attaquant principal et l'autre voisin du défenseur (ou tous, selon l'option).
func _attackers() -> Array:
	var g := game
	if g.get("attackers") is Array and not g.attackers.is_empty():
		return _ints(g.attackers)
	return [int(g.attacker)]


## « Nicolas et Boris attaquent Ivan »
func _attack_text() -> String:
	var names := []
	for a in _attackers():
		names.append(_seat_name(a))
	var who: String = names[0]
	if names.size() > 1:
		who = "%s et %s" % [", ".join(names.slice(0, names.size() - 1)), names[-1]]
	return "%s %s %s" % [who, "attaquent" if names.size() > 1 else "attaque", _seat_name(int(game.defender))]


func _nameplate(s: int) -> Control:
	var g := game
	var p := PanelContainer.new()
	var acting: bool = str(g.phase) == "play" and s in _ints(g.pending)
	var border: Color = GOLD if acting else Color(0, 0, 0, 0)
	var st := _sb(Color(0.04, 0.08, 0.06, 0.82), 14, border, 2, FELT)
	st.content_margin_left = 10
	st.content_margin_right = 10
	st.content_margin_top = 3
	st.content_margin_bottom = 3
	if acting:
		st.shadow_color = Color(GOLD, 0.6)
		st.shadow_size = 8
	p.add_theme_stylebox_override("panel", st)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	p.add_child(h)
	h.add_child(_label(_seat_name(s), 15))
	var seats: Array = room.seats
	var info: Dictionary = seats[s] if s < seats.size() else {}
	if str(info.get("kind", "")) == "bot":
		h.add_child(_label("bot", 12, MUTED))
	elif not info.get("connected", true):
		h.add_child(_label("absent · pilote auto" if info.get("autopilot", false) else "absent", 12, Color("#ff9a9a")))
	var role := _role(s)
	if role.size():
		h.add_child(_badge(str(role[0]), role[1]))
	return p


func _badge(text: String, col: Color) -> Control:
	var rp := PanelContainer.new()
	var rs := _sb(col, 8)
	rs.content_margin_left = 6
	rs.content_margin_right = 6
	rp.add_theme_stylebox_override("panel", rs)
	rp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rp.add_child(_label(text.to_upper(), 11, Color.WHITE if text == "durak" else Color("#1d1408")))
	return rp


## Vide un nœud : ses enfants le quittent tout de suite (libérés ensuite). Avec queue_free seul, ils resteraient
## jusqu'à la fin de l'image et compteraient encore dans la taille des conteneurs.
func _clear(n: Node) -> void:
	for c in n.get_children():
		n.remove_child(c)
		c.queue_free()


func _new_card(c: String, w: float, interactive := false) -> CardView:
	var cv: CardView = CardView.new()
	cv.setup(c, w, interactive)
	return cv


# ============================================================================ partie : rendu
func _render_game() -> void:
	Engine.set_meta("wd", "_render_game")
	var g := game
	game_code.text = str(room.code)
	var parts := ["%d cartes" % int(g.options.deck), "transfert" if g.options.get("transfer", false) else "sans transfert"]
	if str(g.options.throwIn) == "neighbours" and int(g.players) >= 4:
		parts.append("attaque par les voisins")
	if g.options.get("twoTrumps", false):
		parts.append("deux atouts")
	game_info.text = " · ".join(parts)
	_render_felt()
	_render_hand()
	_render_side()
	_render_over()


func _render_felt() -> void:
	Engine.set_meta("wd", "_render_felt")
	_clear(opp_layer)
	_clear(center_layer)
	seat_points.clear()
	table_views.clear()
	var g := game
	var W := felt.size.x
	var H := felt.size.y
	var n := int(g.players)
	var my := _my_seat()
	var opp_rects := [] # place prise par chaque adversaire (la table ne doit pas passer dessus)
	# Adversaires
	for s in n:
		if s == my:
			continue
		var rel := (s - _view_seat() + n) % n
		if rel == 0:
			continue
		var spot: Array = SEAT_SPOTS[n][rel - 1]
		var cx: float = W * float(spot[0]) / 100.0
		var top: float = H * float(spot[1]) / 100.0
		var block := Control.new()
		block.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var small := 0.72 if n <= 4 else 0.56
		var fw := TW * small / 0.45
		var fh := TW * small * RATIO + 6
		block.position = Vector2(cx - 110, top)
		block.size = Vector2(220, fh + 34)
		opp_layer.add_child(block)
		opp_rects.append(Rect2(block.position, block.size))
		var count := int(g.handCounts[s])
		var shown := mini(count, 8)
		for k in shown:
			var cv := _new_card("", TW * small)
			var t := (float(k) / (shown - 1) - 0.5) if shown > 1 else 0.0
			cv.pivot_offset = Vector2(cv.size.x / 2, cv.size.y * 1.2)
			cv.rotation = deg_to_rad(t * 40.0)
			cv.position = Vector2(110 - cv.size.x / 2, 4)
			block.add_child(cv)
		if count > 0:
			var badge := PanelContainer.new()
			var bs := _sb(Color.WHITE, 10)
			bs.content_margin_left = 6
			bs.content_margin_right = 6
			badge.add_theme_stylebox_override("panel", bs)
			badge.add_child(_label(str(count), 13, Color("#1d1408")))
			badge.position = Vector2(110 + fw / 2 - 18, -2)
			block.add_child(badge)
		var plate := _nameplate(s)
		block.add_child(plate)
		plate.reset_size()
		plate.position = Vector2(110 - plate.size.x / 2, fh + 2)
		plate.resized.connect(func(): plate.position.x = 110 - plate.size.x / 2)
		seat_points[s] = Vector2(cx, top + fh / 2)
	seat_points[my] = Vector2(W / 2, H + 60)
	# Rangée du centre : talon, table, défausse
	var row_w := minf(W * 0.74, 920.0)
	var x0 := (W - row_w) / 2
	var cy := H * (0.6 if g.table.size() > 3 else 0.63)
	var th := TW * RATIO
	# L'atout a sa propre zone, en bas à gauche du tapis, à part du talon.
	var zone_right := _render_trump_zone(g, H)
	# Talon (dos seulement), jamais par-dessus la zone de l'atout
	var deck_x := maxf(x0, zone_right + 18)
	var talon := int(g.talonCount)
	var backs := mini(talon, 6)
	for k in backs:
		var bc := _new_card("", TW)
		bc.position = Vector2(deck_x - k * 1.5, cy - th / 2 - k * 1.5)
		center_layer.add_child(bc)
	if backs == 0:
		var empty := Panel.new()
		var es := _sb(Color(0, 0, 0, 0.12), 8, Color(1, 1, 1, 0.25), 2, FELT)
		empty.add_theme_stylebox_override("panel", es)
		empty.position = Vector2(deck_x, cy - th / 2)
		empty.size = Vector2(TW, th)
		empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
		center_layer.add_child(empty)
	var tcount := _label("Talon : %d" % talon if talon > 0 else "Talon vide", 13, MUTED)
	tcount.position = Vector2(deck_x, cy + th / 2 + 4)
	center_layer.add_child(tcount)
	# Défausse
	var disc_x := x0 + row_w - TW * 1.4
	var dn := mini(ceili(int(g.discardCount) / 4.0), 6)
	for k in dn:
		var dc := _new_card("", TW)
		dc.rotation = deg_to_rad(((k * 47) % 30) - 15)
		dc.position = Vector2(disc_x, cy - th / 2)
		center_layer.add_child(dc)
	if int(g.discardCount) > 0:
		var dl := _label("Défausse : %d" % int(g.discardCount), 13, MUTED)
		dl.position = Vector2(disc_x, cy + th / 2 + 4)
		center_layer.add_child(dl)
	seat_points["discard"] = Vector2(disc_x + TW / 2, cy)
	# Table
	var tx0 := x0 + TW * 1.75
	var tx1 := disc_x - TW * 0.25
	var gap := 18.0
	var items: Array = g.table.duplicate()
	var acts := _actions()
	var targets := []
	var transfer_act = null
	if selected != "":
		for a in acts:
			if str(a.get("card", "")) == selected and str(a.type) == "beat":
				targets.append(int(a.index))
			if str(a.get("card", "")) == selected and str(a.type) == "transfer":
				transfer_act = a
	var slots := items.size() + (1 if transfer_act != null else 0)
	# Bande libre pour la table : sous les adversaires du haut, au-dessus du bord du tapis.
	var band_top := 8.0
	for rc in opp_rects:
		if rc.position.x < tx1 and rc.end.x > tx0:
			band_top = maxf(band_top, rc.end.y + 4)
	var band_bottom := H - 38.0 # place pour « n / 6 cartes » au-dessus du bord du tapis
	# Grandes cartes : celles de la table rétrécissent si elles ne tiennent pas dans la bande.
	var tw := TW
	var pw := 0.0
	var ph := 0.0
	var per_row := 1
	var rows := 1
	var block_h := 0.0
	for _attempt in 8:
		pw = tw * 1.28
		ph = tw * RATIO * 1.26
		per_row = maxi(1, int((tx1 - tx0 + gap) / (pw + gap)))
		rows = ceili(float(slots) / per_row) if slots > 0 else 1
		block_h = rows * ph + (rows - 1) * 10
		if block_h <= band_bottom - band_top or tw <= TW * 0.62:
			break
		tw *= 0.93
	var start_y := clampf(cy - block_h / 2, band_top, maxf(band_top, band_bottom - block_h))
	for i in slots:
		var r := i / per_row
		var in_row := mini(per_row, slots - r * per_row)
		var row_width := in_row * pw + (in_row - 1) * gap
		var px := (tx0 + tx1) / 2 - row_width / 2 + (i % per_row) * (pw + gap)
		var py := start_y + r * (ph + 10)
		if i >= items.size():
			var slot := _transfer_slot(transfer_act, tw)
			slot.position = Vector2(px, py)
			center_layer.add_child(slot)
			continue
		var p: Dictionary = items[i]
		var interactive := i in targets
		var a := _new_card(str(p.a), tw, interactive)
		a.position = Vector2(px, py)
		a.set_meta("index", i)
		if interactive:
			a.target = true
			a.hover_lift = false
			var key := "beat|%d|%s" % [i, selected]
			a.clicked.connect(func(_c): _do_act(key))
		center_layer.add_child(a)
		table_views.append(a)
		if p.d != null:
			var d := _new_card(str(p.d), tw)
			d.position = Vector2(px + tw * 0.26, py + tw * 0.36)
			d.rotation = deg_to_rad(8)
			center_layer.add_child(d)
			table_views.append(d)
	if items.is_empty() and str(g.phase) == "play":
		var e := _label(_attack_text(), 16, Color(1, 1, 1, 0.55))
		e.position = Vector2((tx0 + tx1) / 2 - 110, cy - 10)
		e.size = Vector2(220, 20)
		e.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		center_layer.add_child(e)
	elif str(g.phase) == "play":
		var lim := _label("%d / %d cartes" % [items.size(), int(g.limit)], 13, Color(1, 1, 1, 0.6))
		lim.position = Vector2((tx0 + tx1) / 2 - 60, start_y + rows * ph + (rows - 1) * 10 + 2)
		lim.size = Vector2(120, 18)
		lim.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		center_layer.add_child(lim)
	banner.position = Vector2((W - banner.size.x) / 2, H * 0.24)


func _render_trump_zone(g: Dictionary, H: float) -> float:
	Engine.set_meta("wd", "_render_trump_zone")
	var tr: Dictionary = g.trump
	var suit := str(tr.suit)
	var cw := TW * 0.75
	var box := PanelContainer.new()
	var bs := _sb(Color(0, 0, 0, 0.22), 12, Color(GOLD, 0.55), 1, FELT)
	bs.set_content_margin_all(8)
	box.add_theme_stylebox_override("panel", bs)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 4)
	box.add_child(v)
	var head := _label("Atout %s %s" % [SUIT_SYMBOLS[suit], SUIT_NAMES[suit]], 15, Color("#ff9a9a") if suit in ["H", "D"] else TEXT)
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(head)
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(cw, cw * RATIO)
	var card := _new_card(str(tr.card), cw)
	if not tr.inTalon and not tr.get("hiddenPending", false):
		card.modulate = Color(1, 1, 1, 0.45)
	holder.add_child(card)
	v.add_child(holder)
	var note := ""
	if tr.get("hiddenPending", false):
		note = "2e atout caché\nau fond du talon" if tr.inTalon else "Le 2e atout est la\ndernière carte du talon"
	elif tr.get("firstSuit") != null and str(tr.firstSuit) != suit:
		note = "Ancien atout : %s" % SUIT_SYMBOLS[str(tr.firstSuit)]
	else:
		note = "Dernière carte\ndu talon" if tr.inTalon else "Déjà piochée"
	var nl := _label(note, 11, MUTED)
	nl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(nl)
	center_layer.add_child(box)
	box.custom_minimum_size = Vector2(maxf(cw + 16, head.get_minimum_size().x + 20), 0)
	box.reset_size()
	box.position = Vector2(14, H - box.size.y - 14)
	return 14 + box.size.x


func _transfer_slot(act: Dictionary, tw: float) -> Control:
	var b := Button.new()
	b.text = "Transférer\nà %s" % _seat_name(int(act.to))
	b.custom_minimum_size = Vector2(tw, tw * RATIO)
	b.size = b.custom_minimum_size
	var st := _sb(Color(0, 0, 0, 0.25), 8, GOLD, 3, FELT)
	b.add_theme_stylebox_override("normal", st)
	var sh := st.duplicate() as StyleBoxFlat
	sh.bg_color = _flat(Color(GOLD, 0.25), FELT)
	b.add_theme_stylebox_override("hover", sh)
	b.add_theme_font_size_override("font_size", 13)
	b.pressed.connect(func(): _do_act(str(act.key)))
	return b


func _render_hand() -> void:
	Engine.set_meta("wd", "_render_hand")
	_clear(hand_area)
	_clear(me_plate_box)
	var s := _my_seat()
	if s >= 0:
		me_plate_box.add_child(_nameplate(s))
	if me.is_empty():
		hint_label.text = "Tu regardes la partie." if s < 0 else ""
		_clear(action_box)
		pass_btn = null
		return
	var hand: Array = _sorted_hand(me.hand)
	if selected != "" and (not selected in hand or _card_actions(selected).is_empty()):
		selected = ""
	var any_card_act := false
	for a in _actions():
		if str(a.type) in ["attack", "beat", "transfer"]:
			any_card_act = true
	var n := hand.size()
	var W := hand_area.size.x
	# Grosse main : deux rangées de cartes plus petites, qui se chevauchent (les coins restent lisibles).
	var two_rows := n > 14
	var cw := CW * 0.8 if two_rows else CW
	var half := ceili(n / 2.0)
	var rows: Array = [hand.slice(0, half), hand.slice(half)] if two_rows else [hand]
	var placed := []
	for ri in rows.size():
		var row: Array = rows[ri]
		var m := row.size()
		var step := cw + 6.0
		if m > 1:
			step = minf(cw + 6.0, (W - 40 - cw) / (m - 1))
		var x := (W - (cw + step * (m - 1))) / 2
		var y := (2.0 + ri * cw * 0.7) if two_rows else 24.0
		for i in m:
			placed.append([row[i], Vector2(x + i * step, y)])
	for pl in placed:
		var c: String = pl[0]
		var cv := _new_card(c, cw, true)
		cv.position = pl[1]
		var ca := _card_actions(c)
		cv.playable = ca.size() > 0
		cv.dimmed = any_card_act and ca.is_empty()
		cv.selected = selected == c
		cv.clicked.connect(_on_card_clicked)
		cv.hovered.connect(_on_card_hovered)
		hand_area.add_child(cv)
	_render_buttons()
	_render_hint()


func _on_card_hovered(c: String, inside: bool) -> void:
	if selected != "":
		return
	var idx := []
	for a in _actions():
		if str(a.get("card", "")) == c and str(a.type) == "beat":
			idx.append(int(a.index))
	for v in table_views:
		if v.has_meta("index"):
			v.preview = inside and int(v.get_meta("index")) in idx


func _on_card_clicked(c: String) -> void:
	Engine.set_meta("wd", "_on_card_clicked")
	var ca := _card_actions(c)
	if ca.is_empty():
		return
	if selected == c:
		selected = ""
		_render_felt()
		_render_hand()
		return
	if ca.size() == 1:
		_do_act(str(ca[0].key))
		return
	selected = c
	_render_felt()
	_render_hand()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if rules_overlay.visible or credits_overlay.visible or options_overlay.visible:
			rules_overlay.visible = false
			credits_overlay.visible = false
			options_overlay.visible = false
		elif pause_overlay.visible:
			pause_overlay.visible = false
		elif selected != "":
			selected = ""
			_render_felt()
			_render_hand()
		elif screen in ["game", "lobby"]:
			_open_pause()


func _do_act(key: String) -> void:
	selected = ""
	_send({"t": "act", "key": key})


func _render_buttons() -> void:
	Engine.set_meta("wd", "_render_buttons")
	_clear(action_box)
	pass_btn = null
	for a in _actions():
		var t := str(a.type)
		var key := str(a.key)
		if t == "take":
			var b := _button("Je prends", func(): _do_act(key))
			_style_button(b, RED, Color.WHITE)
			action_box.add_child(b)
		elif t == "pass":
			pass_btn = _button(str(a.get("label", "J'ai fini")), func(): _do_act(key))
			_style_button(pass_btn, GREEN, Color.WHITE)
			pass_btn.tooltip_text = "Je ne rajoute plus rien : le pli peut se terminer"
			action_box.add_child(pass_btn)
	if pass_btn == null:
		pass_since_ms = -1
	elif pass_since_ms < 0:
		pass_since_ms = Time.get_ticks_msec()


func _process(delta: float) -> void:
	wd_beat = Time.get_ticks_msec()
	Engine.set_meta("wd", "_process")
	if felt_dirty or hand_dirty:
		var redo_felt := felt_dirty
		var redo_hand := hand_dirty
		felt_dirty = false
		hand_dirty = false
		if screen == "game" and not game.is_empty():
			if redo_felt:
				_render_felt()
			if redo_hand:
				_render_hand()
	# Rappel discret si le pli attend ma validation depuis 20 s (jamais de validation à ma place).
	if pass_since_ms > 0 and Time.get_ticks_msec() - pass_since_ms > 20000:
		pass_since_ms = Time.get_ticks_msec() + 10000
		_play("turn", 0.4)
		if is_instance_valid(pass_btn):
			var tw := pass_btn.create_tween().set_loops(3)
			tw.tween_property(pass_btn, "modulate", Color(1.4, 1.4, 1.0), 0.35)
			tw.tween_property(pass_btn, "modulate", Color.WHITE, 0.35)
	var now := Time.get_ticks_msec()
	if instance_file != "" and now >= instance_touch_at:
		_touch_instance_file()
	if screen == "home" and games_refresh_at > 0 and now >= games_refresh_at and Online.is_ready() and not autotest:
		_refresh_games()
	if join_deadline > 0 and now > join_deadline and room.is_empty():
		# L'hôte reste injoignable (son jeu est fermé, ou la connexion passe mal).
		join_deadline = 0
		online_info = ""
		Net.disconnect_from_server()
		_render_home_status()
		_toast("Impossible de joindre l'hôte de la partie. Réessaie dans un moment.")
		if autotest:
			_autotest_finish(1, "hôte injoignable")
	if autotest:
		_autotest_lobby()
		_autotest_step(delta)
	Engine.set_meta("wd", "fin de _process (main)")


func _render_hint() -> void:
	Engine.set_meta("wd", "_render_hint")
	var g := game
	var s := _my_seat()
	var acts := _actions()
	var text := ""
	var urgent := false
	var has := func(t: String) -> bool:
		for a in acts:
			if str(a.type) == t:
				return true
		return false
	if str(g.phase) == "over":
		text = "Partie terminée."
	elif g.out[s]:
		text = "Tu n'as plus de cartes : tu es sorti du jeu !"
	elif s == int(g.defender) and g.table.size() > 0 and not g.taking:
		var open := 0
		for p in g.table:
			if p.d == null:
				open += 1
		if open > 0:
			urgent = true
			if selected != "":
				text = "Clique la carte à couvrir avec %s." % _card_name(selected)
			else:
				text = "À toi de défendre : couvre %s%s ou prends." % ["les %d cartes" % open if open > 1 else "la carte", ", transfère" if has.call("transfer") else ""]
		else:
			text = "Tout est couvert. Les autres peuvent encore rajouter…"
	elif s == int(g.defender) and g.taking:
		text = "Tu prends. Les autres peuvent encore te donner des cartes."
	elif s == int(g.attacker) and g.table.is_empty():
		text = "À toi d'attaquer %s : pose une carte." % _seat_name(int(g.defender))
		urgent = true
	elif g.table.is_empty() and s in _attackers():
		text = "Tu attaques aussi %s : tu pourras rajouter dès que %s aura posé." % [_seat_name(int(g.defender)), _seat_name(int(g.attacker))]
	elif has.call("attack"):
		var ranks := []
		for a in acts:
			if str(a.type) == "attack":
				var r: String = str(a.card).substr(0, str(a.card).length() - 1)
				if not r in ranks:
					ranks.append(r)
		var rs := ", ".join(ranks)
		text = ("%s prend : tu peux lui donner des %s." % [_seat_name(int(g.defender)), rs]) if g.taking else "Tu peux rajouter : %s." % rs
		if has.call("pass"):
			text += " Sinon, valide la fin de ton attaque."
			urgent = true
	elif has.call("pass"):
		text = ("%s prend. Tu n'as rien à lui donner : valide." % _seat_name(int(g.defender))) if g.taking else "Tout est couvert. Tu n'as rien à rajouter : valide la fin de ton attaque."
		urgent = true
	elif g.table.size() > 0 and not g.taking:
		text = "%s défend…" % _seat_name(int(g.defender))
	elif g.table.size() > 0:
		text = "%s prend…" % _seat_name(int(g.defender))
	else:
		text = _attack_text() + "…"
	hint_label.text = text
	hint_label.add_theme_color_override("font_color", GOLD_LIGHT if urgent else TEXT)


func _render_side() -> void:
	Engine.set_meta("wd", "_render_side")
	_clear(side_players)
	var g := game
	var seats: Array = room.seats
	var my := _my_seat()
	var base := _flat(PANEL_BG, BG)
	for s in int(g.players):
		var acting: bool = str(g.phase) == "play" and s in _ints(g.pending)
		var row := PanelContainer.new()
		var rs := _sb(Color(GOLD, 0.1) if s == my else Color(1, 1, 1, 0.05), 8, GOLD if acting else Color(1, 1, 1, 0.08), 1, base)
		rs.content_margin_left = 8
		rs.content_margin_right = 8
		rs.content_margin_top = 4
		rs.content_margin_bottom = 4
		row.add_theme_stylebox_override("panel", rs)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 6)
		row.add_child(h)
		var nl := _label(_seat_name(s) + (" (toi)" if s == my else ""), 14, GOLD_LIGHT if s == my else TEXT)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nl.clip_text = true
		h.add_child(nl)
		var role := _role(s)
		if role.size():
			h.add_child(_badge(str(role[0]), role[1]))
		var f := int(seats[s].get("fools", 0)) if s < seats.size() else 0
		if f > 0:
			var fl := _label("durak ×%d" % f, 12, Color("#ff9a9a"))
			fl.tooltip_text = "Nombre de parties perdues"
			fl.mouse_filter = Control.MOUSE_FILTER_PASS
			h.add_child(fl)
		var cnt := _label("—" if g.out[s] else str(int(g.handCounts[s])), 15, MUTED if g.out[s] else TEXT)
		cnt.custom_minimum_size = Vector2(26, 0)
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		h.add_child(cnt)
		side_players.add_child(row)
	log_text.clear()
	var entries: Array = g.log
	var first := maxi(0, entries.size() - 30)
	for i in range(first, entries.size()):
		var e: Dictionary = entries[i]
		var t := str(e.text)
		# Un nouveau pli commence : petit espace avant.
		if i > first and (t.find(" attaque ") >= 0 and t.find(" : ") >= 0 or t.find(" distribue") >= 0):
			log_text.append_text("[font_size=6] [/font_size]\n")
		log_text.append_text(_log_line(e, my) + "\n")


var _card_re_red := RegEx.create_from_string("((?:10|[2-9]|Valet|Dame|Roi|As)[♥♦])")
var _card_re_black := RegEx.create_from_string("((?:10|[2-9]|Valet|Dame|Roi|As)[♠♣])")


## Une ligne du journal : cartes en gras (rouges pour cœur et carreau), mes coups marqués d'un
## trait doré, les messages de la table en gris.
func _log_line(e: Dictionary, my: int) -> String:
	var t := _bb(str(e.text))
	t = _card_re_red.sub(t, "[color=#ff9a9a][b]$1[/b][/color]", true)
	t = _card_re_black.sub(t, "[b]$1[/b]", true)
	if e.seat == null:
		return "[color=#eef5ef99][i]%s[/i][/color]" % t
	if int(e.seat) == my:
		return "[color=#f3c44f]▌[/color] %s" % t
	return "[color=#00000000]▌[/color] [color=#eef5efd0]%s[/color]" % t


func _render_over() -> void:
	Engine.set_meta("wd", "_render_over")
	var g := game
	if str(g.phase) != "over" or str(room.status) != "finished":
		over_overlay.visible = false
		return
	if over_state == 2:
		return
	var s := _my_seat()
	var title := ""
	var text := ""
	var lost := false
	if g.draw:
		title = "Égalité !"
		text = "Les dernières mains se sont vidées ensemble : personne ne perd."
	else:
		lost = int(g.loser) == s
		title = "Tu es le durak !" if lost else "%s est le durak !" % _seat_name(int(g.loser))
		if s >= 0 and not lost:
			text = "Bien joué, tu t'en es sorti."
	over_title.text = title
	over_text.text = text
	_clear(over_scores)
	var seats: Array = room.seats
	for i in seats.size():
		var h := HBoxContainer.new()
		var l := _label(_seat_name(i), 15)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(l)
		h.add_child(_label("durak ×%d" % int(seats[i].get("fools", 0)), 15, Color("#ff9a9a")))
		over_scores.add_child(h)
	_clear(over_buttons)
	if room.youAreHost:
		var rv := _button("Revanche", func(): _send({"t": "start"}))
		_style_button(rv, GOLD)
		over_buttons.add_child(rv)
		over_buttons.add_child(_button("Retour au salon", func(): _send({"t": "to_lobby"})))
	else:
		over_buttons.add_child(_label("L'hôte peut lancer la revanche.", 14, MUTED))
	over_buttons.add_child(_button("Voir la table", func():
		over_state = 2
		over_overlay.visible = false))
	if over_state == 0:
		over_state = 1
		get_tree().create_timer(0.9).timeout.connect(func():
			if over_state == 1 and str(game.get("phase", "")) == "over":
				over_overlay.visible = true)
		get_tree().create_timer(0.6).timeout.connect(func(): _play("lose" if lost else "win", 0.6))
	else:
		over_overlay.visible = true


func _on_quit_game() -> void:
	_leave_game()


# ============================================================================ animations
func _animate_before(prev: Dictionary, g: Dictionary) -> void:
	Engine.set_meta("wd", "_animate_before")
	if prev.is_empty():
		return
	var end = null
	for e in g.get("events", []):
		if str(e.type) in ["discard", "take"]:
			end = e
	if end == null:
		return
	var dest: Vector2 = seat_points.get("discard", Vector2.ZERO) if str(end.type) == "discard" else seat_points.get(int(end.seat), Vector2.ZERO)
	for v in table_views:
		if not is_instance_valid(v):
			continue
		var ghost := _new_card(v.card, TW)
		ghost.position = v.position
		ghost.rotation = v.rotation
		fx_layer.add_child(ghost)
		var tw := ghost.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(ghost, "position", dest - ghost.size / 2, 0.5)
		tw.tween_property(ghost, "scale", Vector2(0.6, 0.6), 0.5)
		tw.tween_property(ghost, "modulate:a", 0.0, 0.5)
		tw.chain().tween_callback(ghost.queue_free)
	_play("discard" if str(end.type) == "discard" else "take", 0.6)


func _animate_after(g: Dictionary) -> void:
	Engine.set_meta("wd", "_animate_after")
	var my := _my_seat()
	for e in g.get("events", []):
		var t := str(e.type)
		if t in ["attack", "beat", "transfer"]:
			for v in table_views:
				if is_instance_valid(v) and v.card == str(e.card):
					var to: Vector2 = v.position
					var from: Vector2 = seat_points.get(int(e.seat), to) - v.size / 2
					v.position = from
					v.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).tween_property(v, "position", to, 0.4)
			_play("place", 0.7)
		if t == "transfer":
			_banner("%s transfère l'attaque à %s !" % [_seat_name(int(e.seat)), _seat_name(int(e.to))])
		elif t == "taking":
			_banner("%s prend !" % _seat_name(int(e.seat)))
		elif t == "trump_change":
			var ns := str(e.card).right(1)
			if e.get("same", false):
				_banner("%s pioche la carte cachée : l'atout reste %s %s" % [_seat_name(int(e.seat)), SUIT_SYMBOLS[ns], SUIT_NAMES[ns]])
			else:
				_banner("%s pioche la carte cachée : nouvel atout %s %s !" % [_seat_name(int(e.seat)), SUIT_SYMBOLS[ns], SUIT_NAMES[ns]])
			_play("shuffle", 0.5)
		elif t == "out" and int(e.seat) != my:
			_banner("%s n'a plus de cartes !" % _seat_name(int(e.seat)))
		elif t == "draw" and int(e.seat) == my:
			get_tree().create_timer(0.3).timeout.connect(func(): _play("draw", 0.5))
		elif t == "deal":
			_play("shuffle", 0.6)
			var suit := str(e.trump).right(1)
			var who := ""
			if g.get("reveal") != null:
				who = " · %s a le plus petit atout (%s)" % [_seat_name(int(g.reveal.seat)), _card_name(str(g.reveal.card))]
			_banner("Nouvelle donne · atout %s %s%s" % [SUIT_SYMBOLS[suit], SUIT_NAMES[suit], who])
	var acting: bool = str(g.phase) == "play" and my >= 0 and ((my == int(g.defender) and not g.taking and _has_open(g)) or (my == int(g.attacker) and g.table.is_empty()))
	if acting and not was_acting:
		_play("turn", 0.5)
		if not get_window().has_focus():
			DisplayServer.window_request_attention()
	was_acting = acting


func _has_open(g: Dictionary) -> bool:
	for p in g.table:
		if p.d == null:
			return true
	return false


func _banner(text: String) -> void:
	banner_label.text = text
	banner.visible = true
	banner.reset_size()
	banner.position = Vector2((felt.size.x - banner.size.x) / 2, felt.size.y * 0.24)
	banner.modulate.a = 0.0
	var id := Time.get_ticks_msec()
	banner.set_meta("id", id)
	var tw := banner.create_tween()
	tw.tween_property(banner, "modulate:a", 1.0, 0.2)
	tw.tween_interval(2.0)
	tw.tween_property(banner, "modulate:a", 0.0, 0.4)
	tw.tween_callback(func():
		if banner.get_meta("id") == id:
			banner.visible = false)


# ============================================================================ test automatique
func _auto_create_options() -> Dictionary:
	var opts := {"players": auto_players}
	if auto_options != "":
		for o in auto_options.split(","):
			if o == "podkidnoy":
				opts["transfer"] = false
			elif o == "all":
				opts["throwIn"] = "all"
			elif o == "deck36":
				opts["deck"] = 36
			elif o == "oneTrump":
				opts["twoTrumps"] = false
			elif o == "firstBoutFive":
				opts[o] = true
	return opts


## Salon de l'hôte : partie annoncée (--online), invités arrivés (--guests), puis lancement.
func _autotest_lobby() -> void:
	if screen != "lobby" or room.is_empty() or not room.get("youAreHost", false) or auto_started or not hosting:
		return
	if auto_online:
		if not Online.is_advertised():
			return
		if not auto_code_printed:
			auto_code_printed = true
			print("[autotest] partie en ligne : %s (%s)" % [str(room.code), "privée" if auto_private else "publique"])
			_shot("0-salon-en-ligne")
			if auto_leave_lobby:
				auto_started = true
				_leave_game()
				get_tree().create_timer(3.0).timeout.connect(_check_left_lobby)
				return
	var humans := 0
	for st in room.get("seats", []):
		if str(st.kind) == "human" and st.get("connected", false):
			humans += 1
	if humans < 1 + auto_guests:
		return
	auto_started = true
	get_tree().create_timer(1.0).timeout.connect(func():
		_shot("1-salon")
		_send({"t": "start"}))



## Joue tout seul en passant par les mêmes fonctions que la souris, et prend des captures.
func _autotest_step(delta: float) -> void:
	Engine.set_meta("wd", "_autotest_step")
	auto_timer += delta
	if screen != "game" or game.is_empty() or auto_timer < 0.45:
		return
	auto_timer = 0.0
	var g := game
	if str(g.phase) == "over":
		if auto_soak > 0:
			# Endurance : l'hôte relance une revanche, l'invité attend la suivante.
			if not auto_restart and str(room.get("status", "")) == "finished":
				auto_restart = true
				auto_games += 1
				if room.get("youAreHost", false):
					get_tree().create_timer(1.5).timeout.connect(func():
						auto_restart = false
						_send({"t": "start"}))
			return
		if not shots_taken.has("5-fin") and over_overlay.visible:
			_shot("5-fin")
			get_tree().create_timer(0.5).timeout.connect(func(): _autotest_finish(0, "partie terminée"))
		return
	auto_restart = false
	if not shots_taken.has("6-nouvel-atout") and g.trump.get("firstSuit") != null and str(g.trump.firstSuit) != str(g.trump.suit):
		_shot("6-nouvel-atout")
		return
	if not shots_taken.has("2-debut") and int(g.version) >= 3:
		_shot("2-debut")
		return
	if shots_taken.has("2-debut") and not shots_taken.has("8-menu"):
		_open_pause()
		_shot("8-menu")
		return
	if shots_taken.has("8-menu") and not shots_taken.has("9-options"):
		_open_options()
		_shot("9-options")
		return
	if shots_taken.has("9-options") and not shots_taken.has("10-regles"):
		options_overlay.visible = false
		pause_overlay.visible = false
		rules_overlay.visible = true
		_shot("10-regles")
		return
	if pause_overlay.visible or options_overlay.visible or rules_overlay.visible:
		pause_overlay.visible = false
		options_overlay.visible = false
		rules_overlay.visible = false
		return
	if not shots_taken.has("4-milieu") and (g.table.size() >= 4 or (int(g.version) >= 80 and g.table.size() >= 2)):
		_shot("4-milieu")
		return
	var acts := _actions()
	if auto_take:
		var hn: int = me.get("hand", []).size()
		if hn >= 20 and not shots_taken.has("7-main-pleine"):
			_shot("7-main-pleine")
			return
		for a in acts:
			if str(a.type) == "take":
				_do_act(str(a.key))
				return
		if g.table.is_empty():
			for c in me.get("hand", []):
				if _card_actions(c).size() > 0:
					_on_card_clicked(c)
					return
		for a in acts:
			if str(a.type) == "pass":
				_do_act(str(a.key))
				return
		return
	if selected != "":
		if not shots_taken.has("3-choix-cible"):
			_shot("3-choix-cible")
			return
		for a in acts:
			if str(a.get("card", "")) == selected and str(a.type) == "beat":
				_do_act(str(a.key))
				return
	var cards := []
	for c in me.get("hand", []):
		if _card_actions(c).size() > 0:
			cards.append(c)
	if cards.size() > 0 and randf() < 0.85:
		# Préférer une carte qui a plusieurs cibles, pour tester le choix de la cible.
		for c in cards:
			if _card_actions(c).size() > 1 and not shots_taken.has("3-choix-cible"):
				_on_card_clicked(c)
				return
		_on_card_clicked(cards[randi() % cards.size()])
		return
	for a in acts:
		if str(a.type) == "pass":
			_do_act(str(a.key))
			return
	for a in acts:
		if str(a.type) == "take":
			_do_act(str(a.key))
			return


func _shot(name: String) -> void:
	shots_taken[name] = true
	if shots_dir == "":
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(shots_dir.path_join(name + ".png"))
	print("capture : ", name)


## Chien de garde (fil à part) : le jeu ne passe plus dans _process depuis 5 s ? On écrit la dernière étape.
func _watchdog() -> void:
	var reported := 0
	while not wd_stop:
		OS.delay_msec(500)
		var idle := Time.get_ticks_msec() - wd_beat
		if idle > 5000 and Time.get_ticks_msec() - reported > 10000:
			reported = Time.get_ticks_msec()
			print("[gel] jeu figé depuis %d s, dernière étape : %s" % [idle / 1000, str(Engine.get_meta("wd", "?"))])


## Test --soak : mémoire, objets et connexion, toutes les 30 s (temps réel). Avec --force-renew, on fait comme si
## Epic avait coupé la connexion : elle doit se renouveler sans gêner la partie.
func _soak_stats() -> void:
	var t0 := Time.get_ticks_msec()
	while true:
		await get_tree().create_timer(30.0, true, false, true).timeout
		if "--force-renew" in OS.get_cmdline_user_args():
			Online._on_logged_out()
		if "--force-cut" in OS.get_cmdline_user_args():
			# Coupure juste après le renouvellement : 12 s sans rien lire ni envoyer (vu en 10 s des deux côtés).
			get_tree().create_timer(8.0, true, false, true).timeout.connect(func(): Online.debug_mute_until = Time.get_ticks_msec() + 12000)
		print("[endurance] %d s, %d partie(s), mémoire %.1f Mo, objets %d, nœuds %d, orphelins %d, pairs fermés %d, Epic %s, partie %s" % [
			(Time.get_ticks_msec() - t0) / 1000, auto_games, Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
			Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), Online._retired.size(), Online.state,
			"connectée" if Net.is_open() else "COUPÉE"])


## Test --leave-lobby : 3 s après « Quitter », on doit être à l'accueil, sans hébergement ni annonce chez Epic.
func _check_left_lobby() -> void:
	var ok: bool = screen == "home" and room.is_empty() and not Host.is_running() and Online.ad_lobby == null and not Online.is_hosting()
	print("[autotest] après « Quitter » : écran %s, hébergement %s, annonce %s" % [screen, "actif" if Host.is_running() else "arrêté", "encore là" if Online.ad_lobby != null else "retirée"])
	_autotest_finish(0 if ok else 1, "retour à l'accueil, annonce retirée" if ok else "salon fantôme")


func _autotest_finish(code: int, why: String) -> void:
	print("autotest : ", why)
	wd_stop = true
	Online.quit_game(code) # comme une vraie fermeture : invités prévenus, annonce retirée
