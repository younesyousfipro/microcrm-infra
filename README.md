# MicroCRM — infrastructure non-prod (Azure)

Ressources Azure propres à MicroCRM : un coffre pour son certificat TLS et le réseau qui y mène.
Code Terraform et pipeline qui l'applique.

L'application ne tourne pas ici : elle est déployée dans le cluster partagé d'Orion.

| Dépôt | Contenu |
|---|---|
| **`microcrm-infra`** (ici) | ressources Azure de MicroCRM |
| [`microcrm`](https://gitlab.com/younesyousfipro-group/orion/microcrm) | code de l'application, images Docker, charts Helm |
| [`platform-infra`](https://gitlab.com/younesyousfipro-group/orion/platform-infra) | plateforme partagée : cluster AKS, gateway, runner, monitoring |


## Ce qui est créé

```
runner  (orion-np-cicd-vnet)    ◄─ peering ─►  microcrm-np-vnet  10.11.0.0/16
gateway (orion-np-ingress-vnet) ◄─ peering ─►    └─ microcrm-np-pe-snet  10.11.1.0/24
                                                      └─ private endpoint ─► coffre microcrm-np-kv-7njx
```

| Fichier | Contenu |
|---|---|
| `network.tf` | VNet, subnet et son NSG, peerings avec le runner et la gateway |
| `key-vault.tf` | coffre, règles du NSG, droit de lecture de la gateway |
| `terraform.tf`, `providers.tf`, `backend.tf` | versions, connexion à Azure, emplacement du state |

**Accès au coffre.** Il est fermé à Internet. Il faut à la fois un chemin réseau et un rôle Azure :

| Qui | Chemin | Droit |
|---|---|---|
| la gateway | son subnet et l'exception « services de confiance de Microsoft » du coffre | lire (*Key Vault Secrets User*) |
| l'équipe MicroCRM (`microcrm-np-devops-grp`) | le runner, par un tunnel SSH | importer le certificat (*Key Vault Certificates Officer*) |
| le pipeline de ce dépôt | — | aucun sur le contenu : il crée le coffre, il ne le lit pas |

**Le certificat se renouvelle à la main, tous les 90 jours** : [procédure pas à pas](docs/certificat-https.md).

Ce coffre est réservé au certificat : la gateway peut lire tout ce qu'il contient. Un autre besoin
(une base de données, par exemple) aurait son propre coffre.


## Ce que la plateforme fournit

Créé par `platform-infra`, **avant** ce dépôt : le resource group `microcrm-np-rg`, l'identité du
pipeline `microcrm-np-infra-id` et ses droits, le stockage du state, la zone DNS des coffres, les VNets du
runner et de la gateway.

Le coffre est construit par le module `key-vault` de `platform-infra`, appelé par un tag Git
(`modules-v1.1.0`). Pour changer de version : modifier le tag dans `key-vault.tf`, puis merge request.


## Pipeline

| Quand | Jobs | Accès à Azure |
|---|---|---|
| push sur une branche, merge request | `fmt` (mise en forme), `validate` (cohérence) | aucun |
| merge dans `main` | les mêmes, puis `plan` ─► `apply` (manuel) | identité `microcrm-np-infra-id`, par OIDC |

**Connexion à Azure (OIDC).** GitLab signe un jeton pour le job (« projet `microcrm-infra`, branche
`main` ») ; Azure le reconnaît et laisse le job agir sous cette identité le temps du job. **Aucun secret
n'est stocké dans GitLab.**

**Appliquer un changement :**

1. démarrer le runner s'il est éteint, sinon les jobs restent en *pending* :
   `az vm start -g orion-np-cicd-rg -n orion-np-runner-vm` ;
2. merge request verte, relue, fusionnée ;
3. pipeline de `main` : lire le log de `plan` (ce qui sera ajouté, modifié, **détruit**) ;
4. lancer `apply` à la main : il applique ce plan exact. Un plan périmé (state changé entre-temps) est
   refusé : relancer le pipeline.

**Essayer un changement avant de le pousser**, sans l'appliquer. Prérequis : `az login`, membre de
`microcrm-np-devops-grp` (state) **et** droit de lecture sur les VNets et la zone DNS de la plateforme (à ce
jour, l'équipe plateforme seulement), IP ouverte sur le stockage du state.

```sh
terraform init
terraform plan
```


## Réglages GitLab

À refaire si le projet est recréé :

| Où | Réglage |
|---|---|
| *Settings* → *CI/CD* → *Variables* | `ARM_CLIENT_ID` (celui de `microcrm-np-infra-id`), `ARM_TENANT_ID`, `ARM_SUBSCRIPTION_ID`, en *Protected* et *Masked* |
| *Settings* → *Repository* → *Protected branches* | `main` : *Allowed to push and merge* à *No one* ; toute modification passe par une merge request |
| *Settings* → *Merge requests* | *Pipelines must succeed* coché |

La protection de `main` est essentielle : Azure fait confiance à tout pipeline de cette branche.
