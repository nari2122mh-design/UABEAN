# UABEAN — UABEA-like pour iPhone (IPA + ESign)

Application iOS (SwiftUI) pour ouvrir les **AssetBundles UnityFS**, lister et
extraire les fichiers internes, **modifier les textes/phrases**, puis exporter
le fichier modifié ou le **bundle ré-encodé** prêt à remettre dans le jeu avant
signature avec **ESign**.

## Build de l'IPA (GitHub Actions — aucun Mac nécessaire)

1. Crée un nouveau repo GitHub, ex. `UABEAN`.
2. Upload le **contenu** de ce dossier `UABEAN_IPA/` à la racine du repo
   (`.github/`, `UABEAN/`, `project.yml`, etc.).
3. Onglet **Actions** → le workflow *Build UABEAN IPA* démarre tout seul
   (~3 min, runner macOS : XcodeGen + `xcodebuild` non signé + packaging).
4. Télécharge l'artefact **`UABEAN-IPA`** → `UABEAN.ipa`.
5. Signe `UABEAN.ipa` avec **ESign** (ton certificat) et installe-le.

> Le bundle id par défaut est `com.cratos.uabean` (`project.yml`).
> ESign peut le changer à la signature si besoin.

## Utilisation

1. Ouvre UABEAN → **Ouvrir un bundle / fichier** (`.bundle`, `.unity3d`, `.assets`, `.ress`…).
2. La liste des fichiers du bundle s'affiche (recherche par nom possible).
3. Tape un fichier :
   - **Texte** (.txt/.json/.xml… ou texte pur) → édition libre, longueur quelconque.
   - **Binaire** (.assets…) → section *Phrases/textes détectés* (UTF-8 + UTF-16LE) :
     le remplacement est accepté **uniquement à longueur d'octets égale**
     (règle sûre : aucun offset interne ne bouge).
   - Aperçu hexadécimal + aperçu image (PNG/JPEG/GIF).
4. **Exporter ce fichier**, ou reviens à la liste → **Exporter le bundle**
   (bundle UnityFS ré-encodé, compression *none*, comme UnityPy `save("none")`).
5. Remplace le fichier/bundle dans le `.app` du jeu, re-signe l'IPA du jeu avec ESign.

## Architecture

| Fichier | Rôle |
|---|---|
| `UABEAN/Core/ByteReader.swift` | Lecteur/écriveur big-endian borné + parsing version engine |
| `UABEAN/Core/LZ4Block.swift` | Décompresseur LZ4 block pur Swift (LZ4/LZ4HC Unity) |
| `UABEAN/Core/UnityFSParser.swift` | Parser UnityFS (header, BlocksInfo, DirectoryInfo, blocs v8/v9) + writer repack |
| `UABEAN/Core/StringScanner.swift` | Scan UTF-8/UTF-16LE, remplacement à longueur égale, détection texte, hex |
| `UABEAN/Core/BundleSession.swift` | État observable, chargement async, export temporaire |
| `UABEAN/Views/` | UI SwiftUI dark/neon-green : liste, détail fichier, édition, partage |

Format vérifié sur le source UnityPy (`BundleFile.read_fs` / `save_fs`) :
header BE `signature, version, versionPlayer, versionEngine, size, compressed/uncompressed BlocksInfo, flags`,
alignement 16 si version ≥ 7, `BlocksInfoAtTheEnd` (0x80), padding 0x200 (nouveaux flags),
`BlockInfo` avec offset u64 si version ≥ 9.

## Limites v1 (honnête) — roadmap v2

- **Compression** : `none` + LZ4/LZ4HC lus. LZMA, LZHAM/Brotli : erreur explicite, pas de crash.
- **Chiffrement** UnityCN (flags 0x200 ancien / 0x1400 nouveau) : refusé en v1 (ton bot Telegram sait brute-forcer la clé — portage possible en v2).
- **Éditeurs d'objets typetree** (UABEA complet : Mesh, Texture2D re-encode, MonoBehaviour…) : pas en v1.
  La v1 couvre : ouvrir, lister, extraire, éditer textes, ré-exporter fichier/bundle.
- `UnityWeb`/`UnityRaw` anciens : refusés proprement en v1.

## Vérification locale faite

- Logique parser/writer/LZ4 validée par test Python équivalent (bundle synthétique
  none + LZ4, round-trip + scan de phrases) dans `tools/verify_logic.py`.
- Compilation iOS : sur le runner GitHub macOS (`xcodebuild` du workflow).
  Pas de SDK iOS sur la machine Windows de dev.
