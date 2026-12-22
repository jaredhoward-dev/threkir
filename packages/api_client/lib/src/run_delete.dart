/// A run delete stopped part way because the runner has kept the run
/// (`ApiClient.deleteRunById`). Nothing more was sent.
class RunDeleteWithdrawnException implements Exception {
  const RunDeleteWithdrawnException();

  @override
  String toString() => 'RunDeleteWithdrawnException';
}
