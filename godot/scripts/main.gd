## Client Godot du Durak : écrans accueil / salon / partie. Il se connecte au serveur Node
## (dossier ../server, en local ou par le lien cloudflared) : même protocole que le client web,
## les joueurs web et Godot peuvent être à la même table.
## Toute l'interface est construite en code pour rester lisible sans l'éditeur.
##
## Arguments utiles (après « -- ») :
##   --server=ws://hote:3000/ws    serveur à utiliser (un lien https://….trycloudflare.com marche aussi)
##   --name=Olga                   nom du joueur
##   --fresh-id                    nouvel identifiant (plusieurs fenêtres sur un même PC)
##   --autotest [--players=4] [--shots=dossier] [--options=podkidnoy,all,deck36,twoTrumps,teams,…] [--join=CODE]
##                                 partie automatique de test, avec captures d'écran
##                                 (--join : rejoint une partie existante au lieu d'en créer une)
extends Control

const CardView = preload("res://scripts/card_view.gd")

const CONFIG_PATH := "user://durak.cfg"
const DEFAULT_SERVER := "ws://localhost:3000/ws"
const RATIO := 349.0 / 240.0
const CW := 92.0 # carte de la main
const TW := 82.0 # carte de la table

const TEXT := Color("#eef5ef")
const MUTED := Color(0.93, 0.96, 0.94, 0.6)
const GOLD := Color("#f3c44f")
const GOLD_LIGHT := Color("#ffd97a")
const FELT := Color("#1f6b45")
const WOOD := Color("#5a3a22")
const RED := Color("#c84b4b")
const GREEN := Color("#2f8a4c")
const TEAM_COLORS := [Color("#7fa6e6"), Color("#e6927f")]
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
		"help": "Avec « ses deux voisins », seuls les joueurs assis juste à gauche et juste à droite du défenseur posent et rajoutent des cartes."},
	{"key": "transfer", "label": "Transfert", "type": "check",
		"help": "Tant que rien n'est couvert, le défenseur qui a une carte du même rang que l'attaque peut la poser : l'attaque passe au joueur suivant. Décoché : on ne peut que couvrir ou prendre."},
	{"key": "showTransfer", "label": "Transférer en montrant l'atout du même rang (sans le poser)", "type": "check"},
	{"key": "firstBoutFive", "label": "5 cartes au plus au premier pli", "type": "check"},
	{"key": "trumpExchange", "label": "Échange du plus petit atout contre l'atout retourné", "type": "check",
		"help": "Le 2 d'atout avec 52 cartes, le 6 avec 36, le 9 avec 24."},
	{"key": "twoTrumps", "label": "Deux atouts", "type": "check",
		"help": "Une carte cachée est glissée sous l'atout retourné. Celui qui la pioche (la toute dernière du talon) la montre : sa couleur devient le nouvel atout."},
	{"key": "teams", "label": "En équipes", "type": "check",
		"help": "Partenaires assis en alternance (places 1-3 contre 2-4, ou 1-3-5 contre 2-4-6) : on n'attaque jamais son partenaire, et l'équipe qui garde des cartes à la fin perd. Sans équipes, chacun joue pour soi."},
	{"key": "nextStart", "label": "Parties suivantes : qui attaque", "type": "select", "values": [["left_of_fool", "Le voisin de gauche du durak"], ["fool_attacked", "On attaque le durak"], ["lowest_trump", "Le plus petit atout"]]},
]

# --- connexion et état reçu du serveur
var client_id := ""
var player_name := ""
var server_url := DEFAULT_SERVER
var fresh_id := false
var room: Dictionary = {}
var game: Dictionary = {}
var me: Dictionary = {}
var pending_msg: Dictionary = {}
var muted := false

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

# --- noeuds
var screens := {}
var home_name: LineEdit
var home_server: LineEdit
var home_code: LineEdit
var conn_label: Label
var lobby_code: Label
var lobby_link: LineEdit
var lobby_hint: Label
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
var side_players: VBoxContainer
var log_text: RichTextLabel
var game_chat: RichTextLabel
var over_overlay: Control
var over_title: Label
var over_text: Label
var over_scores: VBoxContainer
var over_buttons: HBoxContainer
var rules_overlay: Control
var toast_panel: PanelContainer
var toast_label: Label
var sound_btn: Button
var pass_btn: Button


