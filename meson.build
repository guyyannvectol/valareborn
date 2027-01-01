project('valareborn', ['vala', 'c'], version: files('VERSION'), meson_version: '>=1.2.0')

gio = dependency('gio-2.0', version: '>=2.70')
soup = dependency('libsoup-3.0')
sqlite = dependency('sqlite3')
postgres = dependency('libpq')
crypto = dependency('libcrypto', version: '>=3.0')
json = dependency('json-glib-1.0', version: '>=1.8')
public_dependencies = [gio, soup]
# Meson links the static library's private dependencies without exposing their Vala packages.
core_dependencies = public_dependencies + [sqlite, postgres, crypto, json]

gnome = import('gnome')
runtime_resources = gnome.compile_resources('valareborn-runtime', 'web/runtime.xml',
  source_dir: 'web',
  c_name: 'valareborn_runtime',
)
framework = static_library('valareborn',
  'src/render.vala', 'src/application.vala', 'src/http_router.vala', 'src/database.vala', 'src/auth.vala',
  'src/admin_auth.vala', 'src/admin.vala', 'src/channels.vala', 'src/database_executor.vala', 'src/forms.vala',
  'src/development.vala', 'src/model_snapshot.vala', 'src/public_accounts.vala', 'src/account_mail.vala',
  'src/circuits.vala', 'src/private_circuits.vala', 'src/admin_policy.vala', 'src/column_change.vala',
  'src/migration_plan.vala', 'src/authorization.vala', 'src/jobs.vala', 'src/media.vala', 'src/i18n.vala',
  'src/observability.vala', 'src/rate_limit.vala', 'src/security_headers.vala', 'src/trusted_proxies.vala',
  'src/search.vala', 'src/testing.vala', 'src/admin_groups.vala', 'src/admin_groups_ui.vala',
  runtime_resources,
  dependencies: core_dependencies,
  include_directories: include_directories('.'),
  vala_args: ['--vapidir=' + meson.current_source_dir() / 'src'],
  vala_header: 'valareborn.h',
  vala_vapi: 'valareborn.vapi',
  install: not meson.is_subproject(),
  install_dir: [get_option('libdir'), get_option('includedir'), get_option('datadir') / 'vala/vapi'],
)
valareborn_dep = declare_dependency(
  include_directories: include_directories('.'),
  link_with: framework,
  dependencies: public_dependencies,
)

valareborn_page_compiler = files('tools/pages.py')
build_demo = get_option('demo').disable_auto_if(meson.is_subproject()).allowed()
build_tests = get_option('tests').disable_auto_if(meson.is_subproject()).allowed()
if build_demo or build_tests
  packing_components = []
  foreach component : ['packing_line', 'packing_order']
    packing_components += custom_target(component,
      input: 'examples/' + component + '.vr',
      output: component + '.vala',
      command: [find_program('python3'), valareborn_page_compiler, '@INPUT@', '@OUTPUT@'],
    )
  endforeach
endif
if build_demo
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
  resources = gnome.compile_resources('valareborn-assets', 'web/assets.xml',
    source_dir: ['web', meson.current_build_dir()],
    dependencies: wasm_bundles,
  )

  declarative_list = custom_target('Declarative list',
    input: 'examples/declarative_list.vr',
    output: 'declarative_list.vala',
    command: [find_program('env'), 'WASI_SYSROOT=' + get_option('wasi_sysroot'),
              find_program('python3'), valareborn_page_compiler, '@INPUT@', '@OUTPUT@'],
  )
  preparation_parity = custom_target('Preparation parity',
    input: 'examples/preparation_parity.vr',
    output: 'preparation_parity.vala',
    command: [find_program('env'), 'WASI_SYSROOT=' + get_option('wasi_sysroot'),
              find_program('python3'), valareborn_page_compiler, '@INPUT@', '@OUTPUT@'],
  )
  filtered_list_parity = custom_target('Filtered list parity',
    input: 'examples/filtered_list_parity.vr',
    output: 'filtered_list_parity.vala',
    command: [find_program('env'), 'WASI_SYSROOT=' + get_option('wasi_sysroot'),
              find_program('python3'), valareborn_page_compiler, '@INPUT@', '@OUTPUT@'],
  )
  interactive_form = custom_target('Interactive form',
    input: 'examples/interactive_form.vr',
    output: 'interactive_form.vala',
    command: [find_program('python3'), valareborn_page_compiler, '@INPUT@', '@OUTPUT@'],
  )
  localized_notice = custom_target('Localized notice',
    input: 'examples/localized_notice.vr',
    output: 'localized_notice.vala',
    command: [find_program('python3'), valareborn_page_compiler, '@INPUT@', '@OUTPUT@'],
  )
  demo = executable('valareborn-demo', 'examples/demo.vala', 'examples/counter_logic.vala',
    'examples/local_list_logic.vala', 'examples/form_demo.vala', declarative_list,
    preparation_parity, filtered_list_parity, interactive_form, localized_notice, packing_components, resources,
    dependencies: valareborn_dep,
    vala_args: ['--pkg=posix'],
    install: true,
  )

  configure_file(input: 'tools/dev.py', output: 'valareborn-dev.py', copy: true)
endif

