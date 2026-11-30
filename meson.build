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
wasm_bundles = []
foreach name, symbols : {
  'counter': ['vr_view', 'vr_dispatch'],
  'local_list': ['vr_text_validate', 'vr_text_view', 'vr_text_dispatch', 'malloc', 'free'],
}
  portable_c = custom_target(name + ' portable Vala to C',
    input: 'examples/' + name + '_logic.vala',
    output: name + '_logic.c',
    command: [valac, '--profile=posix', '--pkg=posix', '-C', '--directory=@OUTDIR@', '@INPUT@'],
  )
  wasm_object = custom_target(name + ' WebAssembly object',
    input: portable_c,
    output: name + '.wasm.o',
    command: [clang, '--target=wasm32-wasi', '--sysroot=' + get_option('wasi_sysroot'),
              '-nostdlib', '-O2', '-c', '@INPUT@', '-o', '@OUTPUT@'],
  )
  exports = []
  foreach symbol : symbols
    exports += '--export=' + symbol
  endforeach
  wasm_bundles += custom_target(name + ' browser bundle',
    input: wasm_object,
    output: name + '.wasm',
    command: [wasm_ld, '--no-entry', '--export-memory', '--strip-all', exports,
              '@INPUT@', '-L' + get_option('wasi_sysroot') / 'lib/wasm32-wasi', '-lc', '-o', '@OUTPUT@'],
  )
endforeach
gnome = import('gnome')
runtime_resources = gnome.compile_resources('valareborn-runtime', 'web/runtime.xml',
  source_dir: 'web',
  c_name: 'valareborn_runtime',
)
resources = gnome.compile_resources('valareborn-assets', 'web/assets.xml',
  source_dir: ['web', meson.current_build_dir()],
  dependencies: wasm_bundles,
)

framework = static_library('valareborn',
  'src/render.vala', 'src/application.vala', 'src/http_router.vala', 'src/database.vala', 'src/auth.vala',
  'src/admin_auth.vala', 'src/admin.vala', 'src/channels.vala', 'src/database_executor.vala', 'src/forms.vala',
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

demo = executable('valareborn-demo', 'examples/demo.vala', 'examples/counter_logic.vala',
  'examples/local_list_logic.vala', 'examples/dev_updates.vala', 'examples/form_demo.vala',
  resources,
  dependencies: valareborn_dep,
  vala_args: ['--pkg=posix'],
  install: true,
)

configure_file(input: 'tools/dev.py', output: 'valareborn-dev.py', copy: true)

core_test = executable('core-test', 'tests/core.vala', 'examples/local_list_logic.vala',
  dependencies: valareborn_dep, vala_args: ['--pkg=posix'])
test('core', core_test)
python = find_program('python3')
test('async-admin', python, args: [files('tests/async_admin.py'), demo],
  env: ['PYTHONDONTWRITEBYTECODE=1'])
test('forms-http', python, args: [files('tests/forms.py'), demo],
  env: ['PYTHONDONTWRITEBYTECODE=1'])
