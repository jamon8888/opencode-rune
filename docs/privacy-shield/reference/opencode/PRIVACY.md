# PRIVACY.md — registre des additions au fork opencode-rune

Ce fichier liste **tous** les fichiers ajoutés au fork par rapport au dépôt amont
`anomalyco/opencode-rune`. Il est la carte de référence de la stratégie
« additions uniquement » : si un conflit de merge apparaît lors d'une
synchronisation amont, il ne peut concerner que les chemins ci-dessous.

## Règles

1. Aucun fichier amont n'est modifié (ni `crates/`, ni `features/`, ni
   `apps/`, ni `contract.json`).
2. Toute addition doit être enregistrée dans ce registre le jour même.
3. La CI échoue si un commit touche un chemin hors de cette liste
   (voir `overlay/scripts/sync-upstream.sh` et le job de liste blanche).

## Additions

| Chemin | Rôle |
| --- | --- |
| `plugins/privacy/plugin.toml` | Manifeste du plugin (Lane A, contrat 1.5, v0.2.0). |
| `plugins/privacy/init.js` | Miroir pseudonymisé, /privacy:*, outils MCP search/reveal/status ; panneau Privacy (icône secure + nb de PII par dossier), pill de titre (total PII), dialogue d'étapes du pipeline (extraction → OCR → NER/PII → tokens → embeddings → indexation), réglages avec profils machine (Portable / Standard / Station / Personnalisé). |
| `plugins/privacy/icons/privacy-shield.svg` | Icône du plugin (le runtime résout d'abord les SVG du plugin, puis le catalogue de l'hôte). |
| `docs/privacy/architecture.md` | Pointeur vers le document d'architecture (PDF/docx livrés). |
| `PRIVACY.md` | Ce registre. |

## Points de câblage à n'ouvrir qu'en cas de besoin (Lane B)

Si une évolution exige du Rust, la créer dans `features/privacy-<id>/` via
`scripts/new-feature.sh feature privacy-<id>` — les trois lignes de câblage
générées (Cargo.toml racine, `apps/desktop`, `kernel.rs`) sont alors les
seuls fichiers amont touchés, et doivent être ajoutées à ce registre avec
une note de merge.

## Vérification à chaque synchronisation amont

```sh
git fetch upstream
git merge --no-ff upstream/dev
scripts/guardrails.sh
cargo run -p opencode-plugin-spec -- --check
# test headless du plugin (l'app se lance sans UI, le plugin charge) :
cargo run -p opencode-desktop -- --tree   # puis exercer /privacy:* via --script
```
