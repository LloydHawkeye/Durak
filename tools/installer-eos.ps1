# Installe l'extension EOSG (Epic Online Services pour Godot, de 3ddelano, licence MIT) dans godot/addons/.
# Elle n'est pas versionnée (gros fichiers, dont le SDK d'Epic) : à lancer une fois après avoir cloné le dépôt.
#   powershell -ExecutionPolicy Bypass -File tools\installer-eos.ps1
# Version figée (3.0.0, Windows) ; l'archive est vérifiée par son empreinte SHA-256, celle que GitHub publie
# pour cette version. Elle est gardée à la racine du dépôt (ignorée par git) : pas de nouveau téléchargement.
$ErrorActionPreference = 'Stop'
$Version = '3.0.0'
$Asset = 'epic-online-services-godot-windows-0b7a2819676b1a3db5fe3e3be19a30dafaf7379d.zip'
$Sha256 = 'FDD83A606E8F85BE9D6E0C6C5743B47CA8ACD4E407BFC5C0B84234962CBA15BC'
$Root = Split-Path -Parent $PSScriptRoot
$Zip = Join-Path $Root "epic-online-services-godot-windows-$Version.zip"
$Url = "https://github.com/3ddelano/epic-online-services-godot/releases/download/$Version/$Asset"

if (-not (Test-Path $Zip)) {
  Write-Host "Téléchargement de l'extension EOSG $Version…"
  Invoke-WebRequest -Uri $Url -OutFile $Zip -UseBasicParsing
}
$hash = (Get-FileHash $Zip -Algorithm SHA256).Hash
if ($hash -ne $Sha256) {
  Remove-Item $Zip -Force
  throw "Empreinte inattendue ($hash) : archive refusée et supprimée."
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('eosg-' + [guid]::NewGuid())
try {
  Expand-Archive -Path $Zip -DestinationPath $tmp
  $src = Get-ChildItem -Path $tmp -Recurse -Directory -Filter 'epic-online-services-godot' |
    Where-Object { Test-Path (Join-Path $_.FullName 'eosg.gdextension') } | Select-Object -First 1
  if (-not $src) { throw "L'archive ne contient pas addons/epic-online-services-godot." }
  $dest = Join-Path $Root 'godot\addons\epic-online-services-godot'
  if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
  Copy-Item $src.FullName $dest -Recurse
  # Fichiers de débogage (11 Mo) : inutiles pour jouer ou exporter.
  Get-ChildItem $dest -Recurse -Filter *.pdb | Remove-Item -Force
  # Enveloppes C# : inutiles, le jeu est en GDScript (et Godot sans C# ne les lit pas).
  $cs = Join-Path $dest 'csharp'
  if (Test-Path $cs) { Remove-Item $cs -Recurse -Force }
} finally {
  if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
}
Write-Host "Extension EOSG $Version installée dans $dest"
Write-Host 'Ouvre ensuite le projet dans Godot (ou : godot --headless --path godot --import) pour qu''il la prenne en compte.'
Write-Host 'Il faut aussi les identifiants du jeu : godot/scripts/online/eos_credentials.gd (voir eos_credentials.example.gd).'
