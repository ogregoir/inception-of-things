#!/bin/sh
set -eu

SERVER_IP="192.168.56.110"
WORKER_IP="192.168.56.111"
TOKEN_FILE="/vagrant/k3s-token"

echo "Attente du token du server..."

i=0
until [ -s "$TOKEN_FILE" ]; do
    i=$((i + 1))
    if [ "$i" -ge 120 ]; then
        echo "ERREUR : impossible de récupérer le token du server."
        exit 1
    fi
    sleep 2
done

TOKEN=$(cat "$TOKEN_FILE")

if [ -z "$TOKEN" ]; then
    echo "ERREUR : le token est vide."
    exit 1
fi

echo "Installation de K3s en mode agent..."

if ! command -v curl >/dev/null 2>&1; then
    echo "curl n'est pas installé. Installation..."
    apt-get update
    apt-get install -y curl
fi

if ! systemctl is-active --quiet k3s-agent; then
    curl -sfL https://get.k3s.io | \
        K3S_URL="https://${SERVER_IP}:6443" \
        K3S_TOKEN="$TOKEN" \
        INSTALL_K3S_EXEC="agent --node-ip=${WORKER_IP}" \
        sh -
fi

echo "K3s worker installé."
echo "Le worker est configuré pour rejoindre le server."