
#!/bin/bash
set -e

sudo apt-get update
sudo apt-get install -y curl wget git ca-certificates

if ! command -v docker >/dev/null 2>&1; then
    echo "Installation de Docker..."
    sudo apt-get install -y docker.io
    sudo systemctl enable --now docker
fi

if ! command -v kubectl >/dev/null 2>&1; then
    echo "Installation de kubectl..."
    curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
    sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
    rm kubectl
fi

if ! command -v k3d >/dev/null 2>&1; then
    echo "Installation de k3d..."
    curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash
fi

docker --version
kubectl version --client
k3d version
