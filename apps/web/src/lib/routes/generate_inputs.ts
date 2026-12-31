import type { RoutePreference } from '#lib/routes/generate/graphhopper.ts';

type Point = { lat: number; lng: number };

export interface GenerateInputs {
	start: Point | null;
	end: Point | null;
	targetKm: number;
	surface: string;
	preference: RoutePreference | null;
	allowedStreets: readonly string[];
}

/// Two sets of choices with the same key ask for the same route. The streets
/// a quiet loop may use count only while quiet streets is the choice, because
/// they are sent only then.
export function generateInputsKey(inputs: GenerateInputs): string {
	const { start, end, targetKm, surface, preference, allowedStreets } = inputs;
	return JSON.stringify([
		start && [start.lat, start.lng],
		end && [end.lat, end.lng],
		targetKm,
		surface,
		preference,
		preference === 'quiet_strict' ? allowedStreets : [],
	]);
}
