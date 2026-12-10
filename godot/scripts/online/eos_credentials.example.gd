## Modèle des identifiants Epic Online Services. Copie ce fichier en « eos_credentials.gd » (ignoré par git),
## puis remplis-le avec les valeurs du portail développeur Epic (dev.epicgames.com/portal) :
##   Paramètres du produit > SDK : Product ID, Sandbox ID (bac à sable « Live »), Deployment ID ;
##   Clients : Client ID et Client Secret d'un client dont la politique permet la connexion anonyme (Device ID),
##   les salons (Lobbies) et le P2P. Ne pas activer « Epic Account Services » : le jeu n'en a pas besoin.
## Sans ce fichier, le jeu démarre mais le jeu en ligne est indisponible (personne ne peut rejoindre tes parties).
extends RefCounted

const PRODUCT_NAME := "Durak"
const PRODUCT_ID := ""
const SANDBOX_ID := ""
const DEPLOYMENT_ID := ""
const CLIENT_ID := ""
const CLIENT_SECRET := ""
## 64 caractères hexadécimaux tirés au hasard, par exemple :
##   node -e "console.log(require('crypto').randomBytes(32).toString('hex').toUpperCase())"
const ENCRYPTION_KEY := ""