func _ready() -> void:
	_load_config()
	_parse_args()
	theme = _make_theme()
	_load_sounds()
	_build_ui()
	Net.connected.connect(_on_connected)
	Net.disconnected.connect(_on_disconnected)
	Net.message_received.connect(_on_message)
	_show_screen("home")
	Net.connect_to(server_url)
	_render_conn()
	if autotest:
		get_tree().create_timer(300.0).timeout.connect(func(): _autotest_finish(1, "délai dépassé"))
		if shots_dir != "":
			DirAccess.make_dir_recursive_absolute(shots_dir)


func _parse_args() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--server="):
			server_url = _normalize_server(a.substr(9))[0]
		elif a.begins_with("--name="):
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
		elif a.begins_with("--shots="):
			shots_dir = a.substr(8)


func _load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		client_id = cfg.get_value("player", "client_id", "")
		player_name = cfg.get_value("player", "name", "")
		server_url = cfg.get_value("net", "server", DEFAULT_SERVER)
		muted = cfg.get_value("audio", "muted", false)


func _save_config() -> void:
	if autotest or fresh_id:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("player", "client_id", client_id)
	cfg.set_value("player", "name", player_name)
	cfg.set_value("net", "server", server_url)
	cfg.set_value("audio", "muted", muted)
	cfg.save(CONFIG_PATH)


## Accepte « localhost:3000 », « ws://…/ws », ou le lien reçu « https://xxx.trycloudflare.com/?room=CODE ».
## Renvoie [adresse WebSocket, code de partie trouvé dans le lien ou ""].
func _normalize_server(text: String) -> Array:
	var t := text.strip_edges()
	var code := ""
	var q := t.find("room=")
	if q >= 0:
		code = t.substr(q + 5).split("&")[0].to_upper()
	if q >= 0 or t.find("?") >= 0:
		t = t.split("?")[0]
	if t == "":
		return [DEFAULT_SERVER, code]
	if t.begins_with("https://"):
		t = "wss://" + t.substr(8)
	elif t.begins_with("http://"):
		t = "ws://" + t.substr(7)
	elif not (t.begins_with("ws://") or t.begins_with("wss://")):
		t = ("wss://" if t.find("trycloudflare.com") >= 0 else "ws://") + t
	var scheme_end := t.find("://") + 3
	var host_path := t.substr(scheme_end)
	var slash := host_path.find("/")
	var host := host_path if slash < 0 else host_path.substr(0, slash)
	return [t.substr(0, scheme_end) + host + "/ws", code]


# ============================================================================ thème
func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 16
	var panel := _sb(Color(0.03, 0.1, 0.075, 0.86), 14, Color(1, 1, 1, 0.1), 1)
	panel.set_content_margin_all(14)
	t.set_stylebox("panel", "PanelContainer", panel)
	var bn := _sb(Color(1, 1, 1, 0.08), 10, Color(1, 1, 1, 0.12), 1)
	bn.content_margin_left = 14
	bn.content_margin_right = 14
	bn.content_margin_top = 7
	bn.content_margin_bottom = 7
	var bh := bn.duplicate() as StyleBoxFlat
	bh.bg_color = Color(1, 1, 1, 0.16)
	var bp := bn.duplicate() as StyleBoxFlat
	bp.bg_color = Color(1, 1, 1, 0.24)
	var bd := bn.duplicate() as StyleBoxFlat
	bd.bg_color = Color(1, 1, 1, 0.03)
	var bph := bp.duplicate() as StyleBoxFlat
	bph.bg_color = Color(1, 1, 1, 0.3)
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
	var pm := _sb(Color("#0d261c"), 10, Color(1, 1, 1, 0.16), 1)
	pm.set_content_margin_all(6)
	t.set_stylebox("panel", "PopupMenu", pm)
	t.set_stylebox("hover", "PopupMenu", _sb(Color(1, 1, 1, 0.14), 6))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	var tip := _sb(Color("#0d261c"), 8, Color(1, 1, 1, 0.2), 1)
	tip.set_content_margin_all(8)
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", TEXT)
	var le := _sb(Color(0, 0, 0, 0.3), 10, Color(1, 1, 1, 0.14), 1)
	le.set_content_margin_all(9)
	var lf := le.duplicate() as StyleBoxFlat
	lf.border_color = GOLD
	var lr := le.duplicate() as StyleBoxFlat
	lr.bg_color = Color(0, 0, 0, 0.18)
	t.set_stylebox("normal", "LineEdit", le)
	t.set_stylebox("focus", "LineEdit", lf)
	t.set_stylebox("read_only", "LineEdit", lr)
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_uneditable_color", "LineEdit", GOLD_LIGHT)
	t.set_color("font_placeholder_color", "LineEdit", Color(1, 1, 1, 0.35))
	t.set_color("font_color", "Label", TEXT)
	t.set_color("default_color", "RichTextLabel", TEXT)
	return t


