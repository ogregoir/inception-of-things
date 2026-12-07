
#!/usr/bin/env bash
set -Eeuo pipefail

# Inception of Things - P3
# Installe Docker, kubectl et k3d, cree le cluster,
# installe Argo CD et configure l'application GitOps.

CLUSTER_NAME="iot"
ARGOCD_NAMESPACE="argocd"
APP_NAMESPACE="dev"
APP_NAME="ogregoir"
REPO_URL="https://github.com/ogregoir/inception-of-things.git"
APP_PATH="p3/confs"
ARGOCD_MANIFEST_URL="https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml"

log() {
    printf '\n[%s] %s\n' "$(date '+%H:%M:%S')" "$*"
}

die() {
    echo "ERREUR: $*" >&2
    exit 1
}

# Detection automatique du dossier p3
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
P3_DIR="$(dirname "$SCRIPT_DIR")"
REPO_DIR="$(dirname "$P3_DIR")"

# Verification des fichiers necessaires
[[ -f "$P3_DIR/confs/deployment.yaml" ]] || die "deployment.yaml introuvable dans p3/confs."
[[ -f "$P3_DIR/confs/service.yaml" ]] || die "service.yaml introuvable dans p3/confs."

# On se place dans le dossier p3
cd "$P3_DIR"

# Ne pas lancer le script en root
if [[ "${EUID}" -eq 0 ]]; then
    die "Ne lance pas ce script avec sudo. Utilise : bash scripts/install.sh"
fi

command -v sudo >/dev/null 2>&1 || die "sudo n'est pas installe."

log "Installation des dependances de base"
sudo apt-get update
sudo apt-get install -y curl wget git ca-certificates gnupg apt-transport-https conntrack

# Docker
if ! command -v docker >/dev/null 2>&1; then
    log "Installation de Docker"
    sudo apt-get install -y docker.io
fi

sudo systemctl enable --now docker

# Groupe Docker
if ! getent group docker >/dev/null 2>&1; then
    sudo groupadd docker
fi

if ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
    log "Ajout de $USER au groupe docker"
    sudo usermod -aG docker "$USER"
fi

# Verification de l'acces Docker
if docker info >/dev/null 2>&1; then
    DOCKER_GROUP_ACTIVE=1
elif sg docker -c 'docker info >/dev/null 2>&1'; then
    DOCKER_GROUP_ACTIVE=0
else
    die "Docker ne repond pas. Verifie le service Docker."
fi

run_with_docker_group() {
    if [[ "$DOCKER_GROUP_ACTIVE" -eq 1 ]]; then
        "$@"
    else
        sg docker -c "$(printf '%q ' "$@")"
    fi
}

# kubectl
if ! command -v kubectl >/dev/null 2>&1; then
    log "Installation de kubectl"

    ARCH="$(dpkg --print-architecture)"

    case "$ARCH" in
        amd64) KUBECTL_ARCH="amd64" ;;
        arm64) KUBECTL_ARCH="arm64" ;;
        *) die "Architecture non prise en charge : $ARCH" ;;
    esac

    KUBECTL_VERSION="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"

    curl -fsSLo /tmp/kubectl \
        "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${KUBECTL_ARCH}/kubectl"

    sudo install -o root -g root -m 0755 /tmp/kubectl /usr/local/bin/kubectl
    rm -f /tmp/kubectl
fi

# k3d
if ! command -v k3d >/dev/null 2>&1; then
    log "Installation de k3d"
    curl -fsSL https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | sudo bash
fi

log "Versions installees"
docker --version
kubectl version --client
k3d version

# Cluster K3d
log "Verification du cluster K3d ${CLUSTER_NAME}"

if ! run_with_docker_group k3d cluster list | awk 'NR > 1 {print $1}' | grep -qx "$CLUSTER_NAME"; then
    log "Creation du cluster ${CLUSTER_NAME}"
    run_with_docker_group k3d cluster create "$CLUSTER_NAME"
else
    log "Le cluster ${CLUSTER_NAME} existe deja."
fi

kubectl config use-context "k3d-${CLUSTER_NAME}"

log "Attente du noeud Kubernetes"
kubectl wait --for=condition=Ready node --all --timeout=180s

# Namespaces
log "Creation/verifications des namespaces"

kubectl create namespace "$ARGOCD_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace "$APP_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# Argo CD
log "Installation ou mise a jour d'Argo CD"

kubectl apply --server-side --force-conflicts \
    -n "$ARGOCD_NAMESPACE" \
    -f "$ARGOCD_MANIFEST_URL"

log "Attente du demarrage d'Argo CD"

kubectl wait --for=condition=Ready pods \
    --all -n "$ARGOCD_NAMESPACE" --timeout=600s

# Application Argo CD
log "Configuration de l'application Argo CD ${APP_NAME}"

kubectl apply -f - <<MANIFEST
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: ${APP_NAME}
  namespace: ${ARGOCD_NAMESPACE}
spec:
  project: default
  source:
    repoURL: ${REPO_URL}
    targetRevision: HEAD
    path: ${APP_PATH}
  destination:
    server: https://kubernetes.default.svc
    namespace: ${APP_NAMESPACE}
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
MANIFEST

# Rafraichissement Git
log "Rafraichissement du depot Git"

kubectl annotate application "$APP_NAME" \
    -n "$ARGOCD_NAMESPACE" \
    argocd.argoproj.io/refresh=hard --overwrite

# Attente synchronisation
log "Attente de la synchronisation Argo CD (maximum 5 minutes)"

SYNC_STATUS=""
HEALTH_STATUS=""

for _ in $(seq 1 60); do
    SYNC_STATUS="$(kubectl get application "$APP_NAME" -n "$ARGOCD_NAMESPACE" -o jsonpath='{.status.sync.status}' 2>/dev/null || true)"
    HEALTH_STATUS="$(kubectl get application "$APP_NAME" -n "$ARGOCD_NAMESPACE" -o jsonpath='{.status.health.status}' 2>/dev/null || true)"

    if [[ "$SYNC_STATUS" == "Synced" && "$HEALTH_STATUS" == "Healthy" ]]; then
        break
    fi

    sleep 5
done

# Etat final
log "Etat final de l'application"

kubectl get application "$APP_NAME" -n "$ARGOCD_NAMESPACE" || true
kubectl get pods -n "$APP_NAMESPACE" || true
kubectl get deployments,services -n "$APP_NAMESPACE" || true

cat <<INFO

Installation terminee.

Interface Argo CD :
  kubectl port-forward svc/argocd-server -n ${ARGOCD_NAMESPACE} 8080:443

Ouvre ensuite :
  https://localhost:8080

Identifiant initial : admin

Mot de passe initial :
  kubectl get secret argocd-initial-admin-secret -n ${ARGOCD_NAMESPACE} -o jsonpath='{.data.password}' | base64 -d; echo

Test de l'application :
  kubectl port-forward svc/ogregoir-playground -n ${APP_NAMESPACE} 8888:8888

Puis :
  curl http://localhost:8888

Change le mot de passe initial Argo CD apres la premiere connexion.

INFO

if [[ "$SYNC_STATUS" != "Synced" || "$HEALTH_STATUS" != "Healthy" ]]; then
    echo "ATTENTION : Argo CD n'a pas atteint Synced/Healthy dans le delai imparti."
    echo "Diagnostic : kubectl describe application ${APP_NAME} -n ${ARGOCD_NAMESPACE}"
fi
