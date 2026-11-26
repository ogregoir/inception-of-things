#!/bin/sh
set -eu

SERVER_IP="192.168.56.110"
TOKEN_FILE="/vagrant/k3s-token"
CONF_DIR="/vagrant/confs"

cat > /etc/resolv.conf <<EOF
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF

echo "configure DNS ok."

if ! command -v curl >/dev/null 2>&1; then
    apt-get update
    apt-get install -y curl
fi

echo "k3s installation"

if ! systemctl is-active --quiet k3s; then
    curl -sfL https://get.k3s.io | \
        INSTALL_K3S_EXEC="server --node-ip=${SERVER_IP}" sh -
fi

echo "Wait K3s"

i=0
until k3s kubectl get nodes >/dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
        echo "ERREUR : K3s ne démarre pas."
        exit 1
    fi
    sleep 5
done

k3s kubectl wait --for=condition=Ready node --all --timeout=300s

echo "K3s ok."
echo "Wait Traefik"


i=0
until k3s kubectl get deployment traefik -n kube-system >/dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
        echo "ERREUR : le déploiement Traefik n'a pas été créé."
        k3s kubectl get pods -n kube-system
        exit 1
    fi
    sleep 5
done

k3s kubectl rollout status deployment/traefik \
    -n kube-system --timeout=300s

echo "Traefik ok."

echo "Save token"

if [ -s /var/lib/rancher/k3s/server/node-token ]; then
    install -m 600 /var/lib/rancher/k3s/server/node-token "$TOKEN_FILE"
fi

echo " Deployment"

if [ ! -d "$CONF_DIR" ]; then
    echo "ERREUR : le dossier $CONF_DIR est introuvable."
    exit 1
fi

if ! find "$CONF_DIR" -maxdepth 1 -type f -name '*.yaml' | grep -q .; then
    echo "ERREUR : aucun fichier .yaml trouvé dans $CONF_DIR."
    exit 1
fi

k3s kubectl apply -f "$CONF_DIR/"

echo "wait app"

k3s kubectl wait --for=condition=Ready pods \
    --all --timeout=300s

echo " Installation done !"