const CHECK_ON := """<svg xmlns="http://www.w3.org/2000/svg" width="22" height="22"><rect x="1" y="1" width="20" height="20" rx="5" fill="#f3c44f"/><path d="M5.5 11.5l4 4 7-8.5" fill="none" stroke="#3a2a00" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/></svg>"""
const CHECK_OFF := """<svg xmlns="http://www.w3.org/2000/svg" width="22" height="22"><rect x="2" y="2" width="18" height="18" rx="4.5" fill="#000" fill-opacity=".25" stroke="#eef5ef" stroke-opacity=".75" stroke-width="2"/></svg>"""


func _svg_icon(svg: String, alpha: float) -> Texture2D:
	var img := Image.new()
	img.load_svg_from_string(svg if alpha >= 1.0 else svg.replace("<svg ", "<svg opacity=\"%s\" " % alpha))
	return ImageTexture.create_from_image(img)


func _sb(bg: Color, radius: int, border := Color(0, 0, 0, 0), bw := 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	if bw > 0:
		sb.set_border_width_all(bw)
		sb.border_color = border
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
	_build_rules()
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
	panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	panel.add_child(v)
	var title := _label("Durak", 52, GOLD)
	v.add_child(title)
	v.add_child(_label("LE JEU DU FOU", 14, MUTED))
	var lead := _label("Le dernier à garder des cartes est le durak. Joue avec tes amis en partageant un code.", 15)
	lead.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(lead)
	v.add_child(_label("Ton nom", 14, MUTED))
	home_name = LineEdit.new()
	home_name.max_length = 16
	home_name.placeholder_text = "Ton nom"
	home_name.text = player_name
	v.add_child(home_name)
	v.add_child(_label("Serveur (ou lien reçu d'un ami)", 14, MUTED))
	home_server = LineEdit.new()
	home_server.text = server_url
	home_server.placeholder_text = "https://….trycloudflare.com/?room=CODE"
	home_server.text_submitted.connect(func(_t): _apply_server_field())
	home_server.focus_exited.connect(_apply_server_field)
	v.add_child(home_server)
	var create := _button("Créer une partie", _on_create)
	_style_button(create, GOLD)
	create.add_theme_font_size_override("font_size", 18)
	v.add_child(create)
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
	conn_label = _label("", 13, MUTED)
	conn_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(conn_label)
	var links := HBoxContainer.new()
	links.add_child(_button("Les règles", func(): rules_overlay.visible = true))
	links.add_child(_spacer())
	links.add_child(_button("Quitter le jeu", func(): get_tree().quit()))
	v.add_child(links)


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
	head.add_child(_button("Quitter", func(): _send({"t": "leave"})))
	v1.add_child(head)
	var share := HBoxContainer.new()
	share.add_child(_label("Lien à envoyer :", 14, MUTED))
	lobby_link = LineEdit.new()
	lobby_link.editable = false
	lobby_link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	share.add_child(lobby_link)
	share.add_child(_button("Copier", func():
		DisplayServer.clipboard_set(lobby_link.text)
		_toast("Lien copié !")))
	v1.add_child(share)
	lobby_hint = _label("", 13, MUTED)
	lobby_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v1.add_child(lobby_hint)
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
	sound_btn = _button("Son : oui", _toggle_sound)
	top.add_child(sound_btn)
	top.add_child(_button("Règles", func(): rules_overlay.visible = true))
	top.add_child(_button("Quitter", _on_quit_game))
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
	var bs := _sb(Color(0.04, 0.08, 0.06, 0.88), 12, GOLD, 1)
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
	bar.add_child(hint_label)
	action_box = HBoxContainer.new()
	action_box.add_theme_constant_override("separation", 8)
	bar.add_child(action_box)
	mz.add_child(bar)
	me_plate_box = HBoxContainer.new()
	me_plate_box.alignment = BoxContainer.ALIGNMENT_CENTER
	mz.add_child(me_plate_box)
	hand_area = Control.new()
	hand_area.custom_minimum_size = Vector2(0, CW * RATIO + 34)
	hand_area.resized.connect(_on_hand_resized)
	mz.add_child(hand_area)
	# Panneau de droite
	var side := PanelContainer.new()
	var ss := _sb(Color(0.03, 0.1, 0.075, 0.92), 0)
	ss.set_content_margin_all(12)
	side.add_theme_stylebox_override("panel", ss)
	side.custom_minimum_size = Vector2(300, 0)
	h.add_child(side)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 6)
	side.add_child(sv)
	sv.add_child(_label("Joueurs", 17, GOLD))
	side_players = VBoxContainer.new()
	sv.add_child(side_players)
	sv.add_child(_label("Journal", 17, GOLD))
	log_text = _rich()
	log_text.size_flags_stretch_ratio = 1.3
	sv.add_child(log_text)
	sv.add_child(_label("Discussion", 17, GOLD))
	game_chat = _rich()
	sv.add_child(game_chat)
	sv.add_child(_chat_row())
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


