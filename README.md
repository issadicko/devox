# Devox

App macOS de barre de menus : 29 outils de développeur et un historique du presse-papiers. Tout reste sur le Mac, aucun outil n'appelle le réseau.

## Construire et lancer

Il faut macOS 14 et Xcode.

```bash
./Scripts/build-app.sh
open dist/Devox.app
```

`swift test` lance les tests.

## Raccourcis

| Touches | Action |
| --- | --- |
| ⌃⌥V | Ouvrir les copies |
| ⌃⌥D | Ouvrir les outils |
| ↩ | Coller la copie choisie |
| ⇧↩ | Coller sans mise en forme |
| ⌘1 à ⌘9 | Coller directement une des neuf premières |
| ⌘P, ⌘⌫, ⌘O | Épingler, supprimer, ouvrir dans l'outil adapté |
| ⇥ | Passer des copies aux outils |

Les deux premiers se changent dans les réglages.

## Coller directement

macOS exige l'autorisation Accessibilité pour qu'une app simule ⌘V. Sans elle, Devox copie et tu colles toi-même.

La signature par défaut est locale. macOS redemande donc l'autorisation après chaque reconstruction. Un certificat évite ce problème :

```bash
SIGN_IDENTITY="Apple Development: …" ./Scripts/build-app.sh
```

## Données

- L'historique est dans `~/Library/Application Support/Devox/history.sqlite`. Seul ton compte peut le lire. Le fichier n'est pas chiffré.
- Les clés d'API, tokens et mots de passe que Devox reconnaît restent en mémoire. Un secret sans forme reconnaissable, comme un mot de passe tapé en clair, est enregistré comme un texte normal.
- Devox ignore les copies marquées confidentielles et celles des gestionnaires de mots de passe listés dans les réglages.
- `DEVOX_DATA_DIR=/un/dossier` déplace l'historique, utile pour les essais.

## Code

- `Sources/DevoxCore` : outils et historique, sans interface. Un outil s'ajoute dans `ToolCatalog` (`Tools/Tool.swift`).
- `Sources/Devox` : interface AppKit et SwiftUI.
