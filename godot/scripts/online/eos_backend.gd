## Accès à Epic Online Services par l'extension EOSG (addons/epic-online-services-godot, MIT) : plateforme,
## connexion anonyme (Device ID, sans compte Epic), salons servant d'annonces et pairs P2P (relais Epic).
## Ce script nomme les classes de l'extension : il ne se compile qu'avec elle. online.gd ne le charge donc que si
## l'extension est installée ; sans elle, le jeu démarre quand même et dit que le jeu en ligne est indisponible.
extends RefCounted

const CREDS_PATH := "res://scripts/online/eos_credentials.gd"
## Nom de la prise P2P (lettres et chiffres seulement, 32 au plus) et salle d'annonce des parties.
const SOCKET := "durak"
const BUCKET := "durak:1"

## Raison de l'échec de la dernière opération (en français), "" si tout va bien.
var error := ""


## Crée la plateforme EOS avec les identifiants du jeu. Renvoie true si tout va bien.
func setup_async(product_version: String, cache_dir: String) -> bool:
	if not ResourceLoader.exists(CREDS_PATH):
		error = "Identifiants Epic Online Services absents (scripts/online/eos_credentials.gd)."
		return false
	var c = load(CREDS_PATH)
	if c == null or str(c.CLIENT_ID) == "" or str(c.PRODUCT_ID) == "":
		error = "Identifiants Epic Online Services incomplets (scripts/online/eos_credentials.gd)."
		return false
	HLog.log_level = HLog.LogLevel.WARN
	var creds := HCredentials.new()
	creds.product_name = c.PRODUCT_NAME
	creds.product_version = product_version
	creds.product_id = c.PRODUCT_ID
	creds.sandbox_id = c.SANDBOX_ID
	creds.deployment_id = c.DEPLOYMENT_ID
	creds.client_id = c.CLIENT_ID
	creds.client_secret = c.CLIENT_SECRET
	creds.encryption_key = c.ENCRYPTION_KEY
	# Pas de surcouche Epic (elle sert aux comptes Epic, que le jeu n'utilise pas).
	HPlatform.flags = EOS.Platform.PlatformFlags.DisableOverlay | EOS.Platform.PlatformFlags.DisableSocialOverlay
	HPlatform.cache_directory = cache_dir
	var ok: bool = await HPlatform.setup_eos_async(creds)
	if not ok:
		error = "Impossible de démarrer Epic Online Services."
		return false
	HPlatform.set_eos_log_level(EOS.Logging.LogCategory.AllCategories, EOS.Logging.LogLevel.Warning)
	# Tout passe par les relais d'Epic : aucun joueur ne voit l'adresse IP des autres (parties publiques, avec
	# des inconnus). Un peu plus de latence, sans importance pour un jeu de cartes.
	var relay_opts := EOS.P2P.SetRelayControlOptions.new()
	relay_opts.relay_control = EOS.P2P.RelayControl.ForceRelays
	var relay := EOS.P2P.P2PInterface.set_relay_control(relay_opts)
	if not EOS.is_success(relay):
		printerr("[en ligne] relais d'Epic imposés : ", EOS.result_str(relay))
	error = ""
	return true


## Connexion anonyme : un identifiant d'appareil créé pour l'occasion, sans compte ni mot de passe. Renvoie
## l'identifiant du joueur chez Epic (Product User ID), "" en cas d'échec.
## `own_device` : nouvel identifiant d'appareil (l'ancien est effacé), donc nouvel identifiant chez Epic. L'autre jeu
## ouvert sur ce PC le remarque à son renouvellement et s'y adapte (online.gd, _check_identity).
func login_async(display_name: String, own_device := false) -> String:
	if own_device:
		await HAuth.delete_device_id_async()
	var ok: bool = await HAuth.login_anonymous_async(display_name)
	if not ok or HAuth.product_user_id == "":
		error = "Connexion à Epic Online Services impossible."
		return ""
	error = ""
	return HAuth.product_user_id


