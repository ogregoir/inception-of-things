#!/bin/sh
set -eu

SERVER_IP="192.168.56.110"
TOKEN_FILE="/vagrant/k3s-token"

echo "Installation de K3s en mode server..."

if ! command -v curl >/dev/null 2>&1; then
    echo "curl n'est pas installé. Installation..."
    apt-get update
    apt-get install -y curl
fi

echo "Installation de curl pour installation k3s ..."

if ! systemctl is-active --quiet k3s; then
    curl -sfL https://get.k3s.io | \
        INSTALL_K3S_EXEC="server --node-ip=${SERVER_IP}" sh -
fi

echo "Attente du démarrage de K3s..."

i=0
until [ -s /var/lib/rancher/k3s/server/node-token ]; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
        echo "ERREUR : le token K3s n'a pas été généré."
        exit 1
    fi
    sleep 2
done

install -m 600 /var/lib/rancher/k3s/server/node-token "$TOKEN_FILE"

echo "K3s server installé."
echo "Token disponible pour le worker."