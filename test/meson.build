core_tests = executable(
    meson.project_name() + '-core-tests',
    'Core/CardUtils.vala',
    'Core/Compatibility.vala',
    'Core/DownloadPlan.vala',
    'Core/Houston.vala',
    'Core/Mise.vala',
    'Core/Stripe.vala',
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