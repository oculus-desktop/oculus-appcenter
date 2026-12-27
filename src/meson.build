appcenter_files = files(
    'Application.vala',
    'MainWindow.vala',
    'Utils.vala',
    'Core' / 'AddonFilter.vala',
    'Core' / 'Backend.vala',
    'Core/AppAccess.vala',
    'Core/CardUtils.vala',
    'Core/Compatibility.vala',
    'Core' / 'CategoryManager.vala',
    'Core/ChangeInformation.vala',
    'Core' / 'Component.vala',
    'Core' / 'ComponentStore.vala',
    'Core/DownloadPlan.vala',
    'Core/Family.vala',
    'Core/FlatpakBackend.vala',
    'Core/HttpClient.vala',
    'Core/Job.vala',
    'Core/MiseBackend.vala',
    'Core/Houston.vala',
    'Core/ODRSProvider.vala',
    'Core/PanelPlugins.vala',
    'Core/Package.vala',
    'Core/ScreenshotCache.vala',
    'Core/SearchEngine.vala',
    'Core/ProtectedApps.vala',
    'Core/SoupClient.vala',
    'Core/Stripe.vala',
    'Core/UpdateManager.vala',
    'Core/UpdateSession.vala',
    'Widgets/UpdateRow.vala',
    'Widgets/UpdateSummaryCard.vala',
    'Dialogs/ApproveAccessDialog.vala',
    'Dialogs/InstallFailDialog.vala',
    'Dialogs' / 'ReleasesDialog.vala',
    'Dialogs/RepairFailDialog.vala',
    'Dialogs/StripeDialog.vala',
    'Dialogs/UninstallConfirmDialog.vala',
    'Dialogs/UninstallFailDialog.vala',
    'Dialogs/UpdateFailDialog.vala',
    'Dialogs/UpgradeFailDialog.vala',
    'Services/AccessRequest.vala',
    'Services/DBusServer.vala',
    'Services/SearchProvider.vala',
    'Views/AppInfoView.vala',
    'Views/AppListUpdateView.vala',
    'Views/AuthorView.vala',
    'Views/CategoryView.vala',
    'Views/Homepage.vala',
    'Views/PanelPluginDetailsView.vala',
    'Views/PanelPluginsView.vala',
    'Views/SearchView.vala',
    'Widgets/AccessList.vala',
    'Widgets/FeatureList.vala',
    'Widgets/ActionStack.vala',
    'Widgets' / 'AddonList.vala',
    'Widgets/AppIcon.vala',
    'Widgets/BackButton.vala',
    'Widgets/Banner.vala',
    'Widgets/CardNumberEntry.vala',
    'Widgets/HumbleButton.vala',
    'Widgets/LinkListBox.vala',
    'Widgets/PanelPluginArt.vala',
    'Widgets/PanelPluginParts.vala',
    'Widgets/ProgressButton.vala',
    'Widgets/ReleaseRow.vala',
    'Widgets' / 'Screenshot.vala',
    'Widgets/SizeLabel.vala',
    'Widgets' / 'SearchListItem.vala',
    'Widgets/AppContainers/InstalledPackageRowGrid.vala',
    'Widgets/AppContainers/ListPackageRowGrid.vala'
)

config_file = configure_file(
    input: 'config.vala.in',
    output: 'config.vala',
    configuration: conf_data
)

args = []
if get_option('curated')
    args += '--define=CURATED'
endif

if get_option('payments')
    args += '--define=PAYMENTS'
endif

executable(
    meson.project_name(),
    appcenter_files,
    'Main.vala',
    config_file,
    css_gresource,
    icons_gresource,
    dependencies: dependencies,
    vala_args: args,
    install: true
)
