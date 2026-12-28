/// Which imported runs' maps this phone has sent without knowing that the run
/// was saved, kept past a restart. Only a reason to ask: the file goes once the
/// account has answered that it holds no such run.
abstract interface class SentMaps {
  Future<void> sent(String userId, String runId);

  /// The runs of [userId] a map was sent for and nothing is known of since.
  Future<Set<String>> sentBy(String userId);

  /// The runs were saved, or their files are gone.
  Future<void> settled(String userId, Iterable<String> runIds);
}
