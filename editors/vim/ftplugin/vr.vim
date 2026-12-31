" Buffer-local settings and shortcuts for ValaReborn declarative pages (.vr).
if exists('b:did_valareborn_ftplugin')
  finish
endif
let b:did_valareborn_ftplugin = 1

setlocal commentstring=<!--\ %s\ -->
setlocal shiftwidth=4 softtabstop=4 expandtab

if !get(g:, 'valareborn_no_mappings', 0)
  nnoremap <buffer> <silent> <localleader>c :ValaRebornCompile<CR>
  nnoremap <buffer> <silent> <localleader>t :ValaRebornTest<Space>
  nnoremap <buffer> <silent> <localleader>r :ValaRebornCheckVr<CR>
  nnoremap <buffer> <silent> <localleader>d :ValaRebornDiagnostics<CR>
  nnoremap <buffer> <silent> <localleader>ls :ValaRebornLspStart<CR>
  nnoremap <buffer> <silent> <localleader>lx :ValaRebornLspStop<CR>
endif
