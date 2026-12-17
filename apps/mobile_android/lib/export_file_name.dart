/// The name of a file the runner takes away: `threkir-<what>-<yyyy-mm-dd>`,
/// dated by the runner's own day. Twin of web `backup/export_file_name.ts`.
String exportFileName(String what, String extension, {DateTime? now}) {
  final d = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return 'threkir-$what-${d.year}-${two(d.month)}-${two(d.day)}.$extension';
}
