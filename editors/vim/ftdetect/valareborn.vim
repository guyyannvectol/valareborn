" Filetype detection for Vala (.vala, .vapi) and ValaReborn pages (.vr).
augroup valareborn_ftdetect
  autocmd!
  autocmd BufRead,BufNewFile *.vala,*.vapi setfiletype vala
  autocmd BufRead,BufNewFile *.vr setfiletype vr
augroup END