func _on_felt_resized() -> void:
	if screen == "game" and not game.is_empty():
		_render_felt()


func _on_hand_resized() -> void:
	if screen == "game" and not game.is_empty():
		_render_hand()


func _build_rules() -> void:
	rules_overlay = ColorRect.new()
	(rules_overlay as ColorRect).color = Color(0, 0, 0, 0.6)
	rules_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	rules_overlay.visible = false
	rules_overlay.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed:
			rules_overlay.visible = false)
	add_child(rules_overlay)
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rules_overlay.add_child(c)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(680, 560)
	c.add_child(p)
	var v := VBoxContainer.new()
	p.add_child(v)
	var head := HBoxContainer.new()
	head.add_child(_label("Règles du Durak", 26, GOLD))
	head.add_child(_spacer())
	head.add_child(_button("Fermer", func(): rules_overlay.visible = false))
	v.add_child(head)
	var r := _rich()
	r.add_theme_font_size_override("normal_font_size", 16)
	r.add_theme_font_size_override("bold_font_size", 16)
	r.text = RULES_TEXT
	v.add_child(r)


const RULES_TEXT := """[b]But :[/b] se débarrasser de toutes ses cartes. Le dernier à en garder est le [b]durak[/b] (le fou).

[b]Couvrir :[/b] une carte se couvre par une plus forte de la même couleur, ou par n'importe quel [b]atout[/b]. Un atout ne se couvre que par un atout plus fort. L'atout est la couleur de la carte retournée sous le talon.

[b]Le pli :[/b] l'attaquant pose une carte. Le défenseur (son voisin de gauche) doit la couvrir. Ses [b]deux voisins[/b] peuvent [b]rajouter[/b] des cartes d'un rang déjà sur la table (6 au plus, et jamais plus que le défenseur n'a de cartes). Quand ils ont fini, ils le disent (« J'ai fini d'attaquer »).
• [b]Tout est couvert[/b] et personne ne rajoute : les cartes sont défaussées, le défenseur attaque à son tour.
• [b]Je prends :[/b] le défenseur ramasse toute la table (on peut encore lui donner des cartes) et passe son tour d'attaque.

Après chaque pli, chacun recomplète à 6 cartes (le défenseur en dernier). Talon vide, celui qui n'a plus de carte sort.

[b]Transfert :[/b] tant que rien n'est couvert, le défenseur qui a une carte [b]du même rang[/b] que l'attaque peut la poser : l'attaque passe au joueur suivant, qui doit couvrir toutes les cartes (ou transférer à son tour).

[b]Deux atouts[/b] (option) : une carte cachée est glissée sous l'atout retourné ; quand elle est piochée, sa couleur devient le nouvel atout.

[color=#eef5ef99]Comment jouer : clique une carte pour attaquer ou rajouter. En défense, clique la carte qui couvre ; si elle peut couvrir plusieurs cartes, clique ensuite la carte à couvrir. « J'ai fini d'attaquer » dit que tu ne rajoutes plus rien : le pli ne se termine jamais sans ta validation. Échap ou un nouveau clic sur la carte annule le choix.[/color]"""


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


func _play(name: String, volume := 0.7) -> void:
	if muted or autotest:
		return
	if name == "place":
		name = "place%d" % (1 + randi() % 3)
	if not sounds.has(name):
		return
	var p := AudioStreamPlayer.new()
	p.stream = sounds[name]
	p.volume_db = linear_to_db(volume)
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