## La connexion anonyme dure une heure. L'extension la renouvelle une fois, un peu avant la fin ; si ce renouvellement
## échoue (coupure à ce moment-là), personne ne réessaie : c'est à online.gd de le faire (relogin_async).
func watch_login(on_expiring: Callable, on_logged_out: Callable, on_logged_in: Callable) -> void:
	IEOS.connect_interface_auth_expiration.connect(on_expiring)
	HAuth.logged_out_connect.connect(on_logged_out)
	HAuth.logged_in_connect.connect(on_logged_in)


## À la sortie du jeu, avant l'arrêt d'EOS : plus aucun rappel vers online.gd.
func unwatch_login(on_expiring: Callable, on_logged_out: Callable, on_logged_in: Callable) -> void:
	IEOS.connect_interface_auth_expiration.disconnect(on_expiring)
	HAuth.logged_out_connect.disconnect(on_logged_out)
	HAuth.logged_in_connect.disconnect(on_logged_in)


func current_user() -> String:
	return HAuth.product_user_id


## Nouvelle connexion avec le même identifiant d'appareil (le joueur garde le même identifiant chez Epic).
func relogin_async() -> String:
	var opts = HAuth._last_connect_login_opts
	if opts == null or not await HAuth.login_game_services_async(opts):
		return ""
	return HAuth.product_user_id


## Annonce d'une partie : un salon EOS dont l'hôte est le seul membre (les joueurs s'y connectent en P2P,
## sans y entrer). Renvoie le salon (HLobby) ou null.
func create_lobby_async(attrs: Dictionary):
	var opts := EOS.Lobby.CreateLobbyOptions.new()
	opts.bucket_id = BUCKET
	opts.max_lobby_members = 6
	opts.permission_level = EOS.Lobby.LobbyPermissionLevel.PublicAdvertised
	opts.presence_enabled = false
	opts.allow_invites = false
	opts.enable_join_by_id = false
	opts.disable_host_migration = true
	var lobby: HLobby = await HLobbies.create_lobby_async(opts)
	if lobby == null:
		error = "Impossible d'annoncer la partie sur Epic Online Services."
		return null
	if not await update_lobby_async(lobby, attrs):
		await lobby.destroy_async()
		return null
	error = ""
	return lobby


## Change les informations affichées dans la liste des parties (nombre de joueurs, partie publique…).
func update_lobby_async(lobby, attrs: Dictionary) -> bool:
	if lobby == null or not lobby.is_valid():
		return false
	for k in attrs:
		lobby.add_attribute(str(k), attrs[k])
	var ok: bool = await lobby.update_async()
	if not ok:
		error = "Impossible de mettre à jour l'annonce de la partie."
	return ok


func destroy_lobby_async(lobby) -> void:
	if lobby != null and lobby.is_valid():
		await lobby.destroy_async()


## Cherche des parties annoncées. `where` : {clé: valeur} (toutes doivent correspondre). Renvoie un tableau de
## {owner, id, attrs} (attrs : clés en majuscules), ou null si la recherche a échoué.
func search_async(where: Dictionary):
	var params := [{"key": EOS.Lobby.SEARCH_BUCKET_ID, "value": BUCKET}]
	for k in where:
		params.append({"key": str(k), "value": where[k]})
	var found = await HLobbies.search_by_attribute_async(params)
	if found == null:
		error = "La recherche des parties a échoué."
		return null
	var out := []
	for l in found:
		var attrs := {}
		for a in l.attributes:
			attrs[str(a.get("key", "")).to_upper()] = a.get("value")
		out.append({"owner": l.owner_product_user_id, "id": l.lobby_id, "attrs": attrs})
	error = ""
	return out


## Nouveau pair P2P (EOSGMultiplayerPeer), utilisé comme un MultiplayerPeer ordinaire.
func new_peer() -> MultiplayerPeer:
	return EOSGMultiplayerPeer.new()


## À la sortie du jeu (comme l'exemple de l'extension) : sans EOS_Shutdown, le jeu reste bloqué en quittant.
func shutdown() -> void:
	EOS.Platform.PlatformInterface.release()
	var res := EOS.Platform.PlatformInterface.shutdown()
	if not EOS.is_success(res):
		printerr("[en ligne] arrêt d'EOS : ", EOS.result_str(res))
