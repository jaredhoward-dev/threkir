import { draftRoutineId, draftSteps, hasSessionDraft } from './gym_session_draft';

/// What the resume card on /gym offers. `routineId` is null when the session
/// cannot be resumed: it was saved without its own steps and its routine is
/// no longer there to run.
export interface ResumableSession<W> {
	draft: W;
	routineId: string | null;
	title: string;
}

/// The unfinished session among [rows], or null when there is none. The
/// routine is asked for by id, and only by a draft that needs it to resume. A
/// failed [readRoutine] is thrown: null from it means the routine is gone.
export async function findResumable<W extends { title: string | null; metadata: unknown }>(
	rows: readonly W[],
	readRoutine: (id: string) => Promise<{ routine: { title: string } } | null>,
): Promise<ResumableSession<W> | null> {
	const draft = rows.find((r) => hasSessionDraft(r.metadata));
	const routineId = draft ? draftRoutineId(draft.metadata) : null;
	if (!draft || !routineId) return null;
	if (draftSteps(draft.metadata)) return { draft, routineId, title: draft.title ?? '' };
	const read = await readRoutine(routineId);
	return read
		? { draft, routineId, title: read.routine.title }
		: { draft, routineId: null, title: draft.title ?? '' };
}