func _toggle_sound() -> void:
	muted = not muted
	sound_btn.text = "Son : non" if muted else "Son : oui"
	_save_config()


# ============================================================================ réseau
func _send(msg: Dictionary) -> void:
	if not Net.send_msg(msg):
		_toast("Pas connecté au serveur.")


func _render_conn() -> void:
	if Net.is_open():
		conn_label.text = "Connecté à %s" % Net.url
	else:
		conn_label.text = "Connexion à %s…  (lance le serveur : jouer-en-local.bat, ou colle le lien reçu)" % Net.url


func _on_connected() -> void:
	_render_conn()
	var hello := {"t": "hello", "name": player_name}
	if client_id != "":
		hello["clientId"] = client_id
	Net.send_msg(hello)


func _on_disconnected() -> void:
	_render_conn()
	if screen != "home":
		_toast("Connexion perdue, reconnexion…")


func _apply_server_field() -> bool:
	var parsed := _normalize_server(home_server.text)
	if parsed[1] != "":
		home_code.text = parsed[1]
	home_server.text = parsed[0]
	if parsed[0] != server_url or not Net.is_open():
		var changed: bool = parsed[0] != Net.url
		server_url = parsed[0]
		_save_config()
		if changed:
			Net.connect_to(server_url)
			_render_conn()
			return true
	return false


func _read_name() -> bool:
	var n := home_name.text.strip_edges().substr(0, 16)
	if n == "":
		_toast("Entre ton nom.")
		home_name.grab_focus()
		return false
	player_name = n
	_save_config()
	return true


func _request(msg: Dictionary) -> void:
	# Si l'adresse du serveur vient de changer, le message part dès que la connexion est prête.
	if _apply_server_field() or not Net.is_open():
		pending_msg = msg
		_toast("Connexion au serveur…")
	else:
		_send(msg)


func _on_create() -> void:
	if _read_name():
		_request({"t": "create", "name": player_name})


func _on_join() -> void:
	if not _read_name():
		return
	_apply_server_field()
	var code := home_code.text.strip_edges().to_upper()
	if code == "":
		_toast("Entre le code de la partie.")
		return
	_request({"t": "join", "code": code, "name": player_name})


func _on_message(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"welcome":
			client_id = str(msg.clientId)
			if player_name == "" and str(msg.name) != "Joueur":
				player_name = str(msg.name)
				home_name.text = player_name
			_save_config()
			if not pending_msg.is_empty() and msg.get("roomCode") == null:
				Net.send_msg(pending_msg)
			pending_msg = {}
			if autotest and auto_join != "" and msg.get("roomCode") == null:
				auto_started = true
				Net.send_msg({"t": "join", "code": auto_join, "name": player_name})
			elif autotest and not auto_started and msg.get("roomCode") == null:
				var opts := {"players": auto_players}
				if auto_options != "":
					for o in auto_options.split(","):
						if o == "podkidnoy":
							opts["transfer"] = false
						elif o == "all":
							opts["throwIn"] = "all"
						elif o == "deck36":
							opts["deck"] = 36
						elif o == "teams":
							opts["teams"] = true
						elif o in ["firstBoutFive", "trumpExchange", "showTransfer", "twoTrumps"]:
							opts[o] = true
				Net.send_msg({"t": "create", "name": player_name, "options": opts})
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
		"left":
			room = {}
			game = {}
			me = {}
			last_room_json = ""
			_show_screen("home")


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
	room = msg.room
	me = msg.me if msg.me is Dictionary else {}
	if str(room.status) == "lobby":
		game = {}
		last_version = 0
		over_state = 0
		over_overlay.visible = false
		_show_screen("lobby")
		var j := JSON.stringify(room)
		if j != last_room_json:
			last_room_json = j
			_render_lobby()
		if autotest and room.youAreHost and not auto_started:
			auto_started = true
			get_tree().create_timer(1.0).timeout.connect(func():
				_shot("1-salon")
				_send({"t": "start"}))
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
	lobby_code.text = str(room.code)
	var base: String = str(room.publicUrl) if room.get("publicUrl") != null else Net.url.replace("wss://", "https://").replace("ws://", "http://").trim_suffix("/ws")
	lobby_link.text = "%s/?room=%s" % [base, room.code]
	lobby_hint.text = "Tes amis ouvrent ce lien dans leur navigateur, ou le collent dans le jeu Godot (champ « Serveur »)."
	for c in lobby_seats.get_children():
		c.queue_free()
	var host: bool = room.youAreHost
	var opts: Dictionary = room.options
	var seats: Array = room.seats
	for i in seats.size():
		var st: Dictionary = seats[i]
		var row := PanelContainer.new()
		var rs := _sb(Color(1, 1, 1, 0.06), 10, GOLD if st.get("isYou", false) else Color(1, 1, 1, 0.1), 2 if st.get("isYou", false) else 1)
		rs.set_content_margin_all(6)
		row.add_theme_stylebox_override("panel", rs)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 8)
		row.add_child(h)
		var num := _label(" %d " % (i + 1), 15, TEAM_COLORS[i % 2] if opts.get("teams", false) else GOLD)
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


