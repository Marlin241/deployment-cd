#!/usr/bin/env bash
# Installe le runner GitHub Actions sous un utilisateur dédié, sans sudo ni groupe docker.
# À lancer une fois avec sudo, depuis le dossier qui contient kubeconfig-runner et jeton-runner.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Lancer avec sudo." >&2; exit 1; }
ICI=$(cd "$(dirname "$0")" && pwd)
UTILISATEUR=bibliorunner
DEPOT=https://github.com/Marlin241/deployment-cd
VERSION_RUNNER=2.338.2
SOMME_RUNNER=baebf204307bac6193480852732f0aba2ae97b6c5597c244f4d5558390147c40
VERSION_KUBECTL=v1.35.11

[ -s "$ICI/kubeconfig-runner" ] && [ -s "$ICI/jeton-runner" ] || { echo "Fichiers manquants dans $ICI" >&2; exit 1; }

# k3s a besoin de davantage d'observateurs de fichiers que la valeur par défaut.
printf 'fs.inotify.max_user_instances = 512\nfs.inotify.max_user_watches = 524288\n' > /etc/sysctl.d/90-biblioticket.conf
/usr/sbin/sysctl -q -p /etc/sysctl.d/90-biblioticket.conf

id "$UTILISATEUR" &>/dev/null || useradd --create-home --shell /bin/bash "$UTILISATEUR"
chmod 700 "/home/$UTILISATEUR"
dans_son_compte() { runuser -u "$UTILISATEUR" -- env HOME="/home/$UTILISATEUR" PATH="/home/$UTILISATEUR/bin:/usr/bin:/bin" "$@"; }

dans_son_compte bash -euc "
  mkdir -p ~/bin ~/.kube ~/runner
  cd ~/bin
  curl -fsSLo kubectl https://dl.k8s.io/release/$VERSION_KUBECTL/bin/linux/amd64/kubectl
  echo \"\$(curl -fsSL https://dl.k8s.io/release/$VERSION_KUBECTL/bin/linux/amd64/kubectl.sha256)  kubectl\" | sha256sum -c -
  chmod 755 kubectl
  cd ~/runner
  curl -fsSLo runner.tar.gz https://github.com/actions/runner/releases/download/v$VERSION_RUNNER/actions-runner-linux-x64-$VERSION_RUNNER.tar.gz
  echo '$SOMME_RUNNER  runner.tar.gz' | sha256sum -c -
  tar xzf runner.tar.gz && rm runner.tar.gz
"
install -o "$UTILISATEUR" -g "$UTILISATEUR" -m 600 "$ICI/kubeconfig-runner" "/home/$UTILISATEUR/.kube/config"

/home/$UTILISATEUR/runner/bin/installdependencies.sh

dans_son_compte bash -euc "cd ~/runner && ./config.sh --unattended --replace --url $DEPOT --token '$(cat "$ICI/jeton-runner")' --name biblioticket-vps --labels biblioticket"
rm -f "$ICI/jeton-runner" "$ICI/kubeconfig-runner"

cd "/home/$UTILISATEUR/runner"
./svc.sh install "$UTILISATEUR"
SERVICE=$(cat .service)
mkdir -p "/etc/systemd/system/$SERVICE.d"
printf '[Service]\nMemoryMax=1G\nCPUQuota=100%%\nNoNewPrivileges=yes\nRestart=always\nRestartSec=15\n' > "/etc/systemd/system/$SERVICE.d/limites.conf"
systemctl daemon-reload
./svc.sh start
echo "Runner installé et démarré."
id "$UTILISATEUR"
