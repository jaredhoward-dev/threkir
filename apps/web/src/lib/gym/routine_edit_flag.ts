/**
 * Fail-closed gate on editing a saved gym routine (decisions § 3161). A phone
 * on a version from before unfinished sessions carried their own steps resumes
 * one by position, so an edit made here can put its logged sets under the wrong
 * exercise. Unset, empty or anything but 1 / true / yes / on hides Edit until
 * those versions are retired. Local dev + e2e turn it on in `.env.development`.
 */
import { PUBLIC_GYM_ROUTINE_EDIT_ENABLED } from '$app/env/public';
import { isTruthyFlagValue } from '../core/env_flag';

export function gymRoutineEditEnabled(): boolean {
	return isTruthyFlagValue(PUBLIC_GYM_ROUTINE_EDIT_ENABLED);
}
