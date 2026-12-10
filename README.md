# Durak entre amis

Le **Durak** (« le fou »), le jeu de cartes russe, à jouer en ligne avec des amis : de 2 à 6 joueurs, des bots pour compléter la table. Un seul jeu, fait avec **Godot 4.6** ([`godot/`](godot/)), en ligne par **Epic Online Services** (EOS), comme le Tock : pas de serveur à héberger, pas de compte à créer.

- Celui qui **crée une partie** l'héberge dans son propre jeu (règles, bots, salon).
- Les autres la **rejoignent** depuis la liste des parties publiques, ou avec son **code** (partie privée).
- Les messages passent en P2P par les relais d'Epic : personne ne voit l'adresse IP des autres.

Les règles, et la comparaison des sources qui les ont fixées, sont dans [REGLES.md](REGLES.md).

---

## Installer (une fois)

1. **Godot 4.6** (version standard, pas .NET).
2. L'extension **EOSG** (Epic Online Services pour Godot, de 3ddelano, licence MIT), qui n'est pas dans git (gros fichiers) :

   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\installer-eos.ps1
   ```

3. Les **identifiants Epic** du jeu : copier `godot/scripts/online/eos_credentials.example.gd` en `eos_credentials.gd` (ignoré par git, à ne jamais publier) et le remplir avec les valeurs du portail développeur Epic ([dev.epicgames.com/portal](https://dev.epicgames.com/portal)) :
   - créer un produit « Durak », puis dans **Paramètres du produit > SDK** : Product ID, Sandbox ID, Deployment ID ;
   - créer un **client** dont la politique permet la connexion anonyme (Device ID), les salons (Lobbies) et le P2P : Client ID et Client Secret ;
   - une clé de chiffrement de 64 caractères hexadécimaux (voir le fichier modèle).

   Sans ce fichier, le jeu démarre quand même : on peut jouer contre des bots, mais personne ne peut rejoindre (le jeu le dit à l'accueil et dans le salon).

4. Ouvrir `godot/project.godot` dans Godot 4.6 et lancer le projet (F5).

## Jouer

- **Accueil** : ton nom, puis **Créer une partie** (case « Partie privée » : pas dans la liste, seulement avec le code), ou **Rejoindre** avec un code, ou un clic sur une partie de la liste **Parties publiques** (actualisée toute seule). Une partie déjà commencée se **regarde** ; on peut y prendre la place d'un bot.
- **Salon** : le code à donner aux amis (bouton « Copier »), la case « Partie privée » (l'hôte peut changer d'avis), l'état de l'annonce chez Epic. 2 à 6 places ; l'hôte met des bots (facile, moyen, fort) et choisit les **règles de la table**, chacune expliquée en une phrase. Par défaut : 52 cartes, le défenseur est attaqué par ses deux voisins, transfert permis, deux atouts. Options : paquet de 24 ou 36 cartes, attaque par tous, sans transfert, un seul atout, 5 cartes au premier pli, qui attaque aux parties suivantes. Au lancement, les places vides sont prises par des bots.
- **Jouer** : clique une carte pour attaquer ou rajouter (les cartes jouables ont un contour doré, les autres sont estompées). En défense, clique la carte qui couvre ; si elle peut couvrir plusieurs cartes de la table, celles-ci s'illuminent : clique celle à couvrir. Recliquer la carte (ou Échap) annule. Survoler une carte montre ce qu'elle peut couvrir.
- **Je prends** ramasse la table. **J'ai fini d'attaquer** dit qu'on ne rajoute plus rien : un pli ne se termine jamais sans la validation de chaque attaquant humain (petit rappel sonore au bout de 20 s, les bots valident seuls).
- **Transfert** : une carte du même rang que l'attaque, tant que rien n'est couvert, renvoie l'attaque au joueur suivant. Si cette carte pourrait aussi couvrir, un emplacement « Transférer à … » apparaît sur la table.
- **L'atout** a sa propre zone en bas à gauche du tapis, à part du talon (avec deux atouts, elle signale la carte cachée puis le changement).
- Un **compteur de durak** par place est tenu d'une partie à l'autre. Le durak distribue la revanche.
- **Déconnexion** : le jeu se reconnecte tout seul. La place attend 30 secondes, puis un pilote automatique joue jusqu'au retour du joueur.
- **Quitter** : un invité rend sa place (un bot la prend si la partie est en cours). L'hôte qui quitte arrête la partie pour tout le monde : les autres sont prévenus et reviennent à l'accueil.
- **Échap** (ou le bouton **Menu**) ouvre le menu : continuer, options (volume, 70 % par défaut ; couper le son ; taille des cartes ; tri de la main : par couleur ou par force ; plein écran), règles, crédits, quitter la partie, quitter le jeu. La partie continue pendant que le menu est ouvert.
- Discussion dans le salon et pendant la partie.

## Organisation du code

```
godot/
  scripts/main.gd            écrans accueil / salon / partie (interface construite en code)
  scripts/card_view.gd       une carte (texture lissée, contour, survol)
  scripts/net.gd             connexion à la partie : directe (partie hébergée ici) ou eos:// (P2P)
  scripts/host/engine.gd     règles du Durak : coups légaux, pli, pioche, fin de partie
  scripts/host/bot.gd        bots (3 niveaux) : ne voient que leur main et la table
  scripts/host/room.gd       une partie : places, bots en temps réel, pilote automatique
  scripts/host/rooms.gd      connexions, codes de partie, reconnexion, nettoyage
  scripts/host/host.gd       hébergement dans le jeu (autoload Host)
  scripts/online/online.gd   Epic Online Services : connexion anonyme, annonces, P2P (autoload Online)
  scripts/online/eos_backend.gd  appels à l'extension EOSG
  scripts/journal.gd         journal de diagnostic
  tests/rules_check.gd       tests des règles, des bots et des salons
