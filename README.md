# BiblioTicket – déploiement

Manifests Kubernetes et pipeline CD (examen DevOps, L3 Big Data, DIT – Groupe 2).

Application : <https://biblioticket.wemmo.app>

## Sommaire

[Flux](#flux) · [Contenu](#contenu) · [Manifests](#manifests-kubernetes) · [Pipeline CD](#pipeline-cd) · [Secrets](#secrets-et-variables-github) · [Commandes kubectl](#commandes-kubectl) · [Déployer et revenir en arrière](#déployer-et-revenir-en-arrière) · [Preuves](#rolling-update-et-persistance) · [Installation](#installation-du-serveur-une-seule-fois) · [Dépannage](#dépannage) · [Branche main](#règles-sur-la-branche-main)

## Flux

```
backend-ci / frontend-ci                      deployment-cd                       serveur
push sur main                                                                     
 └ tests ─ image Docker ─ Docker Hub ─ repository_dispatch ─► cd.yml ─ kubectl apply ─► k3d
```

1. Un push sur `main` de `backend-ci` ou `frontend-ci` lance les tests, publie l'image sur Docker Hub (tag : 7 premiers caractères du commit, plus `latest`) et envoie un `repository_dispatch` de type `nouvelle-image`.
2. `cd.yml` inscrit le nouveau tag dans le manifest, le committe, puis déploie.

Un push qui modifie `k8s/` ou `cd.yml` redéploie aussi, et on peut lancer le pipeline à la main (*Actions → CD → Run workflow*). Il ne se déclenche jamais sur une pull request : il s'exécute sur notre serveur.

Images : [biblioticket-backend](https://hub.docker.com/r/marlin241/biblioticket-backend) et [biblioticket-frontend](https://hub.docker.com/r/marlin241/biblioticket-frontend).

## Contenu

| Dossier | Rôle |
|---|---|
| `k8s/` | ce qui tourne dans le cluster |
| `infra/` | installation du cluster, du runner et du reverse proxy (une seule fois) |
| `.github/workflows/cd.yml` | pipeline de déploiement |

## Manifests Kubernetes

```
Internet ─► Caddy (HTTPS) ─► Service frontend (NodePort 30080) ─► 2 pods Nginx
                                                                     │ /api, /docs, /health
                                                                     ▼
                                          Service backend (8000) ─► 2 pods FastAPI
                                                                     │
                                          Service database (5432) ─► 1 pod PostgreSQL ─► volume
```

| Fichier | Objet | À retenir |
|---|---|---|
| `namespace.yaml` | Namespace `biblioticket` | niveau de sécurité `baseline` : pas de pod privilégié |
| `frontend-deployment.yaml` | Deployment, 2 réplicas | Nginx sans droits root ; transmet l'API au Service `backend` |
| `frontend-service.yaml` | Service NodePort | seule entrée depuis l'extérieur du cluster |
| `backend-deployment.yaml` | Deployment, 2 réplicas | FastAPI ; mots de passe lus dans le Secret |
| `backend-service.yaml` | Service interne | répartit les requêtes entre les pods |
| `database-deployment.yaml` | Deployment, 1 réplica | PostgreSQL 16 |
| `database-service.yaml` | Service interne | nom `database`, utilisé par le backend |
| `database-pvc.yaml` | PersistentVolumeClaim de 1 Gio | les données survivent au remplacement du pod |

### Les réglages importants

| Réglage | Effet |
|---|---|
| `strategy: RollingUpdate`, `maxUnavailable: 0`, `maxSurge: 1` | un nouveau pod doit être prêt avant qu'un ancien soit retiré |
| `readinessProbe` | un pod ne reçoit des requêtes que lorsqu'il répond (le backend vérifie aussi la base avec `/health`) |
| `livenessProbe` | un pod bloqué est redémarré ; celle du backend (`/health/live`) ne dépend pas de la base |
| `preStop: sleep 5` | le Service cesse d'envoyer des requêtes au pod avant son arrêt |
| `strategy: Recreate` (base) | deux PostgreSQL n'écrivent jamais sur le même volume |
| `resources` | limite la mémoire et le processeur de chaque pod |
| `runAsNonRoot`, `automountServiceAccountToken: false` | les conteneurs ne tournent pas en root et n'ont aucun accès à l'API Kubernetes |

Il n'y a pas de fichier `secret.yaml` : un mot de passe ne doit jamais être écrit dans un dépôt. Le pipeline crée le Secret `biblioticket-secrets` à partir des secrets GitHub.

## Pipeline CD

Fichier : [`.github/workflows/cd.yml`](.github/workflows/cd.yml). Un seul runner : les déploiements passent un par un.

| Étape | Ce qu'elle fait | Si elle échoue |
|---|---|---|
| Récupération des manifests | prend la dernière version de `main` | rien n'est changé |
| Accès au cluster | vérifie que le runner atteint le namespace | cluster arrêté ou accès invalide |
| Mise à jour du tag de l'image | accepte seulement `backend` ou `frontend` et un tag de 7 caractères, puis committe « Déploiement : composant tag » | demande refusée |
| Namespace et Secret | crée ou met à jour le Secret ; le fichier temporaire est supprimé | un secret GitHub manque |
| Application des manifests | `kubectl apply -f k8s/` | manifest invalide |
| Attente du rolling update | attend la base, le backend puis le frontend (4 minutes chacun) | image absente ou pod qui ne démarre pas ; les anciens pods du backend et du frontend continuent de répondre |
| Vérification de santé | appelle `/health` sur l'adresse publique | application injoignable |
| Notification | résumé du résultat et liste des pods sur la page du run | s'exécute toujours |

Historique des déploiements : onglet [Actions](https://github.com/Marlin241/deployment-cd/actions) et commits « Déploiement : … ».

## Architecture sur le serveur

Cluster k3d (k3s dans Docker) limité à 3 CPU et 3 Go. L'API Kubernetes n'écoute qu'en local ; un reverse proxy Caddy publie le frontend en HTTPS. Le runner GitHub Actions tourne sous un utilisateur dédié, sans sudo ni Docker, avec un compte Kubernetes limité au namespace `biblioticket`.

## Secrets et variables GitHub

| Nom | Rôle |
|---|---|
| `POSTGRES_PASSWORD` | mot de passe de la base (fixé à sa création) |
| `JWT_SECRET` | signature des jetons |
| `SEED_PASSWORD_ADMIN`, `SEED_PASSWORD_BIBLIOTHECAIRE`, `SEED_PASSWORD_ETUDIANT` | comptes de test |
| `APP_URL` (variable) | adresse vérifiée après déploiement |

Les dépôts `backend-ci` et `frontend-ci` utilisent `DOCKERHUB_TOKEN` et `DEPLOY_TOKEN` (jeton limité à ce dépôt, droit « Contents : read and write »).

## Commandes kubectl

À lancer sur le serveur (accès réservé à l'administrateur). Sans accès, le résumé de chaque run dans *Actions* montre les deployments et les pods.

### Observer

| Commande | Ce qu'elle montre |
|---|---|
| `kubectl -n biblioticket get pods,svc,pvc` | pods, services et volume |
| `kubectl -n biblioticket get deployments -o wide` | version d'image de chaque composant |
| `kubectl -n biblioticket describe pod <nom-du-pod>` | détail et événements d'un pod |
| `kubectl -n biblioticket logs deployment/backend --tail=50` | derniers journaux du backend |
| `kubectl -n biblioticket get events --sort-by=.lastTimestamp` | ce qui s'est passé récemment |

### Mettre à jour et contrôler

| Commande | Effet |
|---|---|
| `kubectl apply -f k8s/` | applique les manifests |
| `kubectl -n biblioticket rollout status deployment/backend` | suit un rolling update |
| `kubectl -n biblioticket rollout history deployment/backend` | liste les révisions |
| `kubectl -n biblioticket rollout restart deployment/backend` | remplace les pods un à un, sans changer de version |
| `kubectl -n biblioticket rollout undo deployment/backend` | revient à la révision précédente (urgence) |
| `kubectl -n biblioticket scale deployment/backend --replicas=3` | change le nombre de pods |
| `kubectl -n biblioticket exec deployment/database -- psql -U biblioticket -d biblioticket -c "\dt"` | liste les tables |

`rollout undo` et `scale` sont provisoires : le déploiement suivant réapplique ce qui est écrit dans `k8s/`.

## Déployer et revenir en arrière

Déploiement normal : merger une pull request dans `backend-ci` ou `frontend-ci`. Rien d'autre à faire.

Revenir à une version précédente, en gardant le dépôt à jour (le tag est visible sur Docker Hub et dans les commits « Déploiement : … ») :

```bash
gh api repos/Marlin241/deployment-cd/dispatches \
  -f event_type=nouvelle-image \
  -f "client_payload[composant]=backend" \
  -f "client_payload[tag]=d977699"
```

La version en ligne se lit sur <https://biblioticket.wemmo.app/health>.

## Rolling update et persistance

Essais du 3 décembre 2026 sur l'application en ligne.

**Mise à jour sans coupure.** `/health` a été interrogé en continu (une demi-seconde de pause entre deux requêtes) pendant que le backend passait à la version précédente ([run](https://github.com/Marlin241/deployment-cd/actions/runs/47114215100)) puis revenait à l'actuelle ([run](https://github.com/Marlin241/deployment-cd/actions/runs/47114443799)). Résultat : **229 requêtes, 0 échec**. Pendant la bascule, les deux versions répondent en alternance.

**Persistance.** Un ticket a été créé, puis le pod de la base supprimé (`kubectl -n biblioticket delete pod -l app=database`). Kubernetes en a recréé un sur le même volume : la liste des tickets était **identique avant et après**.

Limite : la base n'a qu'un seul pod. Son remplacement interrompt brièvement les fonctions qui en dépendent. Aucune sauvegarde automatique de la base n'est en place.

## Installation du serveur (une seule fois)

Déjà faite. Pour la refaire sur une autre machine avec Docker, k3d et kubectl :

1. `infra/creer-cluster.sh <adresse-privée>` : crée le cluster, le namespace et le compte limité du runner.
2. Placer dans `infra/` le jeton d'enregistrement du runner (fichier `jeton-runner`), puis `sudo infra/installer-runner.sh`.
3. Copier `infra/biblioticket.caddy` dans les sites de Caddy, remplacer `@ADRESSE@`, valider et recharger.
4. Créer l'enregistrement DNS, puis les secrets et la variable GitHub ci-dessus.
5. Lancer le workflow CD à la main.

Supprimer le cluster efface l'application ; les données sont dans le volume Docker `biblioticket-donnees`.

## Dépannage

| Symptôme | À vérifier |
|---|---|
| Le run reste « Queued » | le runner est arrêté (*Settings → Actions → Runners*) |
| Pod en `ImagePullBackOff` | le tag n'existe pas sur Docker Hub |
| Pod en `CrashLoopBackOff` | `kubectl -n biblioticket logs <nom-du-pod> --previous` |
| Pod jamais prêt | `describe pod` : sonde en échec, souvent la base injoignable |
| La CI réussit mais rien ne se déploie | jeton `DEPLOY_TOKEN` expiré (3 mars 2027) |
| La CI échoue à la publication de l'image | jeton `DOCKERHUB_TOKEN` expiré (validité 90 jours) |

## Règles sur la branche `main`

| Dépôt | Protection |
|---|---|
| `backend-ci`, `frontend-ci` | pull request obligatoire, tests verts avant de merger, validation du responsable (`@Marlin241`) exigée via `.github/CODEOWNERS` et une règle GitHub, ni écrasement de l'historique ni suppression. Le responsable peut merger ses propres pull requests, mais pas pousser directement ni passer outre les tests. |
| `deployment-cd` | ni écrasement de l'historique ni suppression. Pas de pull request obligatoire : le pipeline CD écrit les nouveaux tags directement sur `main`. |

La marche à suivre pour contribuer au code est détaillée dans les README de [backend-ci](https://github.com/Marlin241/backend-ci#travailler-à-plusieurs--à-lire-avant-de-coder) et [frontend-ci](https://github.com/Marlin241/frontend-ci#travailler-à-plusieurs--à-lire-avant-de-coder).

Pour modifier ce dépôt : passer par une branche et une pull request, par habitude. Avant de commencer, faire `git pull` : le pipeline y ajoute des commits à chaque déploiement.

En urgence, la protection se désactive dans *Settings → Branches*.