func _option_visible(key: String, o: Dictionary) -> bool:
	var n := int(o.players)
	match key:
		"showTransfer":
			return bool(o.get("transfer", false))
		"throwIn":
			return n >= 4
		"teams":
			return n == 4 or n == 6
	return true


func _render_options() -> void:
	for c in lobby_options.get_children():
		c.queue_free()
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
		var lost: bool = (g.teams != null and int(g.teams[s]) == int(g.loserTeam)) if g.teams != null else (g.loser != null and int(g.loser) == s)
		return ["durak", RED] if lost else []
	if g.out[s]:
		return ["sorti", Color("#f3ead8")]
	if s == int(g.defender):
		return ["prend", Color("#e66f6f")] if g.taking else ["défend", Color("#6fb2e6")]
	if s == int(g.attacker):
		return ["attaque", Color("#e8b44a")]
	if g.table.size() > 0 and g.passed[s] and s in _ints(g.throwers):
		return ["passe", Color("#9bb79f")]
	return []


func _nameplate(s: int) -> Control:
	var g := game
	var p := PanelContainer.new()
	var acting: bool = str(g.phase) == "play" and s in _ints(g.pending)
	var border: Color = GOLD if acting else (TEAM_COLORS[int(g.teams[s])] if g.teams != null else Color(0, 0, 0, 0))
	var st := _sb(Color(0.04, 0.08, 0.06, 0.82), 14, border, 2)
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
		var rp := PanelContainer.new()
		var rs := _sb(role[1], 8)
		rs.content_margin_left = 6
		rs.content_margin_right = 6
		rp.add_theme_stylebox_override("panel", rs)
		var rl := _label(str(role[0]).to_upper(), 11, Color.WHITE if role[0] == "durak" else Color("#1d1408"))
		rp.add_child(rl)
		h.add_child(rp)
	return p


func _new_card(c: String, w: float, interactive := false) -> CardView:
	var cv: CardView = CardView.new()
	cv.setup(c, w, interactive)
	return cv


# ============================================================================ partie : rendu
func _render_game() -> void:
	var g := game
	game_code.text = str(room.code)
	var parts := ["%d cartes" % int(g.options.deck), "transfert" if g.options.get("transfer", false) else "sans transfert"]
	if str(g.options.throwIn) == "neighbours" and int(g.players) >= 4:
		parts.append("attaque par les voisins")
	if g.options.get("twoTrumps", false):
		parts.append("deux atouts")
	if g.teams != null:
		parts.append("équipes")
	game_info.text = " · ".join(parts)
	sound_btn.text = "Son : non" if muted else "Son : oui"
	_render_felt()
	_render_hand()
	_render_side()
	_render_over()


