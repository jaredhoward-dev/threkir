/// A run delete stopped part way because the runner has kept the run
/// (`ApiClient.deleteRunById`). Nothing more was sent.
class RunDeleteWithdrawnException implements Exception {
  const RunDeleteWithdrawnException();

  @override
  String toString() => 'RunDeleteWithdrawnException';
}

/// A run delete that removed nothing, because the account it was for is not the
/// one signed in any more, or the server still holds the run. Row-level
/// security answers such a delete with success and no rows.
class RunDeleteRefusedException implements Exception {
  const RunDeleteRefusedException(this.runId);

  final String runId;

  @override
  String toString() => 'RunDeleteRefusedException';
}
