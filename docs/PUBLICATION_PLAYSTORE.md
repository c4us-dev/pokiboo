# Publier Pokiboo sur le Google Play Store

Ce guide couvre la première publication, puis chaque mise à jour.
Identifiant de l'app : **`com.c4uslabs.pokiboo`**. Il est définitif dès le premier envoi.

---

## 1. Créer le compte développeur (une seule fois)

1. Va sur <https://play.google.com/console/signup>.
2. Choisis le type de compte.
   - **Organisation** (recommandé si C4US est une entreprise enregistrée) :
     - il faut un numéro **D-U-N-S** (gratuit, à demander sur <https://www.dnb.com/duns.html>, compte quelques jours) ;
     - publication en production possible directement après les tests.
   - **Personnel** :
     - plus rapide à ouvrir ;
     - mais Google impose un **test fermé avec au moins 12 testeurs pendant 14 jours** avant la production.
3. Paie les frais d'inscription : **25 $**, une seule fois.
4. Fais la vérification d'identité demandée : pièce d'identité, téléphone et adresse.

---

## 2. La clé de signature (déjà créée)

- **Fichier de la clé** : `~/.pokiboo/upload-keystore.jks`.
- **Mots de passe** : dans `mft/android/key.properties` (ignoré par git), avec une copie dans `~/.pokiboo/key.properties.sauvegarde`.
- **Sauvegarde, à faire maintenant** : copie le dossier `~/.pokiboo` sur une clé USB ou dans un coffre-fort de mots de passe (Bitwarden, 1Password…). Ne le mets **jamais** sur GitHub.
- **Si la clé est perdue** : au premier envoi, garde l'option **« Signature d'application par Google Play »**, activée par défaut. Avec elle, une clé perdue se remplace sur simple demande à Google. Sans elle, une clé perdue signifie qu'on ne peut plus jamais mettre l'app à jour.

---

## 3. Fabriquer le fichier à envoyer

```bash
cd ~/Desktop/projects-perso/mft
flutter build appbundle --release
```

- **Fichier produit** : `build/app/outputs/bundle/release/app-release.aab`.
- **Avertissement « failed to strip debug symbols »** : sans gravité, le fichier est bon. Il vient d'un outil Android manquant. Pour le faire disparaître : Android Studio → Settings → Android SDK → SDK Tools → cocher **Android SDK Command-line Tools**, puis lancer `flutter doctor --android-licenses`.

---

## 4. Créer l'application dans la Play Console

**Créer une application** :
- nom : `Pokiboo` ;
- langue : Français ;
- type : Application ;
- gratuite.

### 4.1 Fiche du Play Store (Croissance → Présence sur le Store → Fiche principale)

**Description courte** (80 caractères maximum) :

```
Caisse, stock et ventes pour votre boutique, même sans connexion internet.
```

**Description complète** :

```
Pokiboo est la caisse simple et rapide pour les commerçants : boutiques, maquis, quincailleries, salons, pharmacies, dépôts…

VENDEZ EN QUELQUES SECONDES
• Ajoutez les produits au panier d'un geste ou en scannant leur code-barres
• Encaissez en espèces, Orange Money, Moov Money, Wave ou SANK
• Vendez à crédit et suivez ce que vos clients vous doivent
• Imprimez ou partagez le reçu

GÉREZ VOTRE STOCK
• Quantités mises à jour automatiquement à chaque vente
• Alerte quand un produit passe sous son seuil
• Prix d'achat, prix de vente et marge calculée automatiquement

FONCTIONNE SANS INTERNET
• Continuez à vendre même sans connexion
• Tout se synchronise automatiquement dès le retour du réseau

PLUSIEURS BUSINESS, PLUSIEURS VENDEURS
• Gérez plusieurs boutiques depuis un seul compte
• Ajoutez vos employés avec leur propre code PIN

SUIVEZ VOTRE ACTIVITÉ
• Ventes, dépenses et bénéfice de la journée
• Historique des ventes par date

Pokiboo est une solution C4US (Challenge For Us).
Assistance par WhatsApp : +226 61 61 61 34
```

**Éléments graphiques** (dossier `mft/store/`) :
- icône de l'application : `icone-512.png` ;
- image de présentation : `banniere-1024x500.png` ;
- captures d'écran du téléphone : **au moins 2, idéalement 4 à 8**. Prends-les sur ton téléphone avec des données propres : accueil, caisse, panier, ventes, formulaire produit avec la marge.

**Coordonnées** :
- e-mail de contact : obligatoire et public, de préférence une adresse C4US et pas une adresse personnelle ;
- téléphone (facultatif) : +226 61 61 61 34.

### 4.2 Contenu de l'application (Règles → Contenu de l'application)

- **Règles de confidentialité** : `https://api.c4uslabs.io/pokiboo/confidentialite.html`. Cette page est disponible une fois la branche backend `version-app` fusionnée et déployée.
- **Accès à l'application** : « Tout ou partie des fonctionnalités sont restreintes ».
  - Donne à Google un **compte de démonstration** : e-mail et code PIN d'un compte de test avec un business et quelques produits.
  - Sans ce compte, la publication est refusée.
- **Annonces** : non, l'app ne contient pas de publicité.
- **Classification du contenu** : remplis le questionnaire (catégorie « Utilitaire / Productivité », aucun contenu sensible). Résultat attendu : tout public.
- **Public cible** : 18 ans et plus.
- **Application gouvernementale** : non.
- **Fonctionnalités financières** : aucune. L'app enregistre des ventes mais n'effectue pas de paiement.
- **Suppression de compte** : URL `https://api.c4uslabs.io/pokiboo/confidentialite.html#suppression`.

**Sécurité des données** :

| Question | Réponse |
|---|---|
| L'app collecte-t-elle des données ? | Oui |
| Chiffrées pendant le transfert ? | Oui (HTTPS) |
| L'utilisateur peut-il demander la suppression ? | Oui |
| Données partagées avec des tiers ? | Non |
| **Infos personnelles** : nom, e-mail, téléphone | Collectées. Finalités : fonctionnement de l'app, gestion du compte. Obligatoires. |
| **Photos** | Collectées. Finalité : fonctionnement de l'app. Facultatives. |
| **Position** : précise et approximative | Collectées. Finalité : fonctionnement de l'app. Facultatives (seulement via « Me localiser »). |
| **Infos financières** : autres (ventes, dépenses saisies par le commerçant) | Collectées. Finalité : fonctionnement de l'app. Obligatoires. |

---

## 5. Tester avant de publier

1. **Tests → Test interne** :
   - crée une liste de testeurs (adresses Gmail) ;
   - envoie `app-release.aab` ;
   - partage le lien d'inscription.
2. **Les testeurs installent depuis le lien.**
   - Ceux qui ont l'ancienne version de test (installée par câble) doivent d'abord synchroniser.
   - Ils désinstallent ensuite l'ancienne app, qui est considérée comme une autre application.
3. **Compte personnel uniquement** : passe en **Test fermé** avec au moins 12 testeurs actifs pendant 14 jours.
4. **Production → Créer une release** : envoie le même `.aab` ou un plus récent, puis soumets à l'examen. Le premier examen prend en général de quelques jours à une semaine.

---

## 6. Publier une mise à jour

1. **Augmenter le numéro de version** dans `pubspec.yaml` :
   - format : `version: 1.0.1+2` ;
   - la partie avant le `+` est le nom de version affiché ;
   - le nombre après le `+` est le **numéro de build** : il doit **toujours augmenter** (1, 2, 3…), sinon le Play Store refuse le fichier.
2. Lancer `flutter build appbundle --release`.
3. Dans la Play Console, Production → Créer une release → envoyer le `.aab`.
4. Une fois la version **en ligne sur le Store**, mettre à jour le serveur (étape suivante).

### Le système de mise à jour dans l'app

L'app interroge `https://api.c4uslabs.io/app/version` au démarrage, puis au plus une fois par heure quand on revient dans l'app. Le serveur se règle par variables d'environnement, **sans redéployer le code** : il suffit de redémarrer le conteneur.

| Variable | Rôle |
|---|---|
| `APP_ANDROID_LATEST_BUILD` | Dernier numéro de build publié. En dessous, l'app **propose** la mise à jour : elle la télécharge en arrière-plan via Google Play, puis affiche « Redémarrer ». |
| `APP_ANDROID_LATEST_VERSION` | Nom affiché, par exemple `1.0.1`. |
| `APP_ANDROID_MIN_BUILD` | Numéro de build minimal. En dessous, l'app est **bloquée** sur un écran « Mise à jour nécessaire ». |
| `APP_ANDROID_MESSAGE` | Texte facultatif de l'écran de blocage. |

**Exemple** : tu publies `1.0.1+2` et elle est en ligne sur le Store. Mets `APP_ANDROID_LATEST_BUILD=2` et `APP_ANDROID_LATEST_VERSION=1.0.1` : tous les utilisateurs se voient proposer la mise à jour.

**Monter `APP_ANDROID_MIN_BUILD` seulement si c'est indispensable**, par exemple quand une ancienne version ne fonctionne plus avec le serveur :
- les données des utilisateurs bloqués sont conservées ;
- elles se synchronisent après la mise à jour ;
- mais ils ne peuvent plus vendre tant qu'ils n'ont pas mis à jour.

Ne monte jamais la minimale avant que la nouvelle version soit **réellement disponible** sur le Store.

La mise à jour en arrière-plan via Google Play ne fonctionne que pour une app **installée depuis le Play Store**. Pour une app installée par câble ou par APK, l'app affiche un message avec un lien vers la fiche du Store.