tools/                       installation d'EOSG, conversion des cartes SVG en PNG, dos des cartes
REGLES.md                    sources comparées et règles retenues
PROTOCOLE.md                 messages échangés entre les jeux
CREDITS.md                   auteurs des cartes, des sons et des bibliothèques
```

## Tests

Règles, bots et salons (sans fenêtre, une trentaine de secondes) :

```powershell
& "C:\chemin\Godot_v4.6-stable_win64_console.exe" --headless --path godot --script res://tests/rules_check.gd
```

Partie automatique contre des bots (une fenêtre s'ouvre, joue une partie entière par les mêmes fonctions que la souris, enregistre des captures et se ferme) :

```powershell
& "C:\chemin\Godot_v4.6-stable_win64_console.exe" --path godot -- --autotest --players=4 --bot-delay=300 --shots=captures
```

Options : `--players=2..6`, `--options=podkidnoy,all,deck36,oneTrump,firstBoutFive` (écarts aux règles par défaut), `--take` (le testeur prend tout, pour voir une très grosse main), `--cards=0..3` (taille des cartes), `--sort=rank` (main triée par force), `--home` (capture de l'accueil seulement).

Jeu en ligne, avec deux jeux sur le même PC (il faut les identifiants Epic) : le premier crée et annonce la partie, puis attend un invité ; il écrit le code (`[autotest] partie en ligne : CODE`), à donner au second.

```powershell
& "C:\chemin\Godot_v4.6-stable_win64_console.exe" --path godot -- --autotest --online --guests=1 --players=3
```

```powershell
& "C:\chemin\Godot_v4.6-stable_win64_console.exe" --path godot -- --autotest --join=CODE --eos-cache=invite --name=Invite
```

Autres tests en ligne (repris des soucis rencontrés avec le Tock) :

- `--leave-lobby` (avec `--online`) : l'hôte quitte son salon annoncé ; 3 s plus tard, il doit être à l'accueil, sans hébergement ni annonce chez Epic (pas de salon fantôme dans la liste).
- `--soak=SECONDES` : endurance, revanches enchaînées, avec toutes les 30 s la mémoire, les objets et l'état de la connexion. Avec `--force-renew`, on coupe aussi la connexion à Epic toutes les 30 s : elle doit se renouveler sans gêner la partie. `--speed=2` accélère le jeu (pas les délais d'Epic). Pour vérifier le vrai renouvellement d'Epic (au bout d'une heure), lancer l'hôte et l'invité avec `--soak=4200`.

Deux jeux ouverts en même temps sur un PC prennent chacun leur identifiant de joueur (le premier garde celui de `durak.cfg`) ; une fenêtre dont la place est reprise ailleurs revient à l'accueil au lieu de se reconnecter.

## Cartes et sons

Cartes « Vector Playing Cards » (domaine public), sons Kenney (CC0) : voir [CREDITS.md](CREDITS.md). Pour régénérer les PNG des cartes : `pip install resvg-py`, puis `python tools/render_cards.py <dossier des SVG> godot/assets/cards 240`.
