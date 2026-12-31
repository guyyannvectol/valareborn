" Filetype detection for Vala (.vala, .vapi) and ValaReborn pages (.vr).
" Override Vim's built-in *.vr -> vera mapping with setlocal filetype=vr.
augroup valareborn_ftdetect
  autocmd!
  autocmd BufRead,BufNewFile *.vala,*.vapi setfiletype vala
  autocmd BufRead,BufNewFile *.vr setlocal filetype=vr
augroup END
