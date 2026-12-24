<img src="docs/icon.png" width="112" alt="Icône de Devox">

# Devox

[![Tests](https://github.com/issadicko/devox/actions/workflows/tests.yml/badge.svg)](https://github.com/issadicko/devox/actions/workflows/tests.yml)

Devox est une app macOS de barre de menus. Elle réunit 31 outils de développeur, un historique du presse-papiers et des snippets.

Site : [issadicko.github.io/devox](https://issadicko.github.io/devox/)

Aucun outil n'appelle le réseau. Le JWT ou le JSON que tu colles reste sur ton Mac.

<img src="docs/transformer.jpg" width="640" alt="Le panneau de Devox transforme un JSON copié en YAML, avec l'aperçu du résultat">

## Installer

Il faut macOS 14 ou plus récent, sur un Mac Apple ou Intel.

1. Télécharge le fichier `.dmg` de la [dernière version](https://github.com/issadicko/devox/releases/latest).
2. Ouvre-le et glisse Devox dans Applications.
3. Lance Devox. macOS le bloque la première fois, car Apple n'a pas validé cette app.
4. Ouvre Réglages Système > Confidentialité et sécurité, descends jusqu'à « Sécurité », puis clique sur « Ouvrir quand même ».

Tu peux vérifier ton téléchargement avec le fichier `.sha256` fourni à côté :

```bash
shasum -a 256 -c Devox-*.dmg.sha256
```

### Construire soi-même

Une app construite sur ton Mac s'ouvre sans blocage. Il faut Xcode 16 ou plus récent.

```bash
git clone https://github.com/issadicko/devox.git
cd devox
./Scripts/build-app.sh
cp -R dist/Devox.app /Applications/
open /Applications/Devox.app
```

## Utiliser

L'icône `{ }` apparaît dans la barre de menus. Un clic gauche ouvre les copies. Un clic droit ouvre le menu.

| Touches | Action |
| --- | --- |
| ⌃⌥V | Ouvrir les copies |
| ⌃⌥D | Ouvrir les outils |
| ⌃⌥S | Commencer ou finir une série |
| ⌃⌥N | Coller la copie suivante de la série |
| ↑ ↓ | Choisir une ligne |
| ↩ | Coller la copie ou ouvrir l'outil |
| ⇧↩ | Coller sans mise en forme, ou coller le texte lu dans une image |
| ⌘K | Transformer la copie avant de la coller |
| ⌘1 à ⌘9 | Prendre directement une des neuf premières lignes |
| ⌥↩ | Ajouter la copie à la série, ou l'en retirer |
| ⌘S | Garder la copie comme snippet |
| ⌘P | Épingler la copie |
| ⌘⌫ | Supprimer la copie |
| ⌘O | Ouvrir la copie dans l'outil adapté |
| ⇥ | Passer des copies aux snippets, puis aux outils |
| Échap | Vider la recherche, puis fermer |

Les quatre premiers raccourcis se changent dans les réglages.

### Reprendre une ancienne copie

L'historique garde les textes, les liens, les images, les fichiers et les couleurs. Par défaut, il garde 500 éléments pendant 30 jours. Les éléments épinglés échappent à ces deux limites.

Devox reconnaît le contenu copié. Copie un JSON, ouvre le panneau, puis appuie sur ⌘O : le JSON s'ouvre dans l'outil JSON.

### Coller en série

Tu dois remplir un formulaire de cinq champs ? Appuie sur ⌃⌥S, copie les cinq valeurs, puis appuie encore sur ⌃⌥S. Dans le formulaire, chaque ⌃⌥N colle la valeur suivante. La barre de menus affiche le nombre de valeurs restantes.

Tu peux aussi choisir d'anciennes copies : dans le panneau, ⌥↩ leur donne un numéro d'ordre. Une copie marquée confidentielle n'entre jamais dans une série.

### Garder des snippets

Un snippet est un texte que tu colles souvent. Il ne disparaît pas quand tu vides l'historique, et il est chiffré comme lui. Écris `{nom}` là où le texte change :

```
Bonjour {prénom}, je reviens vers toi au sujet de {sujet=la facture}.
```

Devox demande `prénom` et `sujet` au moment de coller. `la facture` est la valeur de départ. Devox remplit seul `{date}`, `{date-iso}`, `{heure}`, `{uuid}` et `{presse-papiers}`. Les écritures `${x}` et `{{x}}` restent telles quelles, car beaucoup de scripts et de modèles les utilisent.

### Transformer avant de coller

Choisis une copie, puis appuie sur ⌘K. Devox propose des transformations adaptées au contenu, avec un aperçu du résultat. Un JSON peut devenir compact ou passer en YAML. Une commande cURL peut devenir du JavaScript, du Python ou du Java. Trois lignes peuvent devenir `'a', 'b', 'c'` pour une requête SQL. Appuie sur ↩ pour coller le résultat.

### Lire le texte d'une image

Devox lit le texte des images copiées avec le moteur Vision de macOS, sur ton Mac. Tu peux donc retrouver une capture d'écran en cherchant un mot qu'elle contient. ⇧↩ colle son texte, et ⌘K le transforme. Un réglage coupe cette lecture.

### Coller directement

macOS exige l'autorisation Accessibilité pour qu'une app simule ⌘V. Le bouton « Autoriser… » des réglages la demande. Sans elle, Devox copie et tu colles toi-même avec ⌘V.

La signature par défaut est locale. macOS redemande donc l'autorisation après chaque reconstruction, ainsi que l'accès à la clé du Trousseau. Un certificat évite ce problème, même gratuit. macOS ne demande alors l'accès qu'une fois :

```bash
SIGN_IDENTITY="Apple Development: …" ./Scripts/build-app.sh
```

## Outils

### Formater

| Outil | Rôle |
| --- | --- |
| JSON | Valide, indente ou compacte un JSON. L'erreur indique la ligne et la colonne. |
| XML | Valide, indente ou compacte un XML ou un SVG. |
| SQL | Met en forme une requête SQL. La syntaxe n'est pas vérifiée. |
| JSON → YAML | Convertit un JSON en YAML. |
| YAML → JSON | Convertit un YAML en JSON. Plusieurs documents deviennent un tableau. |
| JSON → Types | Déduit les types TypeScript, Swift, Kotlin ou Java d'un exemple JSON. |
| CSV ↔ JSON | Convertit un CSV avec en-tête en JSON, et l'inverse. |

### Encoder

| Outil | Rôle |
| --- | --- |
| Base64 | Encode un texte en Base64 ou le décode. |
| URL encode | Encode ou décode les caractères réservés d'une URL. |
| Entités HTML | Échappe un texte pour l'insérer dans du HTML, ou décode ses entités. |
| JWT | Lit un token, contrôle son expiration et vérifie une signature HMAC. Rien ne quitte ton Mac. |
| Échapper une chaîne | Échappe un texte pour le coller entre guillemets dans du code, ou l'inverse. |
| Bases numériques | Convertit un entier entre décimal, hexadécimal, octal et binaire. |

### Générer

| Outil | Rôle |
| --- | --- |
| UUID | Génère des UUID v4, des UUID v7 triables par date ou des ULID. |
| Mot de passe | Génère un mot de passe, une phrase secrète ou un code PIN. |
| Clé secrète | Génère une clé aléatoire pour une API, une session ou un fichier .env. |
| Hash | Calcule SHA-256, SHA-512, SHA-1 et MD5. Avec une clé, calcule un HMAC. |
| QR code | Transforme un texte ou un lien en QR code PNG. |
| Lorem ipsum | Génère du faux texte pour une maquette. |

### Texte

| Outil | Rôle |
| --- | --- |
| Casse | Convertit un nom en camelCase, snake_case, kebab-case, slug et autres. |
| Comparer | Compare deux textes ligne par ligne. |
| Regex | Teste une expression régulière et son remplacement. Moteur ICU, celui de Swift et Objective-C. |
| Lignes | Trie, dédoublonne et assemble des lignes. |
| Compteur | Compte les caractères, les mots, les lignes et les octets. |

### Temps et web

| Outil | Rôle |
| --- | --- |
| Timestamp | Convertit un timestamp Unix ou une date. Sans saisie, affiche l'instant présent. |
| Cron | Explique une expression cron et liste ses 5 prochaines exécutions. |
| Couleur | Convertit HEX, RGB, HSL et OKLCH, et mesure le contraste WCAG. |
| Analyser une URL | Découpe une URL et décode chacun de ses paramètres. |
| cURL → code | Convertit une commande cURL en JavaScript, Python ou Java. La requête n'est pas envoyée. |
| Sous-réseau IPv4 | Calcule la plage d'adresses, le masque et la taille d'un bloc CIDR. |
| Droits chmod | Convertit des droits Unix entre 755 et rwxr-xr-x. |

## Confidentialité

- L'historique est dans `~/Library/Application Support/Devox/history.sqlite`. Son contenu est chiffré en AES-256-GCM, textes, images et noms d'apps compris. La clé est dans ton Trousseau.
- Sans cette clé, l'historique et les snippets sont définitivement illisibles. Une copie du fichier sur un autre Mac ne sert à rien.
- Le chiffrement protège le fichier. Il ne protège pas d'un programme qui contrôle déjà ta session ouverte.
- Un historique de la version 1.0, écrit en clair, est chiffré au premier lancement. Une sauvegarde Time Machine antérieure garde l'ancien fichier en clair.
- Les clés d'API, les tokens et les mots de passe que Devox reconnaît restent en mémoire. Ils disparaissent quand tu quittes l'app.
- Devox ne reconnaît pas un mot de passe ordinaire copié depuis une app quelconque. Il l'enregistre comme un texte normal, donc chiffré.
- Devox ignore les copies marquées confidentielles selon la convention [nspasteboard.org](http://nspasteboard.org). Il ignore aussi les gestionnaires de mots de passe listés dans les réglages.
- Un élément supprimé est effacé du fichier, pas seulement masqué.

## Développer

```bash
swift build
swift test
```

Pour essayer l'app sans toucher à ton historique, donne-lui un autre dossier. La clé de ce dossier est un simple fichier `test-key` : elle ne protège rien.

```bash
open --env DEVOX_DATA_DIR=/tmp/devox dist/Devox.app
```

### Publier une version

Change les deux numéros de version dans `Resources/Info.plist`, puis lance :

```bash
./Scripts/make-dmg.sh
```

Le script crée le `.dmg` et son empreinte dans `dist`. Il crée aussi `Devox.dmg`, le même fichier sans numéro. Joins les trois à la version GitHub : le bouton du site télécharge `Devox.dmg`. Avec un certificat « Developer ID Application », il signe l'app et la fait valider par Apple. Les commandes sont en tête du script.

### Organisation du code

| Dossier | Contenu |
| --- | --- |
| `Sources/DevoxCore/Tools` | Les outils : des fonctions pures, sans interface |
| `Sources/DevoxCore/Clipboard` | L'historique, les snippets, les séries, le stockage SQLite et la détection de contenu |
| `Sources/Devox` | L'interface AppKit et SwiftUI, les raccourcis et la surveillance du presse-papiers |
| `Tests` | Les tests des outils, de l'historique et du presse-papiers |
| `Scripts` | La construction de l'app, le dessin de l'icône et les images du site |
| `docs` | Le site, publié par GitHub Pages |

Le projet n'utilise aucune dépendance externe.

### Ajouter une transformation

Les transformations de ⌘K sont dans `Transform.all`, dans `Sources/DevoxCore/Tools/Transform.swift`.

### Ajouter un outil

Ajoute une entrée à `ToolCatalog.all`, dans `Sources/DevoxCore/Tools/Tool.swift` :

```swift
Tool("reverse", "Inverser", "Inverse l'ordre des caractères.", .text, symbol: "arrow.uturn.left",
     keywords: "reverse", sample: "bonjour") { input, _ in
    .text(String(input.reversed()))
},
```

L'interface, la recherche et le bouton d'exemple suivent sans autre code. `symbol` est le nom d'un SF Symbol. Un test exécute l'exemple de chaque outil.

En cas d'erreur, lance `ToolError("…")` : l'app affiche ce message tel quel. Ajoute `isSensitive: true` si le résultat est un secret, pour que l'historique ne le garde pas.

## Licence

Devox est distribué sous licence [MIT](LICENSE).
