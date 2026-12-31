# Tutoriels Vim / Neovim pour ValaReborn

Ce dossier rassemble des supports pédagogiques en français et un script de
démonstration reproductible pour apprendre ou présenter le développement
ValaReborn dans Vim et Neovim (sans Node.js ni CoC).

> Note : aucun fichier vidéo préenregistré n’est embarqué dans le dépôt ou le
> paquet `.deb`. Ces fichiers fournissent les plans de tournage séquence par
> séquence et un script shell exécutable pour rejouer ou capturer la démo.

## Contenu

1. [`tutoriel-1-debuter-vim-valareborn.md`](tutoriel-1-debuter-vim-valareborn.md) :
   **Débuter avec Vim pour ValaReborn** (~10 min) — installation via le `.deb`,
   `vimtutor fr`, modes, déplacements essentiels, buffers, splits et liste `quickfix`.
2. [`tutoriel-2-pages-vr-lsp-tests.md`](tutoriel-2-pages-vr-lsp-tests.md) :
   **Créer, éditer une page `.vr` avec complétion/diagnostics, compiler et tester
   entièrement dans Vim/Neovim** (~12 min) — `valareborn new`, complétion
   directives/HTML/Vala (`vr-lsp.py` + VLS), aller à la définition (`gd`),
   diagnostics stricts, `<localleader>c` / `<localleader>t`, `valareborn test`
   et bascule en mode léger.
3. [`demo-workflow.sh`](demo-workflow.sh) :
   script reproductible qui exécute dans un dossier temporaire la création d’un
   projet (`valareborn new`), l’exécution des tests Vala (`valareborn test`),
   la vérification `.vr` (`pages.py --check`) et une démonstration de complétion
   et diagnostics LSP (`vr-lsp.py`).

## Rejouer ou enregistrer la démonstration

```sh
# Exécution directe dans un terminal :
bash editors/vim/tutorials/demo-workflow.sh

# Enregistrement terminal léger si asciinema est installé :
asciinema rec valareborn-vim-demo.cast -c "bash editors/vim/tutorials/demo-workflow.sh"
```
