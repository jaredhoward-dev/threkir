import type { PacingModel } from './roadbook';

/**
 * The roadbook's `?model=` param, read and written in one place (issue #1486).
 *
 * A link with no `model` — every roadbook link shared before the param
 * existed, and the route-detail page's own link — reads as Effort, the same
 * default the mobile roadbook starts on. The writer is the other half of that
 * contract: it always names the model, so the Even button can no longer clear
 * the param and land on the default it was meant to leave. The bug was that
 * pair not round-tripping; `parsePacingModel(pacingModelParam(m)) === m` for
 * every model is what the test pins.
 */
export const PACING_MODELS: readonly PacingModel[] = ['effort', 'even'];

export const DEFAULT_PACING_MODEL: PacingModel = 'effort';

/** The model a `?model=` value names; anything unrecognised is the default. */
export function parsePacingModel(raw: string | null | undefined): PacingModel {
	return PACING_MODELS.find((model) => model === raw) ?? DEFAULT_PACING_MODEL;
}

/** The `?model=` value that selects `model`: always explicit, never cleared. */
export function pacingModelParam(model: PacingModel): string {
	return model;
}
