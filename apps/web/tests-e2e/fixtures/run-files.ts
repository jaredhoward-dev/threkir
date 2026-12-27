import { getAdminClient } from './local-supabase';

/**
 * The Storage paths of [runId] on the list the job worker erases from. No
 * worker runs beside the e2e stack, so a permanent delete is followed to that
 * list: the row delete and the listing are one transaction
 * (`delete_run_for_good`, decisions § 3408), and the erase itself is covered by
 * the worker's own `handler_run_file_erase_test.go`.
 */
export async function runFilesListedForErase(runId: string): Promise<string[]> {
	const { data, error } = await getAdminClient().rpc('run_file_erase_paths', { p_limit: 500 });
	if (error) throw new Error(`run_file_erase_paths failed: ${error.message}`);
	const listed: { bucket: string; path: string }[] = data ?? [];
	return listed.filter((f) => f.bucket === 'runs' && f.path.includes(runId)).map((f) => f.path);
}
