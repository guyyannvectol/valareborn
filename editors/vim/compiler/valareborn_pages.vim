" Vim compiler plugin for ValaReborn declarative page diagnostics (pages.py --check).
if exists('current_compiler')
  finish
endif
let current_compiler = 'valareborn_pages'

if exists(':CompilerSet') != 2
  command -nargs=* CompilerSet setlocal <args>
endif

let s:compiler_path = valareborn#find_page_compiler()
if empty(s:compiler_path)
  let s:compiler_path = '/usr/share/valareborn/pages.py'
endif

execute 'CompilerSet makeprg=python3\ ' . fnameescape(s:compiler_path) . '\ --check\ %:S'
CompilerSet errorformat=%f:%l:%c:\ %trror:\ %m,%f:%l\ :\ %m,%-G%.%#
