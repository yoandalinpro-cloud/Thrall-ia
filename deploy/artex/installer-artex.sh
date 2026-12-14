#!/usr/bin/env bash
# Installe ARTEX (pentest autonome, https://github.com/BaaRai/ARTEX) sur une VM Ubuntu dédiée.
# A lancer en root :  sudo bash installer-artex.sh
# Utilise les images officielles pré-construites (ghcr.io/baarai, version figée 0.7.1).
# Ne touche à rien d'autre que /opt/artex et au paquet Docker.
set -euo pipefail

VERSION="0.7.1"
COMMIT="4ad196ed92a401984b0f3efabe73ef66956d20e3"   # commit lu et vérifié le 14/12/2026
DIR="/opt/artex"
OLLAMA="192.168.2.105:11434"                         # Ollama de iacerveau (facultatif)

[ "$(id -u)" -eq 0 ] || { echo "A lancer avec sudo."; exit 1; }

echo "== 1/5 Docker"
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  apt-get update
  apt-get install -y docker.io docker-compose-v2 curl openssl
fi
systemctl enable --now docker

echo "== 2/5 Fichiers ARTEX dans $DIR"
mkdir -p "$DIR/data/tasks" "$DIR/data/egress-audit" "$DIR/keys"
cd "$DIR"
curl -fsSL "https://raw.githubusercontent.com/BaaRai/ARTEX/$COMMIT/docker-compose.ghcr.yml" -o docker-compose.yml

if [ ! -f .env ]; then
  umask 077
  cat > .env <<ENV
ARTEX_IMAGE_TAG=$VERSION
# Console joignable depuis le LAN (protégée par le jeton de setup puis ton mot de passe)
ARTEX_BIND_ADDR=0.0.0.0
POSTGRES_USER=artex
POSTGRES_DB=artex
POSTGRES_PASSWORD=$(openssl rand -hex 24)
ARTEX_RUNNER_TOKEN=$(openssl rand -hex 32)
ARTEX_HOST_WORKSPACE_ROOT=$DIR/data/tasks
ARTEX_HOST_AUDIT_ROOT=$DIR/data/egress-audit
# Autorise ARTEX à parler à l'Ollama local (sinon il refuse les IP privées)
ARTEX_LLM_PRIVATE_ENDPOINTS=$OLLAMA
# Clé API à mettre plutôt dans la console : System > LLM
ANTHROPIC_API_KEY=
OPENAI_API_KEY=
ENV
  chmod 600 .env
  echo ".env créé (mots de passe aléatoires, lisible par root seulement)."
else
  echo ".env déjà présent, gardé tel quel."
fi

echo "== 3/5 Téléchargement des images (quelques Go, patience)"
docker compose --profile build-only pull

echo "== 4/5 Démarrage"
docker compose up -d

echo "== 5/5 Vérification"
for i in $(seq 1 60); do
  if curl -fsS http://127.0.0.1:8787/api/health >/dev/null 2>&1; then ok=1; break; fi
  sleep 5
done
docker compose ps
if [ "${ok:-0}" = 1 ]; then
  IP=$(hostname -I | awk '{print $1}')
  echo
  echo "ARTEX tourne : http://$IP:8787"
  echo "Jeton de première connexion (ne le colle pas dans le chat) :"
  docker compose logs artex 2>&1 | grep -m1 "Setup token" || echo "  -> docker compose -f $DIR/docker-compose.yml logs artex | grep 'Setup token'"
else
  echo "ARTEX ne répond pas encore. Regarde : cd $DIR && docker compose logs --tail=120 artex"
  exit 1
fi