func _render_felt() -> void:
	for c in opp_layer.get_children():
		c.queue_free()
	for c in center_layer.get_children():
		c.queue_free()
	seat_points.clear()
	table_views.clear()
	var g := game
	var W := felt.size.x
	var H := felt.size.y
	var n := int(g.players)
	var my := _my_seat()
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
		var es := _sb(Color(0, 0, 0, 0.12), 8, Color(1, 1, 1, 0.25), 2)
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
	var pw := TW * 1.28
	var ph := th * 1.26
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
	var per_row := maxi(1, int((tx1 - tx0 + gap) / (pw + gap)))
	var rows := ceili(float(slots) / per_row) if slots > 0 else 1
	var start_y := cy - (rows * ph + (rows - 1) * 10) / 2
	for i in slots:
		var r := i / per_row
		var in_row := mini(per_row, slots - r * per_row)
		var row_width := in_row * pw + (in_row - 1) * gap
		var px := (tx0 + tx1) / 2 - row_width / 2 + (i % per_row) * (pw + gap)
		var py := start_y + r * (ph + 10)
		if i >= items.size():
			var slot := _transfer_slot(transfer_act)
			slot.position = Vector2(px, py)
			center_layer.add_child(slot)
			continue
		var p: Dictionary = items[i]
		var interactive := i in targets
		var a := _new_card(str(p.a), TW, interactive)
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
			var d := _new_card(str(p.d), TW)
			d.position = Vector2(px + TW * 0.26, py + TW * 0.36)
			d.rotation = deg_to_rad(8)
			center_layer.add_child(d)
			table_views.append(d)
	if items.is_empty() and str(g.phase) == "play":
		var e := _label("%s attaque %s" % [_seat_name(int(g.attacker)), _seat_name(int(g.defender))], 16, Color(1, 1, 1, 0.55))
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
	var tr: Dictionary = g.trump
	var suit := str(tr.suit)
	var cw := TW * 0.75
	var box := PanelContainer.new()
	var bs := _sb(Color(0, 0, 0, 0.22), 12, Color(GOLD, 0.55), 1)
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


func _transfer_slot(act: Dictionary) -> Control:
	var b := Button.new()
	b.text = "Transférer\nà %s" % _seat_name(int(act.to))
	b.custom_minimum_size = Vector2(TW, TW * RATIO)
	b.size = b.custom_minimum_size
	var st := _sb(Color(0, 0, 0, 0.25), 8, GOLD, 3)
	b.add_theme_stylebox_override("normal", st)
	var sh := st.duplicate() as StyleBoxFlat
	sh.bg_color = Color(GOLD, 0.25)
	b.add_theme_stylebox_override("hover", sh)
	b.add_theme_font_size_override("font_size", 13)
	b.pressed.connect(func(): _do_act(str(act.key)))
	return b


func _render_hand() -> void:
	for c in hand_area.get_children():
		c.queue_free()
	for c in me_plate_box.get_children():
		c.queue_free()
	var s := _my_seat()
	if s >= 0:
		me_plate_box.add_child(_nameplate(s))
	if me.is_empty():
		hint_label.text = "Tu regardes la partie." if s < 0 else ""
		for c in action_box.get_children():
			c.queue_free()
		pass_btn = null
		return
	var hand: Array = me.hand
	if selected != "" and (not selected in hand or _card_actions(selected).is_empty()):
		selected = ""
	var any_card_act := false
	for a in _actions():
		if str(a.type) in ["attack", "beat", "transfer"]:
			any_card_act = true
	var n := hand.size()
	var W := hand_area.size.x
	var step := CW + 6.0
	if n > 1:
		step = minf(CW + 6.0, (W - 40 - CW) / (n - 1))
	var total := CW + step * (n - 1)
	var x := (W - total) / 2
	for i in n:
		var c: String = hand[i]
		var cv := _new_card(c, CW, true)
		cv.position = Vector2(x + i * step, 24)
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
		if rules_overlay.visible:
			rules_overlay.visible = false
		elif selected != "":
			selected = ""
			_render_felt()
			_render_hand()


func _do_act(key: String) -> void:
	selected = ""
	_send({"t": "act", "key": key})


func _render_buttons() -> void:
	for c in action_box.get_children():
		c.queue_free()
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
		elif t == "show":
			action_box.add_child(_button("Montrer %s → %s" % [_card_name(str(a.card)), _seat_name(int(a.to))], func(): _do_act(key)))
		elif t == "swap_trump":
			action_box.add_child(_button("Échanger %s contre l'atout" % _card_name(str(a.card)), func(): _do_act(key)))
	if pass_btn == null:
		pass_since_ms = -1
	elif pass_since_ms < 0:
		pass_since_ms = Time.get_ticks_msec()


func _process(delta: float) -> void:
	# Rappel discret si le pli attend ma validation depuis 20 s (jamais de validation à ma place).
	if pass_since_ms > 0 and Time.get_ticks_msec() - pass_since_ms > 20000:
		pass_since_ms = Time.get_ticks_msec() + 10000
		_play("turn", 0.4)
		if is_instance_valid(pass_btn):
			var tw := pass_btn.create_tween().set_loops(3)
			tw.tween_property(pass_btn, "modulate", Color(1.4, 1.4, 1.0), 0.35)
			tw.tween_property(pass_btn, "modulate", Color.WHITE, 0.35)
	if autotest:
		_autotest_step(delta)