if not meson.is_subproject()
  # The installed library is static: consumers always need these link dependencies.
  pkgconfig = import('pkgconfig')
  pkgconfig.generate(framework,
    description: 'Framework web ValaReborn',
    requires: core_dependencies,
    variables: {
      'vapidir': '${datadir}/vala/vapi',
      'pagecompiler': '${datadir}/valareborn/pages.py',
      'vrlsp': '${datadir}/valareborn/vr-lsp.py',
      'vimdir': '${datadir}/valareborn/vim',
    },
  )
  install_data('src/valareborn.deps', install_dir: get_option('datadir') / 'vala/vapi')

  tools_dir = get_option('prefix') / get_option('datadir') / 'valareborn'
  install_data('tools/dev.py', 'tools/pages.py', install_dir: tools_dir)
  install_data('tools/vr-lsp.py', install_dir: tools_dir, install_mode: 'rwxr-xr-x')
  install_subdir('editors/vim',
    install_dir: tools_dir,
    exclude_files: ['test_vim_plugin.py'],
    exclude_directories: ['__pycache__'],
  )
  configure_file(
    input: 'tools/valareborn',
    output: 'valareborn',
    configuration: {'VR_VERSION': meson.project_version(), 'VR_TOOLS_DIR': tools_dir},
    install_dir: get_option('bindir'),
    install_mode: 'rwxr-xr-x',
  )
endif

if get_option('site')
  subdir('site')
endif

if build_tests
  core_test = executable('core-test', 'tests/core.vala', 'examples/local_list_logic.vala',
    dependencies: valareborn_dep, vala_args: ['--pkg=posix'])
  test('core', core_test)
  testing_integration = executable('testing-integration', 'tests/testing_integration.vala',
    dependencies: valareborn_dep)
  test('testing-integration', testing_integration)
  python = find_program('python3')
  test_env = ['PYTHONDONTWRITEBYTECODE=1']
  groups_test = executable('admin-groups-test', 'tests/admin_groups.vala', 'tests/query_counter.c',
    dependencies: valareborn_dep, link_args: ['-Wl,--wrap=vala_reborn_database_query'])
  test('admin-groups', groups_test, timeout: 60)
  account_pages = []
  foreach page : ['portal', 'verification', 'member']
    account_pages += custom_target('Accounts page ' + page,
      input: 'examples/accounts/' + page + '.vr',
      output: 'accounts_' + page + '.vala',
      command: [python, valareborn_page_compiler, '@INPUT@', '@OUTPUT@'],
    )
  endforeach
  accounts_demo = executable('valareborn-accounts', 'examples/accounts/main.vala', account_pages, packing_components,
    dependencies: valareborn_dep)
  test('public-accounts', python, args: [files('tests/public_accounts.py'), accounts_demo],
    env: test_env, timeout: 60)
  test('pilot-metrics', python, args: [files('tests/pilot_metrics.py'), accounts_demo],
    env: test_env, timeout: 60)
  test('migration-proposals', python,
    args: [files('tests/migration_proposals.py'), find_program('valac').full_path(), framework,
           files('tools/valareborn', 'tests/migration_proposals.vala')],
    env: test_env, timeout: 60,
  )
  if build_demo
    forms_http_test = executable('forms-http-test', 'tests/forms_http.vala', 'tests/demo_test_helpers.vala',
      dependencies: valareborn_dep)
    authz_bulk_test = executable('authz-bulk-test', 'tests/authz_bulk.vala', 'tests/demo_test_helpers.vala',
      dependencies: valareborn_dep)
    jobs_media_i18n_test = executable('jobs-media-i18n-test', 'tests/jobs_media_i18n.vala', 'tests/demo_test_helpers.vala',
      dependencies: valareborn_dep)
    observability_test = executable('observability-test', 'tests/observability.vala', 'tests/demo_test_helpers.vala',
      dependencies: [valareborn_dep, json])
    async_binding_test = executable('async-binding-test', 'tests/async_binding.vala', 'tests/demo_test_helpers.vala',
      dependencies: valareborn_dep)
    keyed_lines_test = executable('keyed-lines-test', 'tests/keyed_lines.vala', 'tests/demo_test_helpers.vala',
      dependencies: [valareborn_dep, json])
    test('async-admin', python, args: [files('tests/async_admin.py'), demo], env: test_env)
    test('groups-http', python, args: [files('tests/groups_http.py'), demo], env: test_env, timeout: 60)
    test('authz-bulk', authz_bulk_test, args: [demo], timeout: 60)
    test('jobs-media-i18n', jobs_media_i18n_test, args: [demo], timeout: 60)
    test('observability', observability_test, args: [demo], timeout: 60)
    test('multi-instance-hardening', python, args: [files('tests/multi_instance_hardening.py'), demo, accounts_demo],
      env: test_env, timeout: 90)
    test('load-benchmark', python, args: [files('tests/load_benchmark.py'), demo, accounts_demo, '--smoke'],
      env: test_env, timeout: 60)
    test('forms-http', forms_http_test, args: [demo], timeout: 60)
    node = find_program('node', required: false)
    if node.found()
      test('keyed-lines', keyed_lines_test, args: [demo, node.full_path()], timeout: 60)
    endif
    test('async-binding', async_binding_test, args: [demo], timeout: 60)
  endif
  standalone_args = [files('tests/standalone_app.py'), meson.current_source_dir(), find_program('meson').full_path()]
  standalone_env = test_env
  if build_demo
    if node.found()
      standalone_args += [node.full_path()]
      standalone_env += ['WASI_SYSROOT=' + get_option('wasi_sysroot')]
    endif
  endif
  test('standalone-app', python, args: standalone_args, env: standalone_env, timeout: 120)
  test('dev-sessions', python,
    args: [files('tests/dev_sessions.py'), meson.current_source_dir()],
    env: test_env, timeout: 60,
  )
  test('vim-plugin', python,
    args: [files('editors/vim/test_vim_plugin.py')],
    env: test_env, timeout: 30,
  )
  valareborn_deps_build = configure_file(input: 'src/valareborn.deps', output: 'valareborn.deps', copy: true)
  test('vr-lsp', python,
    args: [files('tests/vr_lsp.py')],
    env: test_env + ['VR_VAPIDIR=' + meson.current_build_dir()],
    depends: [framework],
    timeout: 90,
  )
endif
