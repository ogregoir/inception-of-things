#!/bin/bash

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

cd "$PROJECT_ROOT"

# ==========================================
# CONFIGURATION
# ==========================================

CLUSTER_NAME="iot"
ARGOCD_NAMESPACE="argocd"
APP_NAMESPACE="dev"
APP_NAME="ogregoir"

GIT_REPO="https://github.com/ogregoir/inception-of-things.git"
APP_PATH="p3/confs"

# ==========================================
# COLORS
# ==========================================

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}       INCEPTION OF THINGS - P3${NC}"
echo -e "${GREEN}========================================${NC}"

# ==========================================
# CHECK PROJECT FILES
# ==========================================

if [ ! -f "p3/confs/deployment.yaml" ] || [ ! -f "p3/confs/service.yaml" ]; then
    echo -e "${RED}Error: Kubernetes configuration files not found.${NC}"
    echo "Run this script from the project root."
    exit 1
fi

# ==========================================
# INSTALL DEPENDENCIES
# ==========================================

echo -e "\n${YELLOW}[1/7] Installing dependencies...${NC}"

sudo apt-get update
sudo apt-get install -y curl wget git ca-certificates

# ==========================================
# INSTALL DOCKER
# ==========================================

echo -e "\n${YELLOW}[2/7] Checking Docker...${NC}"

if ! command -v docker >/dev/null 2>&1; then
    sudo apt-get install -y docker.io
fi

sudo systemctl enable --now docker

if ! groups "$USER" | grep -q '\bdocker\b'; then
    sudo usermod -aG docker "$USER"
    echo -e "${YELLOW}Docker group added. Activating it for this script...${NC}"
    sg docker -c "bash '$0'"
    exit $?
fi

docker --version

# ==========================================
# INSTALL KUBECTL
# ==========================================

echo -e "\n${YELLOW}[3/7] Checking kubectl...${NC}"

if ! command -v kubectl >/dev/null 2>&1; then
    curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
    sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
    rm kubectl
fi

kubectl version --client

# ==========================================
# INSTALL K3D
# ==========================================

echo -e "\n${YELLOW}[4/7] Checking k3d...${NC}"

if ! command -v k3d >/dev/null 2>&1; then
    curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash
fi

k3d version

# ==========================================
# CREATE K3D CLUSTER
# ==========================================

echo -e "\n${YELLOW}[5/7] Checking K3d cluster...${NC}"

if ! k3d cluster list | grep -q "$CLUSTER_NAME"; then
    k3d cluster create "$CLUSTER_NAME"
else
    echo "Cluster $CLUSTER_NAME already exists."
fi

kubectl config use-context "k3d-$CLUSTER_NAME"

kubectl wait --for=condition=Ready nodes --all --timeout=120s

# ==========================================
# CREATE NAMESPACES
# ==========================================

kubectl create namespace "$ARGOCD_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace "$APP_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# ==========================================
# INSTALL ARGO CD
# ==========================================

echo -e "\n${YELLOW}[6/7] Installing Argo CD...${NC}"

kubectl apply --server-side -n "$ARGOCD_NAMESPACE" \
    -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

echo "Waiting for Argo CD pods..."

kubectl wait --for=condition=Ready pods \
    --all -n "$ARGOCD_NAMESPACE" --timeout=300s

# ==========================================
# CREATE ARGO CD APPLICATION
# ==========================================

echo -e "\n${YELLOW}[7/7] Creating Argo CD application...${NC}"

kubectl apply -f - <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: $APP_NAME
  namespace: $ARGOCD_NAMESPACE
spec:
  project: default
  source:
    repoURL: $GIT_REPO
    targetRevision: HEAD
    path: $APP_PATH
  destination:
    server: https://kubernetes.default.svc
    namespace: $APP_NAMESPACE
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
EOF

# Force Argo CD to refresh the Git repository
kubectl annotate application "$APP_NAME" -n "$ARGOCD_NAMESPACE" \
    argocd.argoproj.io/refresh=hard --overwrite

# ==========================================
# WAIT FOR SYNCHRONIZATION
# ==========================================

echo -e "\n${YELLOW}Waiting for application synchronization...${NC}"

for i in $(seq 1 60); do
    SYNC_STATUS=$(kubectl get application "$APP_NAME" -n "$ARGOCD_NAMESPACE" \
        -o jsonpath='{.status.sync.status}' 2>/dev/null || echo "Unknown")

    HEALTH_STATUS=$(kubectl get application "$APP_NAME" -n "$ARGOCD_NAMESPACE" \
        -o jsonpath='{.status.health.status}' 2>/dev/null || echo "Unknown")

    echo "Sync: $SYNC_STATUS | Health: $HEALTH_STATUS"

    if [ "$SYNC_STATUS" = "Synced" ] && [ "$HEALTH_STATUS" = "Healthy" ]; then
        break
    fi

    sleep 5
done

# ==========================================
# FINAL STATUS
# ==========================================

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}          INSTALLATION STATUS${NC}"
echo -e "${GREEN}========================================${NC}"

kubectl get application "$APP_NAME" -n "$ARGOCD_NAMESPACE"
kubectl get pods -n "$APP_NAMESPACE"
kubectl get deployments -n "$APP_NAMESPACE"
kubectl get services -n "$APP_NAMESPACE"

# ==========================================
# ARGO CD LOGIN INFORMATION
# ==========================================

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}       ARGO CD LOGIN INFORMATION${NC}"
echo -e "${GREEN}========================================${NC}"

echo "URL: https://localhost:8080"
echo "Username: admin"

if kubectl get secret argocd-initial-admin-secret -n "$ARGOCD_NAMESPACE" >/dev/null 2>&1; then
    echo -n "Password: "
    kubectl get secret argocd-initial-admin-secret \
        -n "$ARGOCD_NAMESPACE" \
        -o jsonpath='{.data.password}' | base64 -d
    echo ""
else
    echo -e "${YELLOW}Initial admin secret not found.${NC}"
fi

echo ""
echo "To access Argo CD, run:"
echo "kubectl port-forward svc/argocd-server -n argocd 8080:443"

echo ""
echo "To test the application, run:"
echo "kubectl port-forward svc/$APP_NAME-playground -n $APP_NAMESPACE 8888:8888"

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}          INSTALLATION COMPLETE${NC}"
echo -e "${GREEN}========================================${NC}"

if [ "$SYNC_STATUS" != "Synced" ] || [ "$HEALTH_STATUS" != "Healthy" ]; then
    echo -e "${YELLOW}Warning: Application is not fully Synced and Healthy.${NC}"
    echo "Check with:"
    echo "kubectl describe application $APP_NAME -n $ARGOCD_NAMESPACE"
fi
