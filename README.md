# BiblioTicket – déploiement

Manifests Kubernetes et pipeline CD (examen DevOps, L3 Big Data, DIT – Groupe 2).

Application : <https://biblioticket.wemmo.app>

## Flux

1. Un push sur `backend-ci` ou `frontend-ci` lance les tests, publie l'image sur Docker Hub et envoie un `repository_dispatch`.
2. `cd.yml` inscrit le nouveau tag dans le manifest, le committe, crée le Secret, applique `k8s/`, attend le rolling update puis vérifie `/health`.

Un push sur `k8s/` redéploie aussi. Le pipeline ne se déclenche jamais sur une pull request.

## Contenu

| Dossier | Rôle |
|---|---|
| `k8s/` | namespace, deployments, services, volume persistant |
| `infra/` | installation du cluster, du runner et du reverse proxy (une seule fois) |
| `.github/workflows/cd.yml` | pipeline de déploiement |

## Règles sur la branche `main`

| Dépôt | Protection |
|---|---|
| `backend-ci`, `frontend-ci` | pull request obligatoire, tests verts avant de merger, ni écrasement de l'historique ni suppression. La règle vaut aussi pour le propriétaire. Aucune approbation imposée. |
| `deployment-cd` | ni écrasement de l'historique ni suppression. Pas de pull request obligatoire : le pipeline CD écrit les nouveaux tags directement sur `main`. |

La marche à suivre pour contribuer au code est détaillée dans les README de [backend-ci](https://github.com/Marlin241/backend-ci#travailler-à-plusieurs--à-lire-avant-de-coder) et [frontend-ci](https://github.com/Marlin241/frontend-ci#travailler-à-plusieurs--à-lire-avant-de-coder).

Pour modifier ce dépôt : passer par une branche et une pull request, par habitude. Avant de commencer, faire `git pull` : le pipeline y ajoute des commits à chaque déploiement.

En urgence, la protection se désactive dans *Settings → Branches*.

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

## Commandes utiles

```bash
kubectl -n biblioticket get pods,svc,pvc
kubectl -n biblioticket rollout status deployment/backend
kubectl -n biblioticket rollout history deployment/backend
kubectl -n biblioticket logs deployment/backend
kubectl -n biblioticket rollout undo deployment/backend
```
