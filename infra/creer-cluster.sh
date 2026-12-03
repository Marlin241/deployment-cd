#!/usr/bin/env bash
# Crée le cluster k3d isolé. À lancer une fois, par un utilisateur autorisé à utiliser Docker.
# Usage : ./creer-cluster.sh <adresse-d-ecoute>
#   <adresse-d-ecoute> : adresse PRIVÉE jointe par le reverse proxy (passerelle de son réseau Docker).
set -euo pipefail
ECOUTE=${1:?adresse privée d\'écoute manquante}
ICI=$(cd "$(dirname "$0")" && pwd)

k3d cluster create biblioticket \
  --servers 1 \
  --servers-memory 3g \
  --api-port 127.0.0.1:6550 \
  --port "${ECOUTE}:8088:30080@server:0" \
  --volume biblioticket-donnees:/var/lib/rancher/k3s/storage@server:0 \
  --k3s-arg "--disable=traefik@server:0" \
  --k3s-arg "--disable=metrics-server@server:0" \
  --wait --timeout 180s

docker update --cpus 3 k3d-biblioticket-server-0

kubectl --context k3d-biblioticket apply -f "$ICI/../k8s/namespace.yaml"
kubectl --context k3d-biblioticket apply -f "$ICI/droits-deployeur.yaml"

# Fichier d'accès du runner (droits limités), à copier chez son utilisateur.
lire() { kubectl --context k3d-biblioticket -n biblioticket get secret deployeur-jeton -o "jsonpath={.data.$1}"; }
until [ -n "$(lire token)" ]; do sleep 1; done
umask 077
cat > "$ICI/kubeconfig-runner" <<KUBE
apiVersion: v1
kind: Config
clusters:
  - name: biblioticket
    cluster: {server: "https://127.0.0.1:6550", certificate-authority-data: "$(lire 'ca\.crt')"}
users:
  - name: deployeur
    user: {token: "$(lire token | base64 -d)"}
contexts:
  - name: biblioticket
    context: {cluster: biblioticket, user: deployeur, namespace: biblioticket}
current-context: biblioticket
KUBE
echo "Cluster prêt. Accès du runner : $ICI/kubeconfig-runner"
