" ValaReborn plugin entrypoint for classic Vim (via vim-lsp) and Neovim (via vim.lsp).
if exists('g:loaded_valareborn')
  finish
endif
let g:loaded_valareborn = 1

" Defaults tuned for modest hardware: LSP is optional and easy to turn off.
if !exists('g:valareborn_lsp_enabled')
  let g:valareborn_lsp_enabled = 1
endif
if !exists('g:valareborn_vr_lsp_enabled')
  let g:valareborn_vr_lsp_enabled = 1
endif
if !exists('g:valareborn_lsp_autostart')
  let g:valareborn_lsp_autostart = 1
endif
if !exists('g:valareborn_vr_lsp_light_diagnostics')
  let g:valareborn_vr_lsp_light_diagnostics = 0
endif
if !exists('g:valareborn_build_dir')
  let g:valareborn_build_dir = 'build'
endif
if !exists('g:valareborn_ninja_jobs')
  let g:valareborn_ninja_jobs = 0
endif
if !exists('g:valareborn_check_vr_on_save')
  let g:valareborn_check_vr_on_save = 0
endif

command! -nargs=? ValaRebornCompile call valareborn#compile(<q-args>)
command! -nargs=? ValaRebornTest call valareborn#test(<q-args>)
command! ValaRebornCheckVr call valareborn#check_vr()
command! ValaRebornDiagnostics call valareborn#diagnostics()
command! ValaRebornLspStart call valareborn#lsp_start()
command! ValaRebornLspStop call valareborn#lsp_stop()
command! ValaRebornLspStatus call valareborn#lsp_status()

" Optional quickfix check on saving .vr files (disabled by default for modest machines).
augroup valareborn_vr_check
  autocmd!
  autocmd BufWritePost *.vr if get(g:, 'valareborn_check_vr_on_save', 0) | call valareborn#check_vr() | endif
augroup END

" Classic Vim LSP integration using prabirshrestha/vim-lsp (no CoC, no Node.js).
if !has('nvim')
  augroup valareborn_vim_lsp
    autocmd!
    autocmd User lsp_setup call s:register_vim_lsp()
  augroup END

  function! s:register_vim_lsp() abort
    if !get(g:, 'valareborn_lsp_enabled', 1)
      return
    endif
    if !exists('*lsp#register_server')
      return
    endif
    if valareborn#lsp_available()
      call lsp#register_server({
            \ 'name': 'vala-language-server',
            \ 'cmd': {server_info -> valareborn#lsp_cmd()},
            \ 'allowlist': ['vala'],
            \ 'root_uri': {server_info -> lsp#utils#path_to_uri(valareborn#find_root())},
            \ })
    endif
    if get(g:, 'valareborn_vr_lsp_enabled', 1) && valareborn#vr_lsp_available()
      call lsp#register_server({
            \ 'name': 'valareborn-vr-lsp',
            \ 'cmd': {server_info -> valareborn#vr_lsp_cmd()},
            \ 'allowlist': ['vr'],
            \ 'root_uri': {server_info -> lsp#utils#path_to_uri(valareborn#find_root())},
            \ })
    endif
  endfunction
else
  " Neovim built-in LSP auto-attachment (when enabled and servers are available).
  augroup valareborn_nvim_lsp
    autocmd!
    autocmd FileType vala,vr lua require('valareborn').maybe_attach()
  augroup END
endif
