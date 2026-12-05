/// Build version handed in by CI (`--dart-define=APP_VERSION=1.0.<n>`).
///
/// A field phone runs whatever APK was installed last; without a visible
/// version every "it does not work" report costs a download-log investigation.
const String appVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: 'dev',
);
