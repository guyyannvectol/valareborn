" Basic 4-space indentation for Vala files.
if exists('b:did_indent')
  finish
endif
let b:did_indent = 1

setlocal cindent
setlocal cinoptions=L0,g0,j1,(0,ws,Ws
setlocal shiftwidth=4
setlocal softtabstop=4
setlocal expandtab
