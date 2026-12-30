# Obtenir ou renouveler le certificat HTTPS

À faire **tous les 90 jours**, à la main, depuis un poste de travail. Compter 15 minutes, sans coupure
pour les visiteurs. Commencer un mois avant la date de fin.

Pour connaître cette date, depuis n'importe où :

```sh
NAME=orion-np.francecentral.cloudapp.azure.com
echo | openssl s_client -connect "$NAME:443" -servername "$NAME" 2>/dev/null | openssl x509 -noout -enddate
```


## Comprendre avant de lancer

Un seul certificat sert à `staging` (port 443) et à `dev` (port 8443) : il porte sur le nom, pas sur le port.
Il est signé par **Let's Encrypt**, une autorité publique et gratuite, reconnue par les navigateurs.

Avant de signer, Let's Encrypt veut la preuve que l'adresse est à nous :

```
1. poste           ── « je veux un certificat pour cette adresse » ──►  Let's Encrypt
2. Let's Encrypt   ── appelle l'adresse avec un code, sur le port 80 ──►  gateway ──►  front de staging
3. front           ── répond : le code + l'empreinte de notre compte ──►  Let's Encrypt
4. Let's Encrypt   ── certificat signé ──►  poste
5. poste           ── certificat et clé privée, par le runner ──►  coffre microcrm-np-kv-7njx
6. gateway         ── lit le coffre toutes les 4 heures et installe le nouveau certificat
```

Les étapes 2, 3, 4 et 6 sont automatiques. Le front sait déjà répondre (`front/Caddyfile`, dépôt `microcrm`).

| Mot | Ce que c'est | Secret ? |
|---|---|---|
| **compte Let's Encrypt** | une paire de clés créée par `acme.sh`, sans mot de passe ni email | la clé privée, oui : `~/.acme.sh/ca` |
| **empreinte** (*thumbprint*) | l'identifiant de ce compte, écrit dans `microcrm` (`helm/microcrm/values-staging.yaml`) | non |
| **PFX** | un fichier qui réunit le certificat, sa chaîne et sa clé privée ; seul format lu par la gateway | oui |


## 1. Vérifier les prérequis

**Sur le poste** :

- `az` et `acme.sh` (`brew install azure-cli acme.sh`) ;
- une session `az login` d'un membre du groupe `microcrm-np-devops-grp`, le seul à pouvoir importer un certificat.
  Être *Owner* de l'abonnement ne suffit pas : ce rôle gère le coffre, il ne donne pas accès à son contenu ;
- l'accès SSH au runner, avec l'alias `orion-runner` (README de `platform-infra`). À demander à l'équipe plateforme,
  qui autorise la clé et l'adresse IP du poste. **Si l'IP a changé, le tunnel ne s'ouvrira pas.**

**Dans Azure**, ces trois éléments doivent être allumés :

```sh
az vm start -g orion-np-cicd-rg -n orion-np-runner-vm                    # le chemin vers le coffre
az aks start -g orion-np-aks-rg -n orion-np-aks                          # staging, qui répond à Let's Encrypt
az network application-gateway start -g orion-np-ingress-rg -n orion-np-appgw   # l'entrée publique
```


## 2. Vérifier que staging répondra

Afficher l'empreinte du compte. La commande crée le compte s'il n'existe pas sur ce poste :

```sh
acme.sh --register-account --server letsencrypt
```

Puis jouer le rôle de Let's Encrypt, avec un faux code :

```sh
NAME=orion-np.francecentral.cloudapp.azure.com
curl -sL "http://$NAME/.well-known/acme-challenge/test"; echo
```

Réponse attendue : `test.` suivi de **la même empreinte**.

| Réponse | Cause | Que faire |
|---|---|---|
| une autre empreinte | nouveau poste, donc nouveau compte | mettre la nouvelle dans `acmeThumbprint` (`microcrm`, `helm/microcrm/values-staging.yaml`), en `fix:`, merge request, puis `deploy-staging` |
| une page HTML | la règle du front manque | vérifier la version déployée dans `staging` (1.5.0 au minimum) |
| erreur 502 ou aucune réponse | cluster ou gateway éteints | étape 1 |

