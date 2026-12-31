#!/usr/bin/env python3
"""Verify editors/vim plugin structure, pages.py --check quickfix output, and headless Vim/Neovim if installed."""

from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[2]
VIM_DIR = ROOT / "editors" / "vim"
PAGES_PY = ROOT / "tools" / "pages.py"

EXPECTED_FILES = (
    "ftdetect/valareborn.vim",
    "syntax/vala.vim",
    "syntax/vr.vim",
    "indent/vala.vim",
    "indent/vr.vim",
    "compiler/valareborn_pages.vim",
    "compiler/valareborn_meson.vim",
    "autoload/valareborn.vim",
    "plugin/valareborn.vim",
    "ftplugin/vala.vim",
    "ftplugin/vr.vim",
    "lua/valareborn/init.lua",
    "README.md",
)


def check_files():
    for rel in EXPECTED_FILES:
        path = VIM_DIR / rel
        assert path.is_file(), f"Fichier Vim manquant : {path}"
        content = path.read_text(encoding="utf-8")
        assert content.strip(), f"Fichier Vim vide : {path}"


def check_pages_quickfix():
    valid = ROOT / "examples" / "interactive_form.vr"
    ok = subprocess.run([sys.executable, str(PAGES_PY), "--check", str(valid)],
                        capture_output=True, text=True)
    assert ok.returncode == 0, ok.stderr
    assert ok.stdout == "" and ok.stderr == ""

    with tempfile.TemporaryDirectory(prefix="vr-vim-check-") as tmp:
        broken = Path(tmp) / "broken.vr"
        broken.write_text(
            "@component BrokenPage\n"
            "@page \"/broken/\"\n"
            "@rendermode Invalide\n\n"
            "<p>Test</p>\n",
            encoding="utf-8",
        )
        err = subprocess.run([sys.executable, str(PAGES_PY), "--check", str(broken)],
                             capture_output=True, text=True)
        assert err.returncode != 0, "Une page .vr invalide doit échouer"
        diag = (err.stderr or err.stdout).strip()
        assert re.match(r"^.+broken\.vr:3:\d+: error: ", diag), f"Format quickfix inattendu : {diag!r}"


def check_headless_editors():
    sample_vr = ROOT / "examples" / "interactive_form.vr"
    sample_vala = ROOT / "src" / "application.vala"

    vim = shutil.which("vim")
    if vim:
        cmd = [
            vim, "-Nu", "NONE", "-n", "--not-a-term", "-es",
            f"+set rtp+={VIM_DIR}",
            "+filetype plugin indent on",
            "+syntax enable",
            f"+edit {sample_vr}",
            "+if &filetype !=# 'vr' | cquit 10 | endif",
            "+if valareborn#find_root() ==# '' | cquit 11 | endif",
            "+if valareborn#find_page_compiler() ==# '' | cquit 12 | endif",
            "+let g:valareborn_lsp_enabled = 0",
            "+call valareborn#lsp_stop()",
            f"+edit {sample_vala}",
            "+if &filetype !=# 'vala' | cquit 13 | endif",
            "+qall!",
        ]
        res = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=15)
        assert res.returncode == 0, f"Vim headless failed ({res.returncode}): {res.stderr}"

    nvim = shutil.which("nvim")
    if nvim:
        lua_check = (
            f"vim.opt.rtp:append('{VIM_DIR}'); "
            "local vr = require('valareborn'); "
            "vr.setup({ lsp = false, ninja_jobs = 1 }); "
            "assert(vim.g.valareborn_lsp_enabled == 0); "
            "assert(vim.g.valareborn_ninja_jobs == 1)"
        )
        cmd = [
            nvim, "--headless", "-u", "NONE",
            "-c", f"lua {lua_check}",
            "+qall!",
        ]
        res = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=15)
        assert res.returncode == 0, f"Neovim headless failed ({res.returncode}): {res.stderr}"


def main():
    check_files()
    check_pages_quickfix()
    check_headless_editors()
    print("Vim/Neovim integration checks OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
