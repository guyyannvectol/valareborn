" Basic indentation for ValaReborn .vr pages (directives, HTML blocks, @code).
if exists('b:did_indent')
  finish
endif
let b:did_indent = 1

setlocal indentexpr=GetValaRebornVrIndent(v:lnum)
setlocal indentkeys=o,O,*<Return>,},0),0],=else,=endif,=endforeach,>
setlocal shiftwidth=4
setlocal softtabstop=4
setlocal expandtab

if exists('*GetValaRebornVrIndent')
  finish
endif

function! GetValaRebornVrIndent(lnum) abort
  if a:lnum <= 1
    return 0
  endif

  let l:curr = getline(a:lnum)
  if l:curr =~# '^\s*@\(component\|page\|title\|rendermode\|prerender\|state\|factory\|code\)\>'
    return 0
  endif
  if l:curr =~# '^}\s*$'
    return 0
  endif

  let l:prevnum = prevnonblank(a:lnum - 1)
  if l:prevnum == 0
    return 0
  endif
  let l:prev = getline(l:prevnum)
  let l:ind = indent(l:prevnum)

  " Inside @code { ... } use brace-based indentation.
  let l:code_line = search('^@code\s*{', 'bnW')
  if l:code_line > 0 && a:lnum > l:code_line
    if l:prev =~# '{\s*$'
      let l:ind += shiftwidth()
    endif
    if l:curr =~# '^\s*}'
      let l:ind -= shiftwidth()
    endif
    return max([l:ind, 0])
  endif

  " Template control flow (@if / @else / @endif / @foreach / @endforeach).
  if l:prev =~# '^\s*@\(if\|else\|foreach\)\>'
    let l:ind += shiftwidth()
  elseif l:prev =~# '<[a-zA-Z][^>]*[^/]>\s*$' && l:prev !~# '</'
        \ && l:prev !~# '<\(meta\|link\|input\|br\|hr\|img\)\>'
    let l:ind += shiftwidth()
  endif

  if l:curr =~# '^\s*@\(else\|endif\|endforeach\)\>' || l:curr =~# '^\s*</'
    let l:ind -= shiftwidth()
  endif

  return max([l:ind, 0])
endfunction