Ne pas continuer tant que la réponse n'est pas bonne : Let's Encrypt n'accepte que 5 échecs par heure.


## 3. Demander le certificat

```sh
acme.sh --issue --stateless --server letsencrypt --keylength 2048 -d "$NAME"
```

- `--stateless` : aucun fichier à déposer, le front sait déjà répondre ;
- `--server letsencrypt` : sans cette option, `acme.sh` s'adresse à une autre autorité ;
- `--keylength 2048` : clé RSA de 2048 bits.

Attendu, en moins d'une minute : `Cert success.`

`Skipping. Next renewal time is…` : `acme.sh` trouve l'ancien certificat encore trop récent. Ajouter `--force` pour
renouveler quand même. Limite : 5 certificats identiques par semaine.


## 4. Fabriquer le PFX

```sh
PFX_PASSWORD=$(openssl rand -hex 16)
acme.sh --to-pkcs12 -d "$NAME" --password "$PFX_PASSWORD"
```

Attendu : `Success, PFX has been exported to: …`

Le mot de passe est tiré au hasard et ne sert qu'à l'import suivant : inutile de le noter, mais rester dans le même
terminal.


## 5. Importer dans le coffre

Le coffre est fermé à Internet : on passe par le runner, qui est dans le réseau privé.

```sh
ssh -D 1080 -N orion-runner        # autre terminal : le tunnel, à laisser ouvert (n'affiche rien)
```

```sh
HTTPS_PROXY=socks5h://localhost:1080 az keyvault certificate import \
  --vault-name microcrm-np-kv-7njx --name microcrm-tls \
  --file "$HOME/.acme.sh/$NAME/$NAME.pfx" --password "$PFX_PASSWORD" \
  --query "{name:name, expires:attributes.expires}"
```

Attendu : `microcrm-tls` et une date de fin 90 jours plus tard.

**Garder le nom `microcrm-tls`** : l'import ajoute une version, et la gateway prend toujours la plus récente. Avec un autre
nom, elle garderait l'ancien certificat.

| Erreur | Cause |
|---|---|
| `Forbidden`, `Public network access is disabled` ou `not an approved private link` | la commande ne passe pas par le tunnel : vérifier `HTTPS_PROXY` |
| `Forbidden`, `Caller is not authorized` | mauvais compte (`az account show`) ou pas membre du groupe |
| connexion refusée sur le port 1080 | tunnel fermé |


## 6. Vérifier

La gateway prend le nouveau certificat en 4 heures au plus. Relancer ensuite la commande du début de cette page : la date
doit avoir changé. Vérifier aussi `dev`, avec le port 8443.


## 7. Nettoyer

Une fois la nouvelle date vue sur la gateway, effacer du poste la clé privée et le PFX :

```sh
rm -r "$HOME/.acme.sh/$NAME"
```

**Garder `~/.acme.sh/ca`** : c'est la clé du compte. Sans elle, l'empreinte change et il faut redéployer `staging` (étape 2).


## Regarder le contenu du coffre

Le portail Azure n'affiche pas les certificats : la page est ouverte par le navigateur, qui n'est pas dans le réseau privé.
Tunnel ouvert, avec un compte du groupe :

```sh
HTTPS_PROXY=socks5h://localhost:1080 az keyvault certificate list --vault-name microcrm-np-kv-7njx \
  --query "[].{name:name, expires:attributes.expires}" -o table
```


## Limites connues

- **Rien ne prévient avant la fin du certificat** : la date est à noter dans un agenda.
- **La clé privée passe par le poste** le temps de l'opération, d'où l'étape 7.
- **Automatiser** : un pipeline planifié pourrait lancer les étapes 3 à 5. Il lui faudrait la clé du compte et le droit
  d'écrire dans le coffre, soit quelques heures de travail.
