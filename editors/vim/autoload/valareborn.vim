" Core helpers for ValaReborn Vim and Neovim integration.
" Zero Node.js/CoC requirement; degrades cleanly when vala-language-server is disabled or absent.

function! valareborn#find_root(...) abort
  let l:start = a:0 > 0 && !empty(a:1) ? a:1 : expand('%:p:h')
  if empty(l:start)
    let l:start = getcwd()
  endif
  let l:found = findfile('meson.build', fnameescape(l:start) . ';')
  if empty(l:found)
    return getcwd()
  endif
  let l:dir = fnamemodify(l:found, ':p:h')
  " If we matched a subproject or subdir meson.build, prefer the highest ancestor with meson.build.
  while 1
    let l:parent = fnamemodify(l:dir, ':h')
    if l:parent ==# l:dir
      break
    endif
    if filereadable(l:parent . '/meson.build')
      let l:dir = l:parent
    else
      break
    endif
  endwhile
  return l:dir
endfunction

function! valareborn#find_page_compiler(...) abort
  let l:configured = get(g:, 'valareborn_page_compiler', '')
  if !empty(l:configured) && filereadable(l:configured)
    return l:configured
  endif

  let l:root = a:0 > 0 && !empty(a:1) ? a:1 : valareborn#find_root()
  for l:candidate in [
        \ l:root . '/tools/pages.py',
        \ l:root . '/subprojects/valareborn/tools/pages.py',
        \ ]
    if filereadable(l:candidate)
      return l:candidate
    endif
  endfor

  if executable('pkg-config')
    let l:pc = trim(system('pkg-config --variable=pagecompiler valareborn 2>/dev/null'))
    if v:shell_error == 0 && !empty(l:pc) && filereadable(l:pc)
      return l:pc
    endif
  endif

  if filereadable('/usr/share/valareborn/pages.py')
    return '/usr/share/valareborn/pages.py'
  endif
  return ''
endfunction

function! valareborn#find_vr_lsp(...) abort
  let l:configured = get(g:, 'valareborn_vr_lsp_path', '')
  if !empty(l:configured) && filereadable(l:configured)
    return l:configured
  endif

  let l:root = a:0 > 0 && !empty(a:1) ? a:1 : valareborn#find_root()
  for l:candidate in [
        \ l:root . '/tools/vr-lsp.py',
        \ l:root . '/subprojects/valareborn/tools/vr-lsp.py',
        \ ]
    if filereadable(l:candidate)
      return l:candidate
    endif
  endfor

  if executable('pkg-config')
    let l:pc = trim(system('pkg-config --variable=vrlsp valareborn 2>/dev/null'))
    if v:shell_error == 0 && !empty(l:pc) && filereadable(l:pc)
      return l:pc
    endif
  endif

  if filereadable('/usr/share/valareborn/vr-lsp.py')
    return '/usr/share/valareborn/vr-lsp.py'
  endif
  return ''
endfunction

function! valareborn#lsp_cmd() abort
  let l:bin = get(g:, 'valareborn_vls_cmd', 'vala-language-server')
  return type(l:bin) == v:t_list ? l:bin : [l:bin]
endfunction

function! valareborn#lsp_available() abort
  let l:cmd = valareborn#lsp_cmd()
  return !empty(l:cmd) && executable(l:cmd[0])
endfunction

function! valareborn#vr_lsp_cmd(...) abort
  let l:custom = get(g:, 'valareborn_vr_lsp_cmd', [])
  if type(l:custom) == v:t_list && !empty(l:custom)
    return l:custom
  endif
  let l:script = a:0 > 0 && !empty(a:1) ? valareborn#find_vr_lsp(a:1) : valareborn#find_vr_lsp()
  if empty(l:script) || !executable('python3')
    return []
  endif
  let l:cmd = ['python3', '-B', l:script]
  let l:vls = valareborn#lsp_cmd()
  if !empty(l:vls) && executable(l:vls[0])
    call extend(l:cmd, ['--vls-cmd', l:vls[0]])
  else
    call add(l:cmd, '--no-vls')
  endif
  if get(g:, 'valareborn_vr_lsp_light_diagnostics', 0)
    call add(l:cmd, '--light-diagnostics')
  endif
  return l:cmd
endfunction

function! valareborn#vr_lsp_available(...) abort
  let l:cmd = a:0 > 0 ? valareborn#vr_lsp_cmd(a:1) : valareborn#vr_lsp_cmd()
  return !empty(l:cmd) && executable(l:cmd[0])
endfunction

