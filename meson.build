project('valareborn', ['vala', 'c'], version: '0.1.0', meson_version: '>=1.2.0')

gio = dependency('gio-2.0', version: '>=2.70')
soup = dependency('libsoup-3.0')
sqlite = dependency('sqlite3')
postgres = dependency('libpq')
crypto = dependency('libcrypto', version: '>=3.0')
core_dependencies = [gio, soup, sqlite, postgres, crypto]
add_project_arguments('--vapidir=' + meson.current_source_dir() / 'src', language: 'vala')

valac = find_program('valac')
clang = find_program('clang')
wasm_ld = find_program('wasm-ld', 'wasm-ld-19', 'wasm-ld-18', 'wasm-ld-17')
counter_c = custom_target('portable Vala to C',
  input: 'examples/counter_logic.vala',
  output: 'counter_logic.c',
  command: [valac, '--profile=posix', '-C', '--directory=@OUTDIR@', '@INPUT@'],
)
counter_object = custom_target('WebAssembly object',
  input: counter_c,
  output: 'counter.wasm.o',
  command: [clang, '--target=wasm32-wasi', '--sysroot=' + get_option('wasi_sysroot'),
            '-nostdlib', '-O2', '-c', '@INPUT@', '-o', '@OUTPUT@'],
)
counter_wasm = custom_target('browser bundle',
  input: counter_object,
  output: 'counter.wasm',
  command: [wasm_ld, '--no-entry', '--export=vr_view', '--export=vr_dispatch',
            '--export-memory', '--strip-all', '@INPUT@', '-o', '@OUTPUT@'],
)
gnome = import('gnome')
runtime_resources = gnome.compile_resources('valareborn-runtime', 'web/runtime.xml',
  source_dir: 'web',
  c_name: 'valareborn_runtime',
)
resources = gnome.compile_resources('valareborn-assets', 'web/assets.xml',
  source_dir: ['web', meson.current_build_dir()],
  dependencies: counter_wasm,
)

framework = static_library('valareborn',
  'src/render.vala', 'src/application.vala', 'src/database.vala', 'src/auth.vala',
  'src/admin_auth.vala', 'src/admin.vala', 'src/channels.vala',
  runtime_resources,
  dependencies: core_dependencies,
  include_directories: include_directories('.'),
  vala_header: 'valareborn.h',
  vala_vapi: 'valareborn.vapi',
)
valareborn_dep = declare_dependency(
  include_directories: include_directories('.'),
  link_with: framework,
  dependencies: core_dependencies,
)

executable('valareborn-demo', 'examples/demo.vala', 'examples/counter_logic.vala', 'examples/dev_updates.vala',
  resources,
  dependencies: valareborn_dep,
  vala_args: ['--pkg=posix'],
  install: true,
)

configure_file(input: 'tools/dev.py', output: 'valareborn-dev.py', copy: true)

subdir('tests')
