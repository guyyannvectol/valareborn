" Vim compiler plugin for Meson/Vala/pages.py builds in ValaReborn projects.
if exists('current_compiler')
  finish
endif
let current_compiler = 'valareborn_meson'

if exists(':CompilerSet') != 2
  command -nargs=* CompilerSet setlocal <args>
endif

let s:build_dir = get(g:, 'valareborn_build_dir', 'build')
let s:jobs = get(g:, 'valareborn_ninja_jobs', 0)
let s:cmd = 'meson compile -C ' . fnameescape(s:build_dir)
if s:jobs > 0
  let s:cmd .= ' -j ' . s:jobs
endif

execute 'CompilerSet makeprg=' . escape(s:cmd, ' \|"')
CompilerSet errorformat=
      \%f:%l.%c-%*[^:]:\ %trror:\ %m,
      \%f:%l.%c-%*[^:]:\ %tarning:\ %m,
      \%f:%l:%c:\ %trror:\ %m,
      \%f:%l:%c:\ %tarning:\ %m,
      \%f:%l\ :\ %m,
      \%-G%.%#