function! valareborn#build_dir(...) abort
  let l:root = a:0 > 0 && !empty(a:1) ? a:1 : valareborn#find_root()
  let l:rel = get(g:, 'valareborn_build_dir', 'build')
  return l:rel =~# '^/' ? l:rel : (l:root . '/' . l:rel)
endfunction

function! valareborn#compile(...) abort
  let l:root = valareborn#find_root()
  let l:build = valareborn#build_dir(l:root)
  if !isdirectory(l:build) || !filereadable(l:build . '/build.ninja')
    echohl WarningMsg
    echom 'ValaReborn : dossier Meson absent (' . l:build . '). Lancez : meson setup ' . l:build . ' --wrap-mode=nodownload'
    echohl None
    return 1
  endif

  let l:jobs = a:0 > 0 && !empty(a:1) ? str2nr(a:1) : get(g:, 'valareborn_ninja_jobs', 0)
  let l:cmd = 'meson compile -C ' . shellescape(l:build)
  if l:jobs > 0
    let l:cmd .= ' -j ' . l:jobs
  endif

  let l:efm = join([
        \ '%f:%l.%c-%*[^:]: %trror: %m',
        \ '%f:%l.%c-%*[^:]: %tarning: %m',
        \ '%f:%l:%c: %trror: %m',
        \ '%f:%l:%c: %tarning: %m',
        \ '%f:%l : %m',
        \ '%-G%.%#',
        \ ], ',')

  let l:lines = systemlist(l:cmd)
  let l:rc = v:shell_error
  call setqflist([], ' ', {
        \ 'title': 'ValaReborn compile (' . l:build . ')',
        \ 'lines': l:lines,
        \ 'efm': l:efm,
        \ })
  if l:rc != 0
    cwindow
    echohl ErrorMsg
    echom 'ValaReborn : échec de compilation (voir :copen).'
    echohl None
  else
    cclose
    echom 'ValaReborn : compilation réussie.'
  endif
  return l:rc
endfunction

function! valareborn#test(...) abort
  let l:root = valareborn#find_root()
  let l:build = valareborn#build_dir(l:root)
  if !isdirectory(l:build) || !filereadable(l:build . '/build.ninja')
    echohl WarningMsg
    echom 'ValaReborn : dossier Meson absent (' . l:build . ').'
    echohl None
    return 1
  endif

  let l:target = a:0 > 0 ? trim(a:1) : ''
  let l:jobs = get(g:, 'valareborn_ninja_jobs', 0)
  let l:cmd = 'meson test -C ' . shellescape(l:build) . ' --print-errorlogs'
  if l:jobs > 0
    let l:cmd .= ' --num-processes ' . l:jobs
  endif
  if !empty(l:target)
    let l:cmd .= ' ' . shellescape(l:target)
  endif

  let l:lines = systemlist(l:cmd)
  let l:rc = v:shell_error
  call setqflist([], ' ', {
        \ 'title': 'ValaReborn test' . (empty(l:target) ? '' : ' (' . l:target . ')'),
        \ 'lines': l:lines,
        \ 'efm': '%f:%l:%c: %m,%f:%l : %m,%m',
        \ })
  if l:rc != 0
    copen
    echohl ErrorMsg
    echom 'ValaReborn : échec des tests' . (empty(l:target) ? '' : ' (' . l:target . ')') . '.'
    echohl None
  else
    cclose
    echom 'ValaReborn : tests réussis' . (empty(l:target) ? '' : ' (' . l:target . ')') . '.'
  endif
  return l:rc
endfunction

function! valareborn#check_vr(...) abort
  let l:file = a:0 > 0 && !empty(a:1) ? a:1 : expand('%:p')
  if empty(l:file) || !filereadable(l:file)
    echohl WarningMsg
    echom 'ValaReborn : enregistrez le fichier .vr avant vérification.'
    echohl None
    return 1
  endif

  let l:compiler = valareborn#find_page_compiler(fnamemodify(l:file, ':h'))
  if empty(l:compiler)
    echohl ErrorMsg
    echom 'ValaReborn : compilateur pages.py introuvable (installez le paquet valareborn ou définissez g:valareborn_page_compiler).'
    echohl None
    return 1
  endif

  let l:cmd = 'python3 ' . shellescape(l:compiler) . ' --check ' . shellescape(l:file)
  let l:lines = systemlist(l:cmd)
  let l:rc = v:shell_error
  let l:efm = '%f:%l:%c: %trror: %m,%f:%l : %m,%-G%.%#'
  call setqflist([], ' ', {
        \ 'title': 'ValaReborn .vr (' . fnamemodify(l:file, ':t') . ')',
        \ 'lines': l:lines,
        \ 'efm': l:efm,
        \ })
  if l:rc != 0
    cwindow
    echohl ErrorMsg
    echom 'ValaReborn : diagnostic .vr détecté (voir :copen).'
    echohl None
  else
    cclose
    echom 'ValaReborn : page .vr valide.'
  endif
  return l:rc
