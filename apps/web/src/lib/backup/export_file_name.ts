/// The name of a file the runner takes away: `threkir-<what>-<yyyy-mm-dd>`,
/// dated by the runner's own day. Twin of mobile `export_file_name.dart`.
export function exportFileName(what: string, extension: string, now: Date = new Date()): string {
	const two = (n: number) => String(n).padStart(2, '0');
	const day = `${now.getFullYear()}-${two(now.getMonth() + 1)}-${two(now.getDate())}`;
	return `threkir-${what}-${day}.${extension}`;
}
