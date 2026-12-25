core_tests = executable(
    meson.project_name() + '-core-tests',
    'Core/CardUtils.vala',
    'Core/Compatibility.vala',
    'Core/DownloadPlan.vala',
    'Core/Houston.vala',
    'Core/Mise.vala',
    'Core/Stripe.vala',
    'Assertions.vala',
    'CoreTest.vala',
    'MockHttpClient.vala',
    meson.project_source_root() + '/src/Core/CardUtils.vala',
    meson.project_source_root() + '/src/Core/Compatibility.vala',
    meson.project_source_root() + '/src/Core/DownloadPlan.vala',
    meson.project_source_root() + '/src/Core/Houston.vala',
    meson.project_source_root() + '/src/Core/HttpClient.vala',
    meson.project_source_root() + '/src/Core/MiseBackend.vala',
    meson.project_source_root() + '/src/Core/Stripe.vala',
    dependencies: core_deps + [gee, posix]
)

integration_tests = executable(
    meson.project_name() + '-integration-tests',
    'Integration/SoupClient.vala',
    'Integration.vala',
    meson.project_source_root() + '/src/Core/HttpClient.vala',
    meson.project_source_root() + '/src/Core/SoupClient.vala',
    dependencies: core_deps
)

test('AppCenter core tests', core_tests)
if get_option('integration_tests')
    test('AppCenter integration tests', integration_tests)
endif
# The program's own classes, driven with stand-ins for the services they ask; main() is left out
ui_tests = executable(
    meson.project_name() + '-ui-tests',
    'Helpers.vala',
    'UiTest.vala',
    appcenter_files,
    config_file,
    css_gresource,
    icons_gresource,
    dependencies: dependencies,
    vala_args: args,
    build_by_default: false
)
test('AppCenter UI tests', ui_tests, env: {'GSETTINGS_BACKEND': 'memory'}, timeout: 90)

# The whole program against a throwaway Flatpak installation (make-remote.sh builds its remote)
test_schemas = custom_target(
    'test-schemas',
    input: meson.project_source_root() / 'data' / 'com.oculusdesktop.software.gschema.xml',
    output: 'gschemas.compiled',
    command: [find_program('glib-compile-schemas'), '--strict', '--targetdir=@OUTDIR@',
              meson.project_source_root() / 'data'],
    build_by_default: false
)

app_tests = executable(
    meson.project_name() + '-app-tests',
    'Helpers.vala',
    'AppTest.vala',
    appcenter_files,
    config_file,
    css_gresource,
    icons_gresource,
    dependencies: dependencies,
    vala_args: args,
    build_by_default: false
)
test('AppCenter app tests', app_tests,
    env: [
        'GSETTINGS_BACKEND=memory',
        'GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir(),
        'SOFTWARE_TEST_REMOTE=' + meson.current_source_dir() / 'make-remote.sh'
    ],
    depends: test_schemas,
    is_parallel: false,
    timeout: 300
)