func _render_hint() -> void:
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
		text = "%s attaque %s…" % [_seat_name(int(g.attacker)), _seat_name(int(g.defender))]
	hint_label.text = text
	hint_label.add_theme_color_override("font_color", GOLD_LIGHT if urgent else TEXT)


func _render_side() -> void:
	for c in side_players.get_children():
		c.queue_free()
	var g := game
	var seats: Array = room.seats
	for s in int(g.players):
		var h := HBoxContainer.new()
		var txt := "%s%s · %s" % [_seat_name(s), " (toi)" if s == _my_seat() else "", "sorti" if g.out[s] else "%d cartes" % int(g.handCounts[s])]
		var l := _label(txt, 14)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(l)
		var f := int(seats[s].get("fools", 0)) if s < seats.size() else 0
		if f > 0:
			h.add_child(_label("durak ×%d" % f, 14, Color("#ff9a9a")))
		side_players.add_child(h)
	log_text.clear()
	var my := _my_seat()
	for e in g.log:
		var line := _bb(str(e.text))
		if e.seat != null and int(e.seat) == my:
			line = "[b]%s[/b]" % line
		log_text.append_text(line + "\n")


func _render_over() -> void:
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
	elif g.teams != null:
		var names := []
		for i in int(g.players):
			if int(g.teams[i]) == int(g.loserTeam):
				names.append(_seat_name(i))
		lost = s >= 0 and int(g.teams[s]) == int(g.loserTeam)
		title = ("L'équipe de %s perd" % " et ".join(names)) if s < 0 else ("Ton équipe a perdu…" if lost else "Ton équipe a gagné !")
		text = "Durak : %s." % " et ".join(names)
	else:
		lost = int(g.loser) == s
		title = "Tu es le durak !" if lost else "%s est le durak !" % _seat_name(int(g.loser))
		if s >= 0 and not lost:
			text = "Bien joué, tu t'en es sorti."
	over_title.text = title
	over_text.text = text
	for c in over_scores.get_children():
		c.queue_free()
	var seats: Array = room.seats
	for i in seats.size():
		var h := HBoxContainer.new()
		var l := _label(_seat_name(i), 15)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(l)
		h.add_child(_label("durak ×%d" % int(seats[i].get("fools", 0)), 15, Color("#ff9a9a")))
		over_scores.add_child(h)
	for c in over_buttons.get_children():
		c.queue_free()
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
	_send({"t": "leave"})


# ============================================================================ animations
func _animate_before(prev: Dictionary, g: Dictionary) -> void:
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
		if t in ["transfer", "show"]:
			_banner("%s transfère l'attaque à %s !" % [_seat_name(int(e.seat)), _seat_name(int(e.to))])
		elif t == "taking":
			_banner("%s prend !" % _seat_name(int(e.seat)))
		elif t == "trump_change":
			var ns := str(e.card).right(1)
			_banner("%s pioche la carte cachée : nouvel atout %s %s !" % [_seat_name(int(e.seat)), SUIT_SYMBOLS[ns], SUIT_NAMES[ns]])
			_play("shuffle", 0.5)
		elif t == "swap_trump":
			_banner("%s échange %s contre l'atout %s" % [_seat_name(int(e.seat)), _card_name(str(e.card)), _card_name(str(e.got))])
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
## Joue tout seul en passant par les mêmes fonctions que la souris, et prend des captures.
func _autotest_step(delta: float) -> void:
	auto_timer += delta
	if screen != "game" or game.is_empty() or auto_timer < 0.45:
		return
	auto_timer = 0.0
	var g := game
	if str(g.phase) == "over":
		if not shots_taken.has("5-fin") and over_overlay.visible:
			_shot("5-fin")
			get_tree().create_timer(0.5).timeout.connect(func(): _autotest_finish(0, "partie terminée"))
		return
	if not shots_taken.has("6-nouvel-atout") and g.trump.get("firstSuit") != null and str(g.trump.firstSuit) != str(g.trump.suit):
		_shot("6-nouvel-atout")
		return
	if not shots_taken.has("2-debut") and int(g.version) >= 3:
		_shot("2-debut")
		return
	if not shots_taken.has("4-milieu") and (g.table.size() >= 4 or (int(g.version) >= 80 and g.table.size() >= 2)):
		_shot("4-milieu")
		return
	var acts := _actions()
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


func _autotest_finish(code: int, why: String) -> void:
	print("autotest : ", why)
	get_tree().quit(code)
