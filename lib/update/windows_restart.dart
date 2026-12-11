/// No executable may be started until editing, persistence and the instance
/// lock have been shut down. A failed save/close must leave launch untouched.
Future<void> restartWindowsSafely({
  required Future<void> Function() flush,
  required Future<String> Function() prepare,
  required Future<void> Function() close,
  required Future<void> Function(String) launch,
}) async {
  await flush();
  final path = await prepare();
  await close();
  await launch(path);
}