endfunction

function! valareborn#diagnostics() abort
  if has('nvim')
    if &filetype ==# 'vr' && (!get(g:, 'valareborn_lsp_enabled', 1) || !get(g:, 'valareborn_vr_lsp_enabled', 1))
      call valareborn#check_vr()
      return
    endif
    lua require('valareborn').show_diagnostics()
    return
  endif
  if exists(':LspDocumentDiagnostics') == 2 && get(g:, 'valareborn_lsp_enabled', 1)
    if &filetype ==# 'vr' && !valareborn#vr_lsp_available()
      call valareborn#check_vr()
      return
    endif
    LspDocumentDiagnostics
  elseif &filetype ==# 'vr'
    call valareborn#check_vr()
  else
    cwindow
  endif
endfunction

function! valareborn#lsp_start() abort
  if &filetype ==# 'vr'
    if !valareborn#vr_lsp_available()
      echohl WarningMsg
      echom 'ValaReborn : pont LSP .vr (vr-lsp.py) introuvable. Utilisez <localleader>r pour quickfix.'
      echohl None
      return 0
    endif
    let g:valareborn_lsp_enabled = 1
    let g:valareborn_vr_lsp_enabled = 1
    if has('nvim')
      lua require('valareborn').lsp_start()
      return 1
    endif
    if exists(':LspEnableServer') == 2
      silent! execute 'LspEnableServer valareborn-vr-lsp'
      echom 'ValaReborn : vim-lsp activé pour les pages .vr.'
      return 1
    endif
    echohl WarningMsg
    echom 'ValaReborn : installez vim-lsp pour le support LSP .vr dans Vim classique (ou utilisez Neovim).'
    echohl None
    return 0
  endif
  if !valareborn#lsp_available()
    echohl WarningMsg
    echom 'ValaReborn : vala-language-server introuvable. Mode léger sans LSP actif.'
    echohl None
    return 0
  endif
  let g:valareborn_lsp_enabled = 1
  if has('nvim')
    lua require('valareborn').lsp_start()
    return 1
  endif
  if exists(':LspEnableServer') == 2
    silent! execute 'LspEnableServer vala-language-server'
    echom 'ValaReborn : vim-lsp activé pour vala-language-server.'
    return 1
  endif
  echohl WarningMsg
  echom 'ValaReborn : installez vim-lsp pour le support LSP dans Vim classique (ou utilisez Neovim).'
  echohl None
  return 0
endfunction

function! valareborn#lsp_stop() abort
  let g:valareborn_lsp_enabled = 0
  if has('nvim')
    lua require('valareborn').lsp_stop()
    return
  endif
  if exists(':LspStopServer') == 2
    silent! execute 'LspStopServer vala-language-server'
    silent! execute 'LspStopServer valareborn-vr-lsp'
    echom 'ValaReborn : serveurs vim-lsp arrêtés (mode léger actif).'
  else
    echom 'ValaReborn : mode léger sans LSP actif.'
  endif
endfunction

function! valareborn#lsp_status() abort
  if has('nvim')
    lua require('valareborn').lsp_status()
    return
  endif
  let l:enabled = get(g:, 'valareborn_lsp_enabled', 1)
  let l:vls = valareborn#lsp_available()
  let l:vrlsp = valareborn#vr_lsp_available()
  if !l:enabled
    echom 'ValaReborn LSP : désactivé (mode léger)'
  elseif !l:vls && !l:vrlsp
    echom 'ValaReborn LSP : aucun serveur trouvé (mode léger)'
  elseif exists('*lsp#register_server')
    echom 'ValaReborn LSP : vim-lsp prêt (VLS=' . (l:vls ? 'oui' : 'non') . ', .vr=' . (l:vrlsp ? 'oui' : 'non') . ', racine : ' . valareborn#find_root() . ')'
  else
    echom 'ValaReborn LSP : serveurs prêts (VLS=' . (l:vls ? 'oui' : 'non') . ', .vr=' . (l:vrlsp ? 'oui' : 'non') . '), installez vim-lsp pour Vim classique'
  endif
endfunction
